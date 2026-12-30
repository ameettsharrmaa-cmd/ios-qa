import Foundation
import UIKit
import PDFKit
import CoreText

enum ConversionError: LocalizedError, Equatable {
    case notFound
    case unreadable
    case locked
    case empty
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .notFound: return "Conversion failed: Document not found"
        case .unreadable: return "Conversion failed: the file could not be read"
        case .locked: return "Conversion failed: the PDF is password protected"
        case .empty: return "Conversion failed: the document has no text"
        case .unsupported(let format): return "Conversion failed: \(format) is not available for this file"
        }
    }
}

/// Fonts for styled text (the editor and the PDF made from a Word file).
enum TextStyling {
    static func font(size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        if traits.isEmpty { return base }
        guard let descriptor = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: descriptor, size: size)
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

/// The conversions of the Convert screen, done on the device.
/// The Android app sends them to its server; the format lists are the same.
enum ConversionEngine {
    /// A4 in points.
    static let paper = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 54

    /// The target formats offered for a kind of file (`availableFormats` of the Android screen).
    static func availableFormats(for type: DocFileType?) -> [String] {
        guard let type else { return ["PDF"] }
        switch type {
        case .docx, .doc: return ["PDF", "TXT"]
        case .xlsx, .xls: return ["PDF", "CSV"]
        case .pptx, .ppt: return ["PDF"]
        case .txt: return ["PDF", "DOCX"]
        case .pdf: return ["DOCX", "TXT"]
        case .unknown: return ["PDF"]
        }
    }

    /// The bytes of the converted file. Can be called from any thread; the Convert screen calls it off the
    /// main thread. Only a web page is drawn on the main thread, because UIKit's HTML drawing needs it.
    static func convert(url: URL, type: DocFileType, targetFormat: String) throws -> Data {
        guard FileManager.default.fileExists(atPath: url.path) else { throw ConversionError.unreadable }
        let target = targetFormat.uppercased()
        switch target {
        case "PDF":
            return try toPDF(url: url, type: type)
        case "TXT":
            return Data(try toText(url: url, type: type).utf8)
        case "CSV":
            guard type == .xlsx || type == .xls else { throw ConversionError.unsupported(target) }
            return Data(try toCSV(url: url).utf8)
        case "DOCX":
            return try toDocx(url: url, type: type)
        default:
            throw ConversionError.unsupported(target)
        }
    }

    // MARK: To PDF

    static func toPDF(url: URL, type: DocFileType) throws -> Data {
        switch type {
        case .docx, .doc:
            let content = DocxParser.parse(url: url)
            if content.paragraphs.isEmpty && content.tables.isEmpty { throw ConversionError.unreadable }
            return textPDF(wordAttributedText(content))
        case .xlsx, .xls:
            let content = XlsxParser.parse(url: url)
            if content.sheets.isEmpty { throw ConversionError.unreadable }
            return textPDF(plainAttributedText(DocumentTextLoader.sheetText(content), size: 10))
        case .pptx, .ppt:
            let content = PptxParser.parse(url: url)
            if content.slides.isEmpty { throw ConversionError.unreadable }
            return textPDF(plainAttributedText(DocumentTextLoader.slideText(content), size: 12))
        case .pdf:
            throw ConversionError.unsupported("PDF")
        case .txt, .unknown:
            let ending = url.pathExtension.lowercased()
            if ending == "html" || ending == "htm" {
                let html = DocumentTextLoader.readText(url)
                if html.isEmpty { throw ConversionError.empty }
                return htmlPDFOnMain(html)
            }
            if type == .unknown, let image = UIImage(contentsOfFile: url.path) {
                return imagePDF(image)
            }
            let text = DocumentTextLoader.readText(url)
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw ConversionError.empty }
            return textPDF(plainAttributedText(text, size: 11))
        }
    }

