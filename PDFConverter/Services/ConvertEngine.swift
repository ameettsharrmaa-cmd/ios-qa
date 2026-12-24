import CoreText
import Foundation
import PDFKit
import UIKit
import Vision

// MARK: - Options

enum PageSize: String, CaseIterable, Identifiable {
    case a4 = "A4", letter = "Letter", fit = "Fit to Image"

    var id: String { rawValue }

    static let a4Size = CGSize(width: 595.28, height: 841.89)
    static let letterSize = CGSize(width: 612, height: 792)

    var fixedSize: CGSize? {
        switch self {
        case .a4: return Self.a4Size
        case .letter: return Self.letterSize
        case .fit: return nil
        }
    }

    /// Paper for documents that need a fixed size (Fit falls back to A4).
    var paper: CGSize { fixedSize ?? Self.a4Size }

    /// Choices that make sense for text documents.
    static let paperChoices: [PageSize] = [.a4, .letter]
}

enum MarginOption: String, CaseIterable, Identifiable {
    case none = "None", small = "Small", large = "Large"
    var id: String { rawValue }
    var points: CGFloat {
        switch self {
        case .none: return 0
        case .small: return 18
        case .large: return 42
        }
    }
}

enum ImageFormat: String, CaseIterable, Identifiable {
    case jpg = "JPG", png = "PNG"
    var id: String { rawValue }
    var ext: String { self == .jpg ? "jpg" : "png" }
}

enum DPIOption: Int, CaseIterable, Identifiable {
    case screen = 72, standard = 150, print = 300
    var id: Int { rawValue }
    var label: String { "\(rawValue) DPI" }
}

enum CompressQuality: String, CaseIterable, Identifiable {
    case high = "High", medium = "Medium", small = "Smallest"
    var id: String { rawValue }
    var jpeg: CGFloat {
        switch self {
        case .high: return 0.7
        case .medium: return 0.5
        case .small: return 0.3
        }
    }
    /// Render scale relative to 72 dpi page points.
    var scale: CGFloat {
        switch self {
        case .high: return 2.0
        case .medium: return 1.5
        case .small: return 1.1
        }
    }
}

enum ConvertError: LocalizedError {
    case unreadable(String)
    case locked(String)
    case alreadyCompact(String)
    case slowFile(String)
    case unsupported(String)
    case badURL
    case noText(scannedPages: Int)
    case empty
    case timeout

    var errorDescription: String? {
        switch self {
        case .unreadable(let name): return "“\(name)” could not be opened. It may be damaged or password-protected."
        case .locked(let name): return "“\(name)” is locked with a password. Save a copy without the password, then try again."
        case .alreadyCompact(let name):
            return "“\(name)” can't be made smaller at this quality. Nothing was saved and your file is unchanged."
        case .slowFile(let name): return "“\(name)” took too long to convert. Try again, or split it into smaller files."
        case .unsupported(let ext): return "Files of type .\(ext) can't be converted yet."
        case .badURL: return "Enter a valid web address, such as apple.com."
        case .noText(let scanned):
            return scanned > 0
                ? "This PDF has no selectable text. Turn on OCR (Pro) to read text from scanned pages."
                : "No text was found in this PDF."
        case .empty: return "The result was empty. Please try a different file."
        case .timeout: return "The page took too long to load. Check your connection and try again."
        }
    }
}

/// Renders an `UIPrintFormatter` on a chosen paper size.
final class PaperRenderer: UIPrintPageRenderer {
    private let paper: CGRect
    private let printable: CGRect

    init(paper: CGRect, printable: CGRect) {
        self.paper = paper
        self.printable = printable
        super.init()
    }

    override var paperRect: CGRect { paper }
    override var printableRect: CGRect { printable }
}

// MARK: - Engine

/// All conversions. Inputs and outputs are URLs / Data so they can be unit-tested without UI.
enum ConvertEngine {
    static let watermarkText = "Made with PDF Converter"

