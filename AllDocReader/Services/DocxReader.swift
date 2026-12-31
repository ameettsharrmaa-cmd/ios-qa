import Foundation

/// Shared knowledge about the XML of a Word file.
enum Docx {
    static let wNS = "http://schemas.openxmlformats.org/wordprocessingml/2006/main"
    static let rNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let relBase = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/"
    static let mime = "application/vnd.openxmlformats-officedocument.wordprocessingml.document"

    /// Path of the main part, read from the package relationships ("word/document.xml" in nearly every file).
    static func mainPart(_ package: OfficePackage) -> String {
        if let root = package.tree("_rels/.rels") {
            for rel in root.all("Relationship") {
                let type: String = rel.attr("Type") ?? ""
                if type.hasSuffix("/officeDocument"), let target = rel.attr("Target") {
                    return OfficePackage.resolve(target, from: "")
                }
            }
        }
        return "word/document.xml"
    }

    /// True when an on/off element such as <w:b/> is present and not switched off.
    static func isOn(_ node: XNode?) -> Bool {
        guard let node else { return false }
        let value: String = (node.attr("val") ?? "true").lowercased()
        return !(value == "0" || value == "false" || value == "off")
    }

    /// The runs of a paragraph in reading order, with the element that holds each of them.
    /// Runs inside links, smart tags, inserted text and inline content controls count; deleted text does not.
    static func runs(of paragraph: XNode) -> [(run: XNode, parent: XNode)] {
        var out: [(run: XNode, parent: XNode)] = []
        collectRuns(paragraph, into: &out)
        return out
    }

    private static func collectRuns(_ node: XNode, into out: inout [(run: XNode, parent: XNode)]) {
        for child in node.children {
            switch child.name {
            case "r":
                out.append((run: child, parent: node))
            case "hyperlink", "smartTag", "ins", "fldSimple", "sdtContent", "customXml":
                collectRuns(child, into: &out)
            case "sdt":
                if let content = child.child("sdtContent") { collectRuns(content, into: &out) }
            default:
                break
            }
        }
    }

    static func text(ofRun run: XNode) -> String {
        var s = ""
        for child in run.children {
            switch child.name {
            case "t": s += child.text
            case "tab": s += "\t"
            case "br", "cr": s += "\n"
            case "noBreakHyphen": s += "-"
            default: break
            }
        }
        return s
    }

    static func text(of paragraph: XNode) -> String {
        var s = ""
        for item in runs(of: paragraph) { s += text(ofRun: item.run) }
        return s
    }

    static func styleID(of paragraph: XNode) -> String {
        paragraph.child("pPr")?.child("pStyle")?.attr("val") ?? ""
    }

    static func numID(of paragraph: XNode) -> String? {
        paragraph.child("pPr")?.child("numPr")?.child("numId")?.attr("val")
    }

    static func numLevel(of paragraph: XNode) -> String {
        paragraph.child("pPr")?.child("numPr")?.child("ilvl")?.attr("val") ?? "0"
    }

    /// The number format ("bullet", "decimal" …) of a list paragraph, looked up in numbering.xml.
    static func numFormat(numID: String, level: String, numbering: XNode?) -> String? {
        guard let numbering else { return nil }
        guard let num = numbering.all("num").first(where: { $0.attr("numId") == numID }) else { return nil }
        guard let abstractID = num.child("abstractNumId")?.attr("val") else { return nil }
        guard let abstract = numbering.all("abstractNum").first(where: { $0.attr("abstractNumId") == abstractID }) else { return nil }
        let levels = abstract.all("lvl")
        let lvl = levels.first(where: { $0.attr("ilvl") == level }) ?? levels.first
        return lvl?.child("numFmt")?.attr("val")
    }

    /// Heading level from a style id, the way the Android app reads it. `deep` adds level 4 for other headings.
    static func headingLevel(style: String, deep: Bool) -> Int {
        let name = style.lowercased()
        if name.contains("heading1") || name == "title" { return 1 }
        if name.contains("heading2") { return 2 }
        if name.contains("heading3") { return 3 }
        if deep && name.contains("heading") { return 4 }
        return 0
    }

    /// Text of a table cell: its paragraphs, one per line.
    static func cellText(_ cell: XNode) -> String {
        let lines = cell.descendants("p").map { text(of: $0) }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func tableRows(_ table: XNode) -> [[String]] {
        table.all("tr").map { row in row.all("tc").map { cellText($0) } }
    }
}

enum DocxReadError: LocalizedError {
    case noBody