    static func plainAttributedText(_ text: String, size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * 0.2
        return NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size),
            .foregroundColor: UIColor.black,
            .paragraphStyle: paragraph,
        ])
    }

    /// The paragraphs with their formatting (sizes as in the Android Word viewer), then the tables row by row.
    static func wordAttributedText(_ content: DocxContent) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for paragraph in content.paragraphs {
            out.append(NSAttributedString(string: paragraph.text + "\n", attributes: attributes(for: paragraph)))
        }
        for table in content.tables {
            out.append(plainAttributedText("\n", size: 11))
            for row in table.rows {
                out.append(plainAttributedText(row.joined(separator: "\t") + "\n", size: 11))
            }
        }
        return out
    }

    static func attributes(for paragraph: DocxParagraph) -> [NSAttributedString.Key: Any] {
        var size: CGFloat = 12
        if paragraph.isHeading && paragraph.headingLevel <= 1 {
            size = 22
        } else if paragraph.isHeading && paragraph.headingLevel == 2 {
            size = 18
        } else if paragraph.isHeading {
            size = 16
        } else if paragraph.fontSize > 0 {
            size = CGFloat(min(max(paragraph.fontSize, 8), 64))
        }
        let style = NSMutableParagraphStyle()
        style.lineSpacing = size * 0.2
        style.paragraphSpacing = size * 0.4
        switch paragraph.alignment.uppercased() {
        case "CENTER": style.alignment = .center
        case "RIGHT", "END": style.alignment = .right
        case "BOTH", "JUSTIFY": style.alignment = .justified
        default: style.alignment = .left
        }
        var attributes: [NSAttributedString.Key: Any] = [
            .font: TextStyling.font(size: size, bold: paragraph.isBold || paragraph.isHeading, italic: paragraph.isItalic),
            .foregroundColor: UIColor.black,
            .paragraphStyle: style,
        ]
        if paragraph.isUnderline {
            attributes[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return attributes
    }

    /// Lays the text out one page at a time with Core Text.
    static func textPDF(_ text: NSAttributedString) -> Data {
        let paperRect = CGRect(origin: .zero, size: paper)
        let box = paperRect.insetBy(dx: margin, dy: margin)
        let framesetter = CTFramesetterCreateWithAttributedString(text as CFAttributedString)
        let path = CGPath(rect: CGRect(x: box.minX, y: margin, width: box.width, height: box.height), transform: nil)
        let total = text.length
        let pageHeight: CGFloat = paper.height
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
                    cg.translateBy(x: 0, y: pageHeight)
                    cg.scaleBy(x: 1, y: -1)
                    CTFrameDraw(frame, cg)
                    cg.restoreGState()
                    // A line taller than the page would stall forever; skip one character in that case.
                    start += max(visible.length, 1)
                }
            } while start < total
        }
    }

    /// Draws the web page on the main thread, from whatever thread this is called on.
    static func htmlPDFOnMain(_ html: String) -> Data {
        if Thread.isMainThread {
            return MainActor.assumeIsolated { htmlPDF(html) }
        }
        return DispatchQueue.main.sync {
            MainActor.assumeIsolated { htmlPDF(html) }
        }
    }

    @MainActor
    static func htmlPDF(_ html: String) -> Data {
        let paperRect = CGRect(origin: .zero, size: paper)
        let renderer = PaperRenderer(paper: paperRect, printable: paperRect.insetBy(dx: 40, dy: 40))
        renderer.addPrintFormatter(UIMarkupTextPrintFormatter(markupText: html), startingAtPageAt: 0)
        let pages = max(renderer.numberOfPages, 1)
        return UIGraphicsPDFRenderer(bounds: paperRect).pdfData { ctx in
            renderer.prepare(forDrawingPages: NSRange(location: 0, length: pages))
            for index in 0..<pages {
                ctx.beginPage()
                renderer.drawPage(at: index, in: paperRect)
            }
        }
    }

    /// One page with the picture as large as fits inside the margins.
    static func imagePDF(_ image: UIImage) -> Data {
        let paperRect = CGRect(origin: .zero, size: paper)
        let box = paperRect.insetBy(dx: 24, dy: 24)
        let imageWidth: CGFloat = max(image.size.width, 1)
        let imageHeight: CGFloat = max(image.size.height, 1)
        let scale: CGFloat = min(box.width / imageWidth, box.height / imageHeight)
        let width: CGFloat = imageWidth * scale
        let height: CGFloat = imageHeight * scale
        let target = CGRect(x: box.midX - width / 2, y: box.midY - height / 2, width: width, height: height)
        return UIGraphicsPDFRenderer(bounds: paperRect).pdfData { ctx in
            ctx.beginPage()
            image.draw(in: target)
        }
    }

    // MARK: To text, CSV, Word

    static func toText(url: URL, type: DocFileType) throws -> String {
        switch type {
        case .docx, .doc:
            let content = DocxParser.parse(url: url)
            if content.paragraphs.isEmpty { throw ConversionError.unreadable }
            return DocumentTextLoader.wordText(content)
        case .pdf:
            return try pdfPageTexts(url).joined(separator: "\n\n")
        default:
            throw ConversionError.unsupported("TXT")
        }
    }

    /// The first sheet as comma-separated values: the header row, then the rows.
    static func toCSV(url: URL) throws -> String {
        let content = XlsxParser.parse(url: url)
        guard let sheet = content.sheets.first else { throw ConversionError.unreadable }
        var lines: [String] = []
        if !sheet.headers.isEmpty { lines.append(csvLine(sheet.headers)) }
        for row in sheet.rows { lines.append(csvLine(row)) }
        return lines.joined(separator: "\n") + "\n"
    }

    static func csvLine(_ fields: [String]) -> String {
        fields.map { field -> String in
            let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
            if !needsQuotes { return field }
            return "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }.joined(separator: ",")
    }

    static func toDocx(url: URL, type: DocFileType) throws -> Data {
        var lines: [String] = []
        switch type {
        case .txt:
            let text = DocumentTextLoader.readText(url)
            lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        case .pdf:
            for (index, page) in try pdfPageTexts(url).enumerated() {
                if index > 0 { lines.append("") }
                lines.append(contentsOf: page.components(separatedBy: "\n"))
            }
        default:
            throw ConversionError.unsupported("DOCX")
        }
        return DocxWriter.data(paragraphs: lines.map { DocxParagraph(text: $0) })
    }

    /// The text of every page. A locked PDF and a PDF without any text are errors.
    static func pdfPageTexts(_ url: URL) throws -> [String] {
        guard let document = PDFDocument(url: url) else { throw ConversionError.unreadable }
        if document.isLocked { throw ConversionError.locked }
        var pages: [String] = []
        var hasText = false
        for index in 0..<document.pageCount {
            let text = (document.page(at: index)?.string ?? "")
                .replacingOccurrences(of: "\r\n", with: "\n")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { hasText = true }
            pages.append(text)
        }
        if !hasText { throw ConversionError.empty }
        return pages
    }
}

/// What the PDF viewer needs to know before it shows a file.
enum PdfInfo {
    enum Status: Equatable {
        case unreadable
        case locked
        case open(pages: Int)
    }

    static func state(of url: URL) -> Status {
        guard let document = PDFDocument(url: url) else { return .unreadable }
        if document.isLocked { return .locked }
        return .open(pages: document.pageCount)
    }
}
