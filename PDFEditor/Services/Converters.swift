import PDFKit
import UIKit
import WebKit

/// Turning PDFs into other files and other files into PDFs. Everything happens on the iPhone.
enum Converters {

    // MARK: ZIP (a Word file is a ZIP of XML files)

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var c = UInt32(index)
        for _ in 0..<8 { c = (c & 1) == 1 ? (0xEDB8_8320 ^ (c >> 1)) : (c >> 1) }
        return c
    }

    /// The checksum ZIP files use. Pure, tested.
    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        for byte in data { c = crcTable[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) }
        return c ^ 0xFFFF_FFFF
    }

    /// A ZIP file of these files, stored without squeezing them. Pure, tested.
    static func zip(_ files: [(name: String, data: Data)]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
        var out = Data()
        var directory = Data()
        for file in files {
            let name = Array(file.name.utf8)
            let crc = crc32(file.data)
            let size = UInt32(file.data.count)
            let offset = UInt32(out.count)
            // Local header: signature, version 2.0, no flags, stored, time, date.
            var local: [UInt8] = [0x50, 0x4B, 0x03, 0x04, 20, 0, 0, 0, 0, 0, 0, 0, 0x21, 0]
            local += le32(crc) + le32(size) + le32(size) + le16(name.count) + le16(0)
            out.append(contentsOf: local)
            out.append(contentsOf: name)
            out.append(file.data)
            var central: [UInt8] = [0x50, 0x4B, 0x01, 0x02, 20, 0, 20, 0, 0, 0, 0, 0, 0, 0, 0x21, 0]
            central += le32(crc) + le32(size) + le32(size) + le16(name.count) + le16(0) + le16(0) + le16(0) + le16(0)
            central += le32(0) + le32(offset)
            directory.append(contentsOf: central)
            directory.append(contentsOf: name)
        }
        let start = UInt32(out.count)
        out.append(directory)
        var end: [UInt8] = [0x50, 0x4B, 0x05, 0x06, 0, 0, 0, 0]
        end += le16(files.count) + le16(files.count) + le32(UInt32(directory.count)) + le32(start) + le16(0)
        out.append(contentsOf: end)
        return out
    }

    /// The files of a ZIP that stores them without squeezing, as `zip` makes it. Nil for any other ZIP. Pure, tested.
    static func unzipStored(_ data: Data) -> [(name: String, data: Data)]? {
        let bytes = [UInt8](data)
        func le16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
        func le32(_ at: Int) -> Int { le16(at) | le16(at + 2) << 16 }
        var files: [(name: String, data: Data)] = []
        var at = 0
        while at + 30 <= bytes.count, bytes[at] == 0x50, bytes[at + 1] == 0x4B, bytes[at + 2] == 0x03, bytes[at + 3] == 0x04 {
            let flags = le16(at + 6), method = le16(at + 8)
            let size = le32(at + 18), nameLength = le16(at + 26), extraLength = le16(at + 28)
            guard method == 0, flags & 0x08 == 0 else { return nil }
            let start = at + 30 + nameLength + extraLength
            guard size >= 0, start + size <= bytes.count else { return nil }
            let name = String(decoding: bytes[(at + 30)..<(at + 30 + nameLength)], as: UTF8.self)
            files.append((name: name, data: Data(bytes[start..<(start + size)])))
            at = start + size
        }
        // The list of files must follow the last file, or the ZIP was cut off.
        guard !files.isEmpty, at + 4 <= bytes.count, bytes[at] == 0x50, bytes[at + 1] == 0x4B, bytes[at + 2] == 0x01, bytes[at + 3] == 0x02 else { return nil }
        return files
    }

    // MARK: PDF to Word

    static func xmlEscaped(_ text: String) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            default:
                // XML 1.0 has no place for control characters.
                if scalar.value < 0x20 && scalar != "\t" { out += " " } else { out.unicodeScalars.append(scalar) }
            }
        }
        return out
    }

    /// One line of a page for the Word file.
    struct WordLine: Equatable {
        var text: String
        var size: CGFloat = 11
        var bold = false
        var gapBefore = false
    }

    /// The lines of every page, top to bottom, with their size and weight.
    static func wordLines(of doc: PDFDocument) -> [[WordLine]] {
        var pages: [[WordLine]] = []
        for index in 0..<doc.pageCount {
            guard let page = doc.page(at: index) else { continue }
            var lines: [WordLine] = []
            var lastBottom: CGFloat?
            for selection in page.selection(for: page.bounds(for: .mediaBox))?.selectionsByLine() ?? [] {
                let text = (selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                let box = selection.bounds(for: page)
                var font: UIFont?
                if let rich = selection.attributedString, rich.length > 0 {
                    font = rich.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
                }
                let size = TextEditing.fontSize(reported: font?.pointSize, lineHeight: box.height)
                let gap: Bool = lastBottom.map { $0 - box.maxY > 0.9 * box.height } ?? false
                lines.append(WordLine(text: text, size: size, bold: font.map(TextEditing.isBold) ?? false, gapBefore: gap))
                lastBottom = box.minY
            }
            pages.append(lines)
        }
        return pages
    }

    /// The main XML of a Word file with these pages. Pure, tested.
    static func wordXML(_ pages: [[WordLine]]) -> String {
        var body = ""
        for (index, lines) in pages.enumerated() {
            if index > 0 { body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" }
            for line in lines {
                if line.gapBefore { body += "<w:p/>" }
                let half = Int((line.size * 2).rounded())
                body += "<w:p><w:pPr><w:spacing w:after=\"0\"/></w:pPr><w:r><w:rPr>"
                    + (line.bold ? "<w:b/>" : "") + "<w:sz w:val=\"\(half)\"/></w:rPr>"
                    + "<w:t xml:space=\"preserve\">\(xmlEscaped(line.text))</w:t></w:r></w:p>"
            }
        }
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>"
            + body
            + "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/><w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\"/></w:sectPr>"
            + "</w:body></w:document>"
    }

    /// A Word file (.docx) with the words of the PDF: lines, sizes, bold and page breaks. Pictures and the
    /// exact layout are not carried over. Nil when the PDF has no text, as a scan.
    static func wordFile(from doc: PDFDocument) -> Data? {
        let pages = wordLines(of: doc)
        guard pages.contains(where: { !$0.isEmpty }) else { return nil }
        let types = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
            + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
            + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
            + "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>"
            + "</Types>"
        let rels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
            + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>"
            + "</Relationships>"
        return zip([
            (name: "[Content_Types].xml", data: Data(types.utf8)),
            (name: "_rels/.rels", data: Data(rels.utf8)),
            (name: "word/document.xml", data: Data(wordXML(pages).utf8)),
        ])
    }

    // MARK: PDF to text and pictures

    /// The words of the PDF, pages apart by an empty line. Empty for a scan.
    static func text(of doc: PDFDocument) -> String {
        var parts: [String] = []
        for index in 0..<doc.pageCount {
            let text = (doc.page(at: index)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { parts.append(text) }
        }
        return parts.joined(separator: "\n\n")
    }

    /// Every page as a JPEG picture, twice as sharp as the screen needs.
    static func pictures(of doc: PDFDocument, scale: CGFloat = 2) -> [Data] {
        var out: [Data] = []
        for index in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: index) else { return }
                var box = page.bounds(for: .mediaBox)
                if page.rotation % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
                let size = CGSize(width: box.width * scale, height: box.height * scale)
                // One pixel per point: the size is already scaled, and the screen’s own scale would triple it.
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
                    UIColor.white.setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    page.thumbnail(of: size, for: .mediaBox).draw(in: CGRect(origin: .zero, size: size))
                }
                if let jpeg = image.jpegData(compressionQuality: 0.85) { out.append(jpeg) }
            }
        }
        return out
    }

    /// A smaller copy of the PDF, or nil when squeezing the pages does not make it at least a tenth smaller.
    static func smaller(_ doc: PDFDocument, than bytes: Int) -> Data? {
        for quality in [PDFOps.Quality.medium, PDFOps.Quality.small] {
            let data = PDFOps.compressed(doc, quality: quality)
            if bytes <= 0 || Double(data.count) < Double(bytes) * 0.9 { return data }
        }
        return nil
    }

    // MARK: Pictures to PDF

    /// One page per picture, the page as large as the picture fits on a letter-size sheet. Pure, tested.
    static func pdf(fromPictures pictures: [UIImage]) -> Data? {
        let usable = pictures.filter { $0.size.width > 0 && $0.size.height > 0 }
        guard !usable.isEmpty else { return nil }
        return UIGraphicsPDFRenderer(bounds: PDFOps.letter).pdfData { ctx in
            for picture in usable {
                autoreleasepool {
                    let wide = picture.size.width > picture.size.height
                    let sheet = wide ? CGRect(x: 0, y: 0, width: PDFOps.letter.height, height: PDFOps.letter.width) : PDFOps.letter
                    ctx.beginPage(withBounds: sheet, pageInfo: [:])
                    picture.draw(in: PDFOps.fitRect(for: picture.size, in: sheet.insetBy(dx: 18, dy: 18)))
                }
            }
        }
    }

    // MARK: Word and other documents to PDF

    /// File kinds the iPhone can lay out as pages.
    static let documentExtensions = ["docx", "doc", "rtf", "txt", "xlsx", "xls", "pptx", "ppt", "html", "htm", "csv"]

    /// A Word, Excel, PowerPoint, text or web file as a PDF, laid out by the iPhone's own viewer.
    @MainActor
    static func pdf(fromDocument url: URL) async -> Data? {
        // Plain and rich text need no viewer: they are laid out directly, which cannot hang.
        if let text = plainOrRichText(at: url) {
            return DocumentPrinter.print(UISimpleTextPrintFormatter(attributedText: text))
        }
        if let data = await DocumentPrinter().render(url) { return data }
        // The viewer sometimes fails to start the first time.
        return await DocumentPrinter().render(url)
    }

    /// The contents of a .txt, .csv or .rtf file, ready to print. Nil for other kinds. Tested.
    static func plainOrRichText(at url: URL) -> NSAttributedString? {
        let kind = url.pathExtension.lowercased()
        let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.black]
        if kind == "rtf" {
            return try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        }
        guard kind == "txt" || kind == "csv", let data = try? Data(contentsOf: url) else { return nil }
        let text = String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
        return NSAttributedString(string: text, attributes: body)
    }
}

