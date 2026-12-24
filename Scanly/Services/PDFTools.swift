import PDFKit
import UIKit
import Vision

/// All PDF operations. Work on PDFDocument / Data so they can be unit-tested without UI.
enum PDFTools {

    /// US Letter in points.
    static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// Why a PDF can't be used, naming the file, or nil when it is fine. Locked files open as documents too, but with
    /// blank pages, so they have to be refused by hand.
    static func problem(with doc: PDFDocument?, name: String) -> String? {
        guard let doc else { return "“\(name)” can't be opened. The file may be damaged." }
        if doc.isLocked { return "“\(name)” is locked with a password. Save a copy without the password, then try again." }
        return doc.pageCount == 0 ? "“\(name)” has no pages." : nil
    }

    // MARK: Create

    /// Each image becomes one Letter page, aspect-fit with a small margin.
    static func pdf(from images: [UIImage], margin: CGFloat = 18) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: letter)
        return renderer.pdfData { ctx in
            for image in images {
                // Drain per page so drawing temporaries don't pile up over a long scan.
                autoreleasepool {
                    ctx.beginPage()
                    image.draw(in: fitRect(for: image.size, in: letter.insetBy(dx: margin, dy: margin)))
                }
            }
        }
    }

    /// Same as `pdf(from:)` for encoded pages (scans kept as JPEG, photos as picked). Each page is decoded only
    /// while it is drawn, so a 150-page scan never sits in memory as bitmaps.
    static func pdf(fromImageData pages: [Data], margin: CGFloat = 18) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: letter)
        return renderer.pdfData { ctx in
            for data in pages {
                autoreleasepool {
                    guard let image = UIImage(data: data) else { return }
                    ctx.beginPage()
                    image.draw(in: fitRect(for: image.size, in: letter.insetBy(dx: margin, dy: margin)))
                }
            }
        }
    }

    /// Encodes each page to JPEG as soon as it is produced. A 12 MP scan page is ~48 MB decoded but ~1-2 MB as JPEG,
    /// so a long scan doesn't need every page held as a full-size bitmap.
    static func jpegPages(count: Int, quality: CGFloat = 0.85, page: (Int) -> UIImage) -> [Data] {
        var out: [Data] = []
        for i in 0..<count {
            autoreleasepool {
                if let data = page(i).jpegData(compressionQuality: quality) { out.append(data) }
            }
        }
        return out
    }

    /// Largest rect with the image's aspect ratio that fits inside `box`, centered. Pure, tested.
    static func fitRect(for size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    // MARK: Pages

    static func rotate(_ doc: PDFDocument, page index: Int, by degrees: Int = 90) {
        guard let page = doc.page(at: index) else { return }
        page.rotation = (page.rotation + degrees + 360) % 360
    }

    static func delete(_ doc: PDFDocument, page index: Int) {
        guard doc.pageCount > 1, index < doc.pageCount else { return }
        doc.removePage(at: index)
    }

    static func move(_ doc: PDFDocument, from: Int, to: Int) {
        guard from != to, from < doc.pageCount, to < doc.pageCount, let page = doc.page(at: from) else { return }
        doc.removePage(at: from)
        doc.insert(page, at: to)
    }

    /// Appends every page of `others` to a copy of `first`.
    static func merge(_ docs: [PDFDocument]) -> PDFDocument {
        let out = PDFDocument()
        for d in docs {
            for i in 0..<d.pageCount {
                if let page = d.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
            }
        }
        return out
    }

    /// New document with only the given pages, in the given order.
    static func extract(_ doc: PDFDocument, pages: [Int]) -> PDFDocument {
        let out = PDFDocument()
        for i in pages where i < doc.pageCount {
            if let page = doc.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
        }
        return out
    }

    // MARK: Turned pages

    /// The page as the reader sees it: a page turned sideways swaps width and height. Bottom-left origin.
    static func shownBox(of page: PDFPage) -> CGRect {
        let b = page.bounds(for: .mediaBox)
        return page.rotation % 180 != 0 ? CGRect(x: b.minX, y: b.minY, width: b.height, height: b.width) : b
    }

    /// Turns a point on the page as shown into the page's own coordinates, which ignore its rotation. Pure, tested.
    static func pagePoint(_ p: CGPoint, box b: CGRect, rotation: Int) -> CGPoint {
        let x = p.x - b.minX, y = p.y - b.minY
        switch (rotation % 360 + 360) % 360 {
        case 90: return CGPoint(x: b.maxX - y, y: b.minY + x)
        case 180: return CGPoint(x: b.maxX - x, y: b.maxY - y)
        case 270: return CGPoint(x: b.minX + y, y: b.maxY - x)
        default: return p
        }
    }

    static func pageRect(_ r: CGRect, box: CGRect, rotation: Int) -> CGRect {
        let a = pagePoint(CGPoint(x: r.minX, y: r.minY), box: box, rotation: rotation)
        let c = pagePoint(CGPoint(x: r.maxX, y: r.maxY), box: box, rotation: rotation)
        return CGRect(x: min(a.x, c.x), y: min(a.y, c.y), width: abs(a.x - c.x), height: abs(a.y - c.y))
    }

    // MARK: Annotations (saved natively in the PDF)

    /// A box big enough for `text`, wrapped to fit and centered in `box`.
    static func textRect(for text: String, in box: CGRect, fontSize: CGFloat = 14) -> CGRect {
        let room = box.insetBy(dx: min(24, box.width / 10), dy: min(24, box.height / 10))
        let needed = (text as NSString).boundingRect(with: CGSize(width: max(room.width - 12, 1), height: .greatestFiniteMagnitude),
                                                     options: [.usesLineFragmentOrigin, .usesFontLeading],
                                                     attributes: [.font: UIFont.systemFont(ofSize: fontSize)], context: nil)
        // A little air on each side: the viewer keeps its own small margin inside the box.
        let w = min(ceil(needed.width) + 12, room.width), h = min(ceil(needed.height) + 8, room.height)
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    /// Adds a text box. `rect` is on the page as shown (see `shownBox`).
    @discardableResult
    static func addText(_ text: String, to page: PDFPage, at rect: CGRect, fontSize: CGFloat = 14) -> PDFAnnotation {
        let bounds = pageRect(rect, box: page.bounds(for: .mediaBox), rotation: page.rotation)
        if page.rotation % 360 != 0 {
            // A normal text box always follows the page's own direction, so it would lie sideways here.
            let turned = TurnedTextAnnotation(bounds: bounds, forType: .stamp, withProperties: nil)
            turned.contents = text
            turned.turn = page.rotation
            turned.textSize = fontSize
            page.addAnnotation(turned)
            return turned
        }
        let a = PDFAnnotation(bounds: bounds, forType: .freeText, withProperties: nil)
        a.contents = text
        a.font = UIFont.systemFont(ofSize: fontSize)
        a.fontColor = .black
        a.color = .clear
        let border = PDFBorder()
        border.lineWidth = 0
        a.border = border
        page.addAnnotation(a)
        return a
    }

    /// Adds a hand-drawn signature as a vector ink annotation, scaled into `rect` (on the page as shown).
    /// `strokes` are in the drawing canvas's coordinates (top-left origin) of size `canvas`.
    @discardableResult
    static func addSignature(strokes: [[CGPoint]], canvas: CGSize, to page: PDFPage, in rect: CGRect) -> PDFAnnotation? {
        guard canvas.width > 0, canvas.height > 0, !strokes.isEmpty else { return nil }
        let box = page.bounds(for: .mediaBox)
        let bounds = pageRect(rect, box: box, rotation: page.rotation)
        let a = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        a.color = UIColor(red: 0.05, green: 0.1, blue: 0.35, alpha: 1)
        let border = PDFBorder()
        border.lineWidth = 2
        a.border = border
        let fit = fitRect(for: canvas, in: rect)
        let scale = fit.width / canvas.width
        for stroke in strokes {
            let points = stroke.map { p -> CGPoint in
                // Ink paths are relative to the annotation's origin, with y going up.
                let onPage = pagePoint(CGPoint(x: fit.minX + p.x * scale, y: fit.maxY - p.y * scale), box: box, rotation: page.rotation)
                return CGPoint(x: onPage.x - bounds.minX, y: onPage.y - bounds.minY)
            }
            guard let first = points.first else { continue }
            if points.count == 1 { // a tap: the dot on an i
                a.add(UIBezierPath(ovalIn: CGRect(x: first.x - 0.5, y: first.y - 0.5, width: 1, height: 1)))
                continue
            }
            let path = UIBezierPath()
            path.move(to: first)
            for p in points.dropFirst() { path.addLine(to: p) }
            a.add(path)
        }
        page.addAnnotation(a)
        return a
    }

    static let watermarkText = "Scanned with Scanly"

    /// Free-plan export: a small footer note on every page. Returns a new document.
    static func watermarked(_ doc: PDFDocument) -> PDFDocument {
        guard let data = doc.dataRepresentation(), let copy = PDFDocument(data: data) else { return doc }
        for i in 0..<copy.pageCount {
            guard let page = copy.page(at: i) else { continue }
            let b = shownBox(of: page)
            addText(watermarkText, to: page, at: CGRect(x: b.midX - 70, y: b.minY + 6, width: 140, height: 16), fontSize: 8)
        }
        return copy
    }

    // MARK: Compress

    enum Quality: String, CaseIterable, Identifiable {
        case high = "High", medium = "Medium", small = "Smallest"
        var id: String { rawValue }
        var jpeg: CGFloat { self == .high ? 0.7 : self == .medium ? 0.5 : 0.3 }
        /// Render scale relative to 72 dpi page points.
        var scale: CGFloat { self == .high ? 2.0 : self == .medium ? 1.5 : 1.1 }
    }

    /// Re-renders every page as a JPEG. Much smaller for scans; text becomes image.
    static func compressed(_ doc: PDFDocument, quality: Quality) -> Data {
        // Memory: each page render (~8 MB bitmap at High) is drained per page and only its JPEG bytes are kept;
        // before, every render stayed in the autorelease pool and a 300-page PDF needed GBs.
        var pages: [(CGRect, Data)] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                var box = page.bounds(for: .mediaBox)
                if page.rotation % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
                let size = CGSize(width: box.width * quality.scale, height: box.height * quality.scale)
                let thumb = page.thumbnail(of: size, for: .mediaBox)
                guard let jpeg = thumb.jpegData(compressionQuality: quality.jpeg) else { return }
                pages.append((CGRect(origin: .zero, size: box.size), jpeg))
            }
        }
        return renderPDF(pageRects: pages.map { $0.0 }) { i in
            autoreleasepool { UIImage(data: pages[i].1)?.draw(in: pages[i].0) }
        }
    }

    /// Renders one PDF page per rect, each with exactly that size.
    /// `beginPage(withBounds:pageInfo:)` kept the renderer's default page size on iOS 26, so equal-size pages share one
    /// renderer and mixed sizes are rendered page by page and joined with PDFKit.
    static func renderPDF(pageRects: [CGRect], draw: (Int) -> Void) -> Data {
        guard let first = pageRects.first else { return Data() }
        if pageRects.allSatisfy({ $0.size == first.size }) {
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first.size)).pdfData { ctx in
                for i in pageRects.indices {
                    ctx.beginPage()
                    draw(i)
                }
            }
        }
        let out = PDFDocument()
        var sources: [PDFDocument] = [] // keep source documents alive while their pages are copied
        for (i, rect) in pageRects.enumerated() {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: rect.size)).pdfData { ctx in
                ctx.beginPage()
                draw(i)
            }
            guard let doc = PDFDocument(data: data), let page = doc.page(at: 0)?.copy() as? PDFPage else { continue }
            sources.append(doc)
            out.insert(page, at: out.pageCount)
        }
        let result = out.dataRepresentation() ?? Data()
        sources.removeAll()
        return result
    }

    // MARK: OCR

    /// Recognised text of every page, pages separated by blank lines.
    static func recognizeText(_ doc: PDFDocument) async -> String {
        var out: [String] = []
        for i in 0..<doc.pageCount {
            if Task.isCancelled { break } // the sheet was closed
            guard let page = doc.page(at: i) else { continue }
            // Pages that already contain text don't need OCR.
            if let existing = page.string?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
                out.append(existing)
                continue
            }
            let b = page.bounds(for: .mediaBox)
            // autoreleasepool: free each page render right away instead of keeping all of them until OCR ends.
            let cg: CGImage? = autoreleasepool {
                page.thumbnail(of: CGSize(width: b.width * 2, height: b.height * 2), for: .mediaBox).cgImage
            }
            guard let cg else { continue }
            let text = await Task.detached(priority: .userInitiated) { () -> String in
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                do { try VNImageRequestHandler(cgImage: cg).perform([request]) } catch { return "" }
                return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
            }.value
            if !text.isEmpty { out.append(text) }
        }
        return out.joined(separator: "\n\n")
    }
}

/// Text for a page that is shown turned: drawn upright for the reader. Saving keeps the drawing in the PDF.
final class TurnedTextAnnotation: PDFAnnotation {
    /// The page's rotation when the text was added.
    var turn = 0
    var textSize: CGFloat = 14

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let size = turn % 180 != 0 ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        UIGraphicsPushContext(context)
        context.saveGState()
        context.translateBy(x: bounds.midX, y: bounds.midY)
        context.rotate(by: CGFloat(turn) * .pi / 180)
        context.translateBy(x: -size.width / 2, y: size.height / 2)
        context.scaleBy(x: 1, y: -1) // UIKit text is drawn from the top down
        ((contents ?? "") as NSString).draw(in: CGRect(origin: .zero, size: size).insetBy(dx: 4, dy: 2), withAttributes: [
            .font: UIFont.systemFont(ofSize: textSize), .foregroundColor: UIColor.black,
        ])
        context.restoreGState()
        UIGraphicsPopContext()
    }
}
