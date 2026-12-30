import Foundation

/// Writes a .docx from a list of paragraphs, with the same fields as the Android `DocxWriter`
/// (one run per paragraph: alignment, bold, italic, single underline, font size).
enum DocxWriter {
    private static let contentTypes = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        + "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        + "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        + "<Override PartName=\"/word/document.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml\"/>"
        + "</Types>"

    private static let rootRels = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"word/document.xml\"/>"
        + "</Relationships>"

    /// Writes the file. `false` when it could not be written.
    @discardableResult
    static func write(url: URL, paragraphs: [DocxParagraph]) -> Bool {
        do {
            try data(paragraphs: paragraphs).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// True for a file with exactly the parts written here. A file from another program has more parts
    /// (styles, pictures ...), which would be lost when this writer saves over it.
    static func wroteFile(_ data: Data) -> Bool {
        guard let entries = try? ZipReader.entries(data) else { return false }
        return Set(entries.keys) == Set(["[Content_Types].xml", "_rels/.rels", "word/document.xml"])
    }

    static func data(paragraphs: [DocxParagraph]) -> Data {
        var zip = ZipWriter()
        zip.add("[Content_Types].xml", Data(contentTypes.utf8))
        zip.add("_rels/.rels", Data(rootRels.utf8))
        zip.add("word/document.xml", Data(documentXML(paragraphs).utf8))
        return zip.finish()
    }

    static func documentXML(_ paragraphs: [DocxParagraph]) -> String {
        var body = ""
        for paragraph in paragraphs {
            body += paragraphXML(paragraph)
        }
        // A4 with 1-inch margins (twentieths of a point).
        let section = "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/>"
            + "<w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>"
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>"
            + body + section + "</w:body></w:document>"
    }

    private static func paragraphXML(_ paragraph: DocxParagraph) -> String {
        let justify: String
        switch paragraph.alignment {
        case "CENTER": justify = "center"
        case "RIGHT": justify = "right"
        case "BOTH", "JUSTIFY": justify = "both"
        default: justify = "left"
        }
        var run = ""
        if paragraph.isBold { run += "<w:b/>" }
        if paragraph.isItalic { run += "<w:i/>" }
        if paragraph.isUnderline { run += "<w:u w:val=\"single\"/>" }
        if paragraph.fontSize > 0 { run += "<w:sz w:val=\"\(paragraph.fontSize * 2)\"/>" }
        var xml = "<w:p><w:pPr><w:jc w:val=\"\(justify)\"/></w:pPr><w:r>"
        if !run.isEmpty { xml += "<w:rPr>" + run + "</w:rPr>" }
        xml += "<w:t xml:space=\"preserve\">" + XMLTree.escape(singleLine(paragraph.text)) + "</w:t></w:r></w:p>"
        return xml
    }

    /// A paragraph holds one line: line breaks inside the text become spaces.
    private static func singleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }
}