/// Loads a document into a hidden web view and prints its pages into a PDF.
@MainActor
final class DocumentPrinter: NSObject, WKNavigationDelegate {
    private var web: WKWebView?
    private var waiting: CheckedContinuation<Data?, Never>?

    func render(_ url: URL) async -> Data? {
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 612, height: 792))
        view.navigationDelegate = self
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        // A web view lays its pages out only inside a window.
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        scenes.first?.windows.first?.insertSubview(view, at: 0)
        web = view
        view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        let data: Data? = await withCheckedContinuation { continuation in
            waiting = continuation
            DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in self?.finish(nil) }
        }
        view.removeFromSuperview()
        web = nil
        return data
    }

    private func finish(_ data: Data?) {
        guard let continuation = waiting else { return }
        waiting = nil
        continuation.resume(returning: data)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Give the viewer a moment to lay the pages out.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.waiting != nil else { return }
            self.finish(Self.print(webView.viewPrintFormatter()))
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(nil) }

    /// What a printer would print, as a PDF on letter-size pages with half-inch margins.
    static func print(_ formatter: UIPrintFormatter) -> Data? {
        let renderer = UIPrintPageRenderer()
        renderer.addPrintFormatter(formatter, startingAtPageAt: 0)
        let paper = PDFOps.letter
        renderer.setValue(NSValue(cgRect: paper), forKey: "paperRect")
        renderer.setValue(NSValue(cgRect: paper.insetBy(dx: 36, dy: 36)), forKey: "printableRect")
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, paper, nil)
        let count = renderer.numberOfPages
        for index in 0..<count {
            UIGraphicsBeginPDFPage()
            renderer.drawPage(at: index, in: UIGraphicsGetPDFContextBounds())
        }
        UIGraphicsEndPDFContext()
        guard count > 0, data.length > 0 else { return nil }
        return data as Data
    }
}