    var errorDescription: String? { "The Word file has no readable text part." }
}

/// Reads a .docx into blocks (headings, paragraphs, list items, tables, pictures) for the viewer.
enum DocxReader {
    static func read(_ data: Data) throws -> DocumentContent {
        let package = try OfficePackage(data: data)
        let main = Docx.mainPart(package)
        guard let root = package.tree(main), let body = root.child("body") else { throw DocxReadError.noBody }
        let numberingPath = OfficePackage.resolve("numbering.xml", from: main)
        let numbering = package.tree(numberingPath)
        var blocks: [DocBlock] = []
        collect(body, numbering: numbering, pictures: DocxPictures(package, main: main), into: &blocks)
        return DocumentContent(blocks: blocks)
    }

    private static func collect(_ container: XNode, numbering: XNode?, pictures: DocxPictures, into blocks: inout [DocBlock]) {
        for element in container.children {
            switch element.name {
            case "p":
                let found = pictures.pictures(in: element)
                blocks.append(contentsOf: found.before.map { DocBlock.picture($0) })
                if let block = paragraph(element, numbering: numbering) { blocks.append(block) }
                blocks.append(contentsOf: found.after.map { DocBlock.picture($0) })
            case "tbl":
                blocks.append(.table(rows: Docx.tableRows(element)))
                // Pictures in cells are shown under the table.
                blocks.append(contentsOf: pictures.pictures(below: element).map { DocBlock.picture($0) })
            case "sdt":
                if let content = element.child("sdtContent") { collect(content, numbering: numbering, pictures: pictures, into: &blocks) }
            default:
                break
            }
        }
    }

    private static func paragraph(_ p: XNode, numbering: XNode?) -> DocBlock? {
        let text = Docx.text(of: p).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return nil }
        let level = Docx.headingLevel(style: Docx.styleID(of: p), deep: true)
        if let numID = Docx.numID(of: p) {
            let format: String = Docx.numFormat(numID: numID, level: Docx.numLevel(of: p), numbering: numbering) ?? ""
            return .listItem(text: text, ordered: format.contains("decimal"))
        }
        let firstProps = Docx.runs(of: p).first?.run.child("rPr")
        return .paragraph(text: text, level: level,
                          bold: Docx.isOn(firstProps?.child("b")),
                          italic: Docx.isOn(firstProps?.child("i")))
    }

    /// Plain text of the blocks, as the Android `extractText()`.
    static func plainText(_ content: DocumentContent) -> String {
        content.blocks.compactMap { block -> String? in
            switch block {
            case .paragraph(let text, _, _, _): return text
            case .listItem(let text, _): return text
            case .table(let rows): return rows.map { $0.joined(separator: " | ") }.joined(separator: "\n")
            case .picture: return nil
            }
        }.joined(separator: "\n")
    }
}

/// Plain-text (.txt / .log / .csv / .md) reader: one block per paragraph separated by an empty line.
enum TextReader {
    static func decode(_ data: Data) -> String {
        let head = [UInt8](data.prefix(3))
        if head.starts(with: [0xFF, 0xFE]) || head.starts(with: [0xFE, 0xFF]) {
            if let text = String(data: data, encoding: .utf16) { return text }
        }
        var text = String(decoding: data, as: UTF8.self)
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        return text
    }

    static func read(_ data: Data) -> (content: DocumentContent, raw: String) {
        let text = decode(data)
        let normal = text.replacingOccurrences(of: "\r\n", with: "\n")
        var paragraphs: [String] = []
        var current: [String] = []
        for line in normal.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: CharacterSet(charactersIn: " \t")).isEmpty {
                if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paragraphs.append(current.joined(separator: "\n")) }
        let cleaned = paragraphs.map { trimEnd($0) }.filter { !$0.isEmpty }
        var blocks = cleaned.map { DocBlock.paragraph(text: $0, level: 0, bold: false, italic: false) }
        if blocks.isEmpty {
            let whole = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(empty file)" : text
            blocks = [.paragraph(text: whole, level: 0, bold: false, italic: false)]
        }
        return (DocumentContent(blocks: blocks), text)
    }

    private static func trimEnd(_ s: String) -> String {
        var out = s
        while let last = out.last, last == " " || last == "\t" || last == "\n" || last == "\r" { out.removeLast() }
        return out
    }
}
