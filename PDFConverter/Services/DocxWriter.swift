import Foundation

/// Builds a minimal, valid Word (.docx) package: [Content_Types].xml, _rels/.rels and word/document.xml,
/// zipped with `ZipWriter` (stored, no compression). Pure, tested.
enum DocxWriter {
    static let contentTypes = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/>\
    <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>\
    </Types>
    """

    static let rootRels = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>\
    </Relationships>
    """

    /// `pages` is a list of pages, each a list of paragraphs. Pages are separated by page breaks.
    static func document(title: String? = nil, pages: [[String]], date: Date = Date()) -> Data {
        var zip = ZipWriter(date: date)
        zip.add("[Content_Types].xml", text: contentTypes)
        zip.add("_rels/.rels", text: rootRels)
        zip.add("word/document.xml", text: documentXML(title: title, pages: pages))
        return zip.finalize()
    }

    static func documentXML(title: String?, pages: [[String]]) -> String {
        var body = ""
        if let title, !title.trimmingCharacters(in: .whitespaces).isEmpty {
            body += "<w:p><w:pPr><w:spacing w:after=\"240\"/></w:pPr><w:r><w:rPr><w:b/><w:sz w:val=\"36\"/></w:rPr>"
            body += "<w:t xml:space=\"preserve\">\(escape(title))</w:t></w:r></w:p>"
        }
        for (i, paragraphs) in pages.enumerated() {
            if i > 0 { body += "<w:p><w:r><w:br w:type=\"page\"/></w:r></w:p>" }
            for p in paragraphs {
                body += "<w:p><w:r><w:t xml:space=\"preserve\">\(escape(p))</w:t></w:r></w:p>"
            }
        }
        if body.isEmpty { body = "<w:p/>" }
        // US Letter, 1-inch margins (twentieths of a point).
        let section = "<w:sectPr><w:pgSz w:w=\"12240\" w:h=\"15840\"/>"
            + "<w:pgMar w:top=\"1440\" w:right=\"1440\" w:bottom=\"1440\" w:left=\"1440\" w:header=\"720\" w:footer=\"720\" w:gutter=\"0\"/></w:sectPr>"
        return "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
            + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>"
            + body + section + "</w:body></w:document>"
    }

    /// XML-escapes text and drops characters that are not allowed in XML 1.0 (PDF text often has them).
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for scalar in s.unicodeScalars {
            switch scalar {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            case "\t": out += " "
            default:
                let v = scalar.value
                if v == 0x0A || v == 0x0D {
                    out += " "
                } else if (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || v >= 0x10000 {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out
    }

    /// Turns PDF page text (one line per visual line) into paragraphs:
    /// a blank line or a line ending in . ! ? : ends a paragraph; a trailing hyphen joins words.
    static func paragraphs(from text: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            let t = current.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty { result.append(t) }
            current = ""
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if current.isEmpty {
                current = line
            } else if current.hasSuffix("-") {
                current = String(current.dropLast()) + line
            } else {
                current += " " + line
            }
            if let last = line.last, ".!?:".contains(last) { flush() }
        }
        flush()
        return result
    }
}
