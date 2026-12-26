import Foundation

/// The text the viewer and the editor show for a file (`loadPlainText` in the Android view models).
enum DocumentTextLoader {
    /// The viewer never puts more than this many characters on screen.
    static let displayLimit = 200_000

    /// Text of any kind of file, as the viewer shows it.
    static func viewerText(url: URL, type: DocFileType) -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "File not found: \(url.path)" }
        switch type {
        case .docx, .doc:
            return wordText(DocxParser.parse(url: url))
        case .xlsx, .xls:
            return sheetText(XlsxParser.parse(url: url))
        case .pptx, .ppt:
            return slideText(PptxParser.parse(url: url))
        case .txt, .pdf, .unknown:
            return readText(url)
        }
    }

    /// Text of a file as the editor loads it: Word files through the reader, everything else as raw text.
    static func editorText(url: URL, type: DocFileType) -> String {
        guard FileManager.default.fileExists(atPath: url.path) else { return "" }
        switch type {
        case .docx, .doc:
            return wordText(DocxParser.parse(url: url))
        default:
            return readText(url)
        }
    }

    static func wordText(_ content: DocxContent) -> String {
        content.paragraphs.map { $0.text }.joined(separator: "\n")
    }

    static func sheetText(_ content: XlsxContent) -> String {
        var out = ""
        for sheet in content.sheets {
            out += "=== " + sheet.name + " ===\n"
            if !sheet.headers.isEmpty {
                out += sheet.headers.joined(separator: "\t") + "\n"
            }
            for row in sheet.rows {
                out += row.joined(separator: "\t") + "\n"
            }
            out += "\n"
        }
        return out
    }

    static func slideText(_ content: PptxContent) -> String {
        var out = ""
        for (index, slide) in content.slides.enumerated() {
            out += "--- Slide \(index + 1) ---\n"
            out += slide.title + "\n"
            for line in slide.content {
                out += "• " + line + "\n"
            }
            out += "\n"
        }
        return out
    }

    static func readText(_ url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        return decodeText(data)
    }

    /// Text in the encoding it was saved in: UTF-16 with a byte-order mark, UTF-8, else Windows-1252 / Latin-1.
    static func decodeText(_ data: Data) -> String {
        let start = [UInt8](data.prefix(2))
        if start == [0xFF, 0xFE] || start == [0xFE, 0xFF], let text = String(data: data, encoding: .utf16) {
            return text
        }
        if let text = String(data: data, encoding: .utf8) {
            return text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        }
        if let text = String(data: data, encoding: .windowsCP1252) { return text }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    /// Pages shown in the viewer's bottom bar: one per 1800 characters, at least one.
    static func pageCount(_ text: String) -> Int {
        max(text.utf16.count / 1800, 1)
    }

    /// What is put on screen: the text, cut when it is very long.
    static func displayText(_ text: String) -> String {
        if text.utf16.count <= displayLimit { return text }
        return String(text.prefix(displayLimit))
    }
}