    /// Runs heavy work off the main thread. Cancelling the conversion stops the work too.
    static func background<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .userInitiated) { try work() }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// Opens a PDF or says why not. A locked file opens as well, but all its pages come out blank.
    static func openPDF(_ url: URL) throws -> PDFDocument {
        guard let doc = PDFDocument(url: url) else { throw ConvertError.unreadable(url.lastPathComponent) }
        if doc.isLocked { throw ConvertError.locked(url.lastPathComponent) }
        guard doc.pageCount > 0 else { throw ConvertError.unreadable(url.lastPathComponent) }
        return doc
    }

    // MARK: Images → PDF

    /// Largest rect with the image's aspect ratio that fits inside `box`, centered. Pure, tested.
    static func fitRect(for size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// Page and image rects for one image. Fixed paper turns landscape for landscape images;
    /// "Fit" makes the page the image's size (long side capped at 1200 pt) plus margins. Pure, tested.
    static func layout(imageSize: CGSize, pageSize: PageSize, margin: CGFloat) -> (page: CGRect, image: CGRect) {
        let size = CGSize(width: max(imageSize.width, 1), height: max(imageSize.height, 1))
        if let fixed = pageSize.fixedSize {
            let landscape = size.width > size.height
            let paper = landscape ? CGSize(width: fixed.height, height: fixed.width) : fixed
            let page = CGRect(origin: .zero, size: paper)
            return (page, fitRect(for: size, in: page.insetBy(dx: margin, dy: margin)))
        }
        let longSide = max(size.width, size.height)
        let k: CGFloat = longSide > 1200 ? 1200 / longSide : 1
        let img = CGSize(width: size.width * k, height: size.height * k)
        let page = CGRect(x: 0, y: 0, width: img.width + margin * 2, height: img.height + margin * 2)
        return (page, CGRect(x: margin, y: margin, width: img.width, height: img.height))
    }

    static func imagesToPDF(_ images: [UIImage], pageSize: PageSize, margin: CGFloat, watermark: Bool) -> Data {
        let layouts = images.map { layout(imageSize: $0.size, pageSize: pageSize, margin: margin) }
        return renderPDF(pageRects: layouts.map(\.page)) { i, ctx in
            autoreleasepool {
                let l = layouts[i]
                UIColor.white.setFill()
                ctx.fill(l.page)
                images[i].draw(in: l.image)
                if watermark { drawWatermark(in: l.page) }
            }
        }
    }

    /// Renders one PDF page per rect, each with exactly that media box.
    /// `UIGraphicsPDFRendererContext.beginPage(withBounds:pageInfo:)` kept the renderer's default page size on iOS 26,
    /// so equal-size pages share one renderer and mixed sizes are rendered page by page and joined with PDFKit.
    static func renderPDF(pageRects: [CGRect], draw: (Int, UIGraphicsPDFRendererContext) -> Void) -> Data {
        guard let first = pageRects.first else { return Data() }
        if pageRects.allSatisfy({ $0.size == first.size }) {
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first.size)).pdfData { ctx in
                for i in pageRects.indices {
                    ctx.beginPage()
                    draw(i, ctx)
                }
            }
        }
        let out = PDFDocument()
        var sources: [PDFDocument] = []  // keep source documents alive while their pages are copied
        for (i, rect) in pageRects.enumerated() {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: rect.size)).pdfData { ctx in
                ctx.beginPage()
                draw(i, ctx)
            }
            guard let doc = PDFDocument(data: data), let page = doc.page(at: 0)?.copy() as? PDFPage else { continue }
            sources.append(doc)
            out.insert(page, at: out.pageCount)
        }
        let result = out.dataRepresentation() ?? Data()
        sources.removeAll()
        return result
    }

    /// Small footer label drawn on free-plan image PDFs.
    static func drawWatermark(in page: CGRect) {
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 9, weight: .medium),
            .foregroundColor: UIColor(white: 0.35, alpha: 1),
        ]
        let text = watermarkText as NSString
        let size = text.size(withAttributes: attrs)
        let box = CGRect(x: page.midX - size.width / 2 - 6, y: page.maxY - size.height - 10,
                         width: size.width + 12, height: size.height + 4)
        UIColor(white: 1, alpha: 0.85).setFill()
        UIBezierPath(roundedRect: box, cornerRadius: 4).fill()
        text.draw(at: CGPoint(x: box.minX + 6, y: box.minY + 2), withAttributes: attrs)
    }

    /// Shrinks big camera photos so PDFs stay a sensible size.
    static func downscaled(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let longSide = max(image.size.width, image.size.height)
        guard longSide > maxSide, longSide > 0 else { return image }
        let k = maxSide / longSide
        let size = CGSize(width: (image.size.width * k).rounded(), height: (image.size.height * k).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }

    /// A JPEG-backed copy of a bitmap image. A 2400 px photo bitmap is ~17 MB in memory; as JPEG it's ~1 MB and is
    /// only decoded while drawn, so 100+ photos can be queued without running out of memory.
    static func compact(_ image: UIImage, quality: CGFloat = 0.9) -> UIImage {
        guard let data = image.jpegData(compressionQuality: quality), let small = UIImage(data: data) else { return image }
        return small
    }

    /// Downscaled + JPEG-backed, for photos and scans the user adds.
    static func prepared(_ image: UIImage, maxSide: CGFloat = 2400) -> UIImage {
        autoreleasepool { compact(downscaled(image, maxSide: maxSide)) }
    }

    // MARK: Text / HTML → PDF (UIKit print formatters, main thread)

    @MainActor
    static func render(formatter: UIPrintFormatter, paper: CGSize, margin: CGFloat) -> Data {
        let paperRect = CGRect(origin: .zero, size: paper)
        let renderer = PaperRenderer(paper: paperRect, printable: paperRect.insetBy(dx: margin, dy: margin))
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let pages = max(renderer.numberOfPages, 1)
        return UIGraphicsPDFRenderer(bounds: paperRect).pdfData { ctx in
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
            for i in 0..<pages {
                ctx.beginPage()
                renderer.drawPage(at: i, in: paperRect)
            }
        }
    }

    @MainActor
    static func textToPDF(_ text: NSAttributedString, paper: CGSize, margin: CGFloat = 54) -> Data {
        // Pictures inside RTF need UIKit's formatter; plain styled text is laid out page by page with Core Text,
        // which keeps memory flat and is far faster on long files (a 2 MB log used to take minutes and GBs).
        var hasAttachment = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            if value != nil { hasAttachment = true; stop.pointee = true }
        }
        if hasAttachment || text.length == 0 {
            return render(formatter: UISimpleTextPrintFormatter(attributedText: text), paper: paper, margin: margin)
        }
        return coreTextPDF(text, paper: paper, margin: margin)
    }

    /// Lays `text` out one page at a time with Core Text.
    static func coreTextPDF(_ text: NSAttributedString, paper: CGSize, margin: CGFloat) -> Data {
        let paperRect = CGRect(origin: .zero, size: paper)
        let box = paperRect.insetBy(dx: margin, dy: margin)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let path = CGPath(rect: CGRect(x: box.minX, y: margin, width: box.width, height: box.height), transform: nil)
        let total = text.length
        return UIGraphicsPDFRenderer(bounds: paperRect).pdfData { ctx in
            var start = 0
            repeat {
                autoreleasepool {
                    ctx.beginPage()
                    let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: start, length: 0), path, nil)
                    let visible = CTFrameGetVisibleStringRange(frame)
                    let cg = ctx.cgContext
                    cg.saveGState()
                    cg.textMatrix = .identity
                    cg.translateBy(x: 0, y: paper.height)
                    cg.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, cg)
                    cg.restoreGState()
                    // A line taller than the page would stall forever; skip one character in that case.
                    start += max(visible.length, 1)
                }
            } while start < total
        }
    }

    @MainActor
    static func htmlToPDF(_ html: String, paper: CGSize, margin: CGFloat = 40) -> Data {
        render(formatter: UIMarkupTextPrintFormatter(markupText: html), paper: paper, margin: margin)
    }

    /// Above this size UIKit's HTML formatter gets very slow and memory hungry, so WebKit renders instead.
    static let largeHTMLBytes = 150_000

    /// Title + body as a black-on-white attributed string (independent of Dark Mode).
    static func note(title: String, body: String, fontSize: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let para = NSMutableParagraphStyle()
        para.paragraphSpacing = fontSize * 0.6
        para.lineSpacing = fontSize * 0.2
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty {
            out.append(NSAttributedString(string: trimmedTitle + "\n", attributes: [
                .font: UIFont.boldSystemFont(ofSize: fontSize * 1.6),
                .foregroundColor: UIColor.black,
                .paragraphStyle: para,
            ]))
        }
        out.append(NSAttributedString(string: body, attributes: [
            .font: UIFont.systemFont(ofSize: fontSize),
            .foregroundColor: UIColor.black,
            .paragraphStyle: para,
        ]))
        return out
    }

    // MARK: Documents → PDF

    enum SourceKind: Equatable { case plainText, rtf, html, office }

    /// Pure, tested.
    static func sourceKind(forExtension ext: String) -> SourceKind? {
        switch ext.lowercased() {
        case "txt", "text", "md", "csv", "log", "json", "xml": return .plainText
        case "rtf": return .rtf
        case "html", "htm", "xhtml": return .html
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key": return .office
        default: return nil
        }
    }

    static func readText(_ url: URL) throws -> String {
        guard let data = try? Data(contentsOf: url), let s = decodeText(data) else { throw ConvertError.unreadable(url.lastPathComponent) }
        return s
    }

    /// Text in whatever common encoding it uses; Windows apps often save UTF-16 or start the file with a marker. Pure, tested.
    static func decodeText(_ data: Data) -> String? {
        let start = [UInt8](data.prefix(2))
        if start == [0xFF, 0xFE] || start == [0xFE, 0xFF], let s = String(data: data, encoding: .utf16) { return s }
        if let s = String(data: data, encoding: .utf8) { return s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s }
        return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1)
    }

    @MainActor
    static func fileToPDF(_ url: URL, paper: CGSize) async throws -> Data {
        let ext = url.pathExtension.lowercased()
        guard let kind = sourceKind(forExtension: ext) else { throw ConvertError.unsupported(ext) }
        switch kind {
        case .plainText:
            let text = try readText(url)
            return textToPDF(note(title: "", body: text, fontSize: 11), paper: paper)
        case .rtf:
            let attributed: NSAttributedString
            do {
                attributed = try NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                                    documentAttributes: nil)
            } catch {
                throw ConvertError.unreadable(url.lastPathComponent)
            }
            return textToPDF(attributed, paper: paper)
        case .html:
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > largeHTMLBytes {
                let tall = try await WebPDFRenderer().render(.file(url), width: paper.width, timeout: 120)
                return paginate(tall, aspect: paper.height / paper.width)
            }
            return htmlToPDF(try readText(url), paper: paper)
        case .office:
            let tall = try await WebPDFRenderer().render(.file(url), width: paper.width, timeout: 120)
            return paginate(tall, aspect: paper.height / paper.width)
        }
    }

    // MARK: Web page → PDF

    /// Accepts "apple.com", "https://…" or "http://…" (upgraded to https). Pure, tested.
    static func normalizedWebURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.contains(" ") else { return nil }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") {
            s = "https://" + s.dropFirst(7)
        } else if !lower.hasPrefix("https://") {
            if s.contains("://") { return nil }
            s = "https://" + s
        }
        guard let c = URLComponents(string: s), c.scheme?.lowercased() == "https",
              let host = c.host, host.contains("."), !host.hasPrefix("."), !host.hasSuffix(".") else { return nil }
        return c.url
    }

    // MARK: Pagination of tall web PDFs

    /// How many pages of `sliceHeight` are needed for `contentHeight` (ignoring a sliver under 2%). Pure, tested.
    static func sliceCount(contentHeight: CGFloat, sliceHeight: CGFloat) -> Int {
        guard sliceHeight > 0, contentHeight > 0 else { return 1 }
        return max(1, Int(((contentHeight - sliceHeight * 0.02) / sliceHeight).rounded(.up)))
    }

    /// WKWebView produces one very tall page; cut each page into pages with height = width × aspect.
    static func paginate(_ data: Data, aspect: CGFloat) -> Data {
        guard aspect > 0, let doc = PDFDocument(data: data), doc.pageCount > 0 else { return data }
        // Every output page: (source page, its media box, slice index from the top).
        var slices: [(page: PDFPage, box: CGRect, index: Int)] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let b = page.bounds(for: .mediaBox)
            for s in 0..<sliceCount(contentHeight: b.height, sliceHeight: b.width * aspect) {
                slices.append((page, b, s))
            }
        }
        guard !slices.isEmpty else { return data }
        let rects = slices.map { CGRect(x: 0, y: 0, width: $0.box.width, height: $0.box.width * aspect) }
        return renderPDF(pageRects: rects) { i, ctx in
            let (page, b, s) = slices[i]
            let pageRect = rects[i]
            let sliceH = pageRect.height
            let cg = ctx.cgContext
            cg.saveGState()
            UIColor.white.setFill()
            cg.fill(pageRect)
            cg.clip(to: pageRect)
            // Flip to PDF space, then show the s-th slice counted from the top.
            cg.translateBy(x: 0, y: sliceH)
            cg.scaleBy(x: 1, y: -1)
            cg.translateBy(x: -b.minX, y: -(b.minY + b.height - CGFloat(s + 1) * sliceH))
            page.draw(with: .mediaBox, to: cg)
            cg.restoreGState()
        }
    }

    // MARK: PDF → images

    /// Page size in points, accounting for 90°/270° rotation.
    static func displaySize(of page: PDFPage) -> CGSize {
        let b = page.bounds(for: .mediaBox)
        return page.rotation % 180 != 0 ? CGSize(width: b.height, height: b.width) : b.size
    }

    /// Longest side of a rendered page. A poster at 300 DPI would need gigabytes and close the app.
    static let maxPagePixels: CGFloat = 8_000

    /// Renders a page on white at `wanted` pixels per point (scale 1 = 72 DPI), or less for very large pages.
    static func renderPage(_ page: PDFPage, scale wanted: CGFloat) -> UIImage {
        let pts = displaySize(of: page)
        let scale = min(wanted, maxPagePixels / max(pts.width, pts.height, 1))
        let px = CGSize(width: max(1, (pts.width * scale).rounded()), height: max(1, (pts.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: px, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: px))
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: px.height)
            cg.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: cg)
        }
    }

    static func encode(_ image: UIImage, as format: ImageFormat) -> Data? {
        format == .jpg ? image.jpegData(compressionQuality: 0.9) : image.pngData()
    }

    static func pdfToImages(url: URL, dpi: Int, format: ImageFormat) throws -> [Data] {
        let doc = try openPDF(url)
        let scale = CGFloat(dpi) / 72
        var out: [Data] = []
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let data: Data? = autoreleasepool { encode(renderPage(page, scale: scale), as: format) }
            if let data { out.append(data) }
        }
        guard !out.isEmpty else { throw ConvertError.empty }
        return out
    }

    /// Like `pdfToImages`, but writes each page straight to a temp file so big PDFs at high DPI don't pile up in memory.
    static func pdfToImageFiles(url: URL, dpi: Int, format: ImageFormat) throws -> [URL] {
        let doc = try openPDF(url)
        let scale = CGFloat(dpi) / 72
        return try imageFiles(count: doc.pageCount, ext: format.ext) { i in
            doc.page(at: i).flatMap { encode(renderPage($0, scale: scale), as: format) }
        }
    }

    /// Writes images one by one into a new temp folder, which is removed again when anything goes wrong.
    private static func imageFiles(count: Int, ext: String, make: (Int) throws -> Data?) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("pages-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var out: [URL] = []
        do {
            for i in 0..<count {
                try Task.checkCancellation()
                try autoreleasepool {
                    guard let data = try make(i) else { return }
                    let file = dir.appendingPathComponent("\(i + 1).\(ext)")
                    try data.write(to: file)
                    out.append(file)
                }
            }
            guard !out.isEmpty else { throw ConvertError.empty }
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
        return out
    }

    // MARK: PDF → long image

    /// Scaled page heights for a vertical strip `width` wide; shrinks everything when taller than `maxHeight`. Pure, tested.
    static func longImageLayout(pageSizes: [CGSize], width: CGFloat, maxHeight: CGFloat) -> (width: CGFloat, heights: [CGFloat]) {
        let heights = pageSizes.map { $0.width > 0 ? $0.height * width / $0.width : 0 }
        let total = heights.reduce(0, +)
        guard total > maxHeight, total > 0 else { return (width, heights) }
        let k = maxHeight / total
        return (width * k, heights.map { $0 * k })
    }

    /// Which pages go into which strip. One strip as long as it stays at least `minWidth` wide; a longer document is
    /// split into several strips at full width, because a very narrow one can't be read. Pure, tested.
    static func longImageParts(pageSizes: [CGSize], width: CGFloat, maxHeight: CGFloat = 14_000, minWidth: CGFloat = 800) -> [Range<Int>] {
        guard longImageLayout(pageSizes: pageSizes, width: width, maxHeight: maxHeight).width < min(minWidth, width) else {
            return [0..<pageSizes.count]
        }
        let heights = longImageLayout(pageSizes: pageSizes, width: width, maxHeight: .greatestFiniteMagnitude).heights
        var parts: [Range<Int>] = []
        var start = 0
        var height: CGFloat = 0
        for (i, h) in heights.enumerated() {
            if i > start && height + h > maxHeight {
                parts.append(start..<i)
                start = i
                height = 0
            }
            height += h
        }
        parts.append(start..<heights.count)
        return parts
    }

    /// The whole PDF as one long JPG, or as several when it is too long for one (see `longImageParts`).
    static func longImageFiles(url: URL, width: CGFloat = 1080) throws -> [URL] {
        let doc = try openPDF(url)
        let pages = (0..<doc.pageCount).compactMap { doc.page(at: $0) }
        let parts = longImageParts(pageSizes: pages.map(displaySize(of:)), width: width)
        return try imageFiles(count: parts.count, ext: "jpg") { i in try longImage(pages: Array(pages[parts[i]]), width: width) }
    }

    static func longImage(url: URL, width: CGFloat = 1080, maxHeight: CGFloat = 14_000) throws -> Data {
        let doc = try openPDF(url)
        return try longImage(pages: (0..<doc.pageCount).compactMap { doc.page(at: $0) }, width: width, maxHeight: maxHeight)
    }

    private static func longImage(pages: [PDFPage], width: CGFloat, maxHeight: CGFloat = 14_000) throws -> Data {
        let layout = longImageLayout(pageSizes: pages.map(displaySize(of:)), width: width, maxHeight: maxHeight)
        let w = layout.width.rounded()
        let total = max(1, layout.heights.reduce(0, +).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size: CGSize(width: w, height: total), format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: total))
            let cg = ctx.cgContext
            var y: CGFloat = 0
            for (page, h) in zip(pages, layout.heights) {
                let size = displaySize(of: page)
                let s = size.width > 0 ? w / size.width : 1
                cg.saveGState()
                cg.translateBy(x: 0, y: y + h)
                cg.scaleBy(x: s, y: -s)
                page.draw(with: .mediaBox, to: cg)
                cg.restoreGState()
                if y > 0 {
                    UIColor(white: 0.85, alpha: 1).setFill()
                    ctx.fill(CGRect(x: 0, y: y - 1, width: w, height: 2))
                }
                y += h
            }
        }
        guard let data = image.jpegData(compressionQuality: 0.85) else { throw ConvertError.empty }
        return data
    }

    // MARK: PDF → text

    struct TextResult {
        var pages: [String] = []
        var ocrPages = 0
        var scannedSkipped = 0

        var joined: String { pages.filter { !$0.isEmpty }.joined(separator: "\n\n") }
        var hasText: Bool { pages.contains { !$0.isEmpty } }

        var note: String {
            var parts = ["\(pages.count) page\(pages.count == 1 ? "" : "s")"]
            if ocrPages > 0 { parts.append("OCR on \(ocrPages)") }
            if scannedSkipped > 0 { parts.append("\(scannedSkipped) scanned page\(scannedSkipped == 1 ? "" : "s") skipped") }
            return parts.joined(separator: " · ")
        }
    }

    /// Selectable text of every page; pages without text are read with Vision OCR when `ocr` is on.
    static func extractText(url: URL, ocr: Bool) async throws -> TextResult {
        let doc = try openPDF(url)
        var result = TextResult()
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            guard let page = doc.page(at: i) else { result.pages.append(""); continue }
            let existing = (page.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !existing.isEmpty {
                result.pages.append(existing)
            } else if ocr, let cg = autoreleasepool(invoking: { renderPage(page, scale: 2).cgImage }) {
                let text = await recognizeText(in: cg)
                result.pages.append(text)
                if !text.isEmpty { result.ocrPages += 1 }
            } else {
                result.pages.append("")
                result.scannedSkipped += 1
            }
        }
        return result
    }

    static func recognizeText(in image: CGImage) async -> String {
        await Task.detached(priority: .userInitiated) { () -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            do { try VNImageRequestHandler(cgImage: image, options: [:]).perform([request]) } catch { return "" }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }.value
    }

    // MARK: Tools

    static func merge(urls: [URL]) throws -> Data {
        let out = PDFDocument()
        for url in urls {
            try Task.checkCancellation()
            let doc = try openPDF(url)
            for i in 0..<doc.pageCount {
                if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
            }
        }
        guard out.pageCount > 0, let data = out.dataRepresentation() else { throw ConvertError.empty }
        return data
    }

    /// Re-renders every page as a JPEG. Much smaller for scans; text becomes image.
    static func compress(url: URL, quality: CompressQuality) throws -> Data {
        let doc = try openPDF(url)
        // Only the small JPEG bytes are kept per page; each is decoded just while it's drawn.
        var pages: [(CGRect, Data)] = []
        for i in 0..<doc.pageCount {
            try Task.checkCancellation()
            autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                let size = displaySize(of: page)
                guard let jpeg = renderPage(page, scale: quality.scale).jpegData(compressionQuality: quality.jpeg) else { return }
                pages.append((CGRect(origin: .zero, size: size), jpeg))
            }
        }
        guard !pages.isEmpty else { throw ConvertError.empty }
        return renderPDF(pageRects: pages.map { $0.0 }) { i, _ in
            autoreleasepool { UIImage(data: pages[i].1)?.draw(in: pages[i].0) }
        }
    }

    static func pageCount(_ url: URL) -> Int { PDFDocument(url: url)?.pageCount ?? 0 }
    static func pageCount(data: Data) -> Int { PDFDocument(data: data)?.pageCount ?? 0 }
}
