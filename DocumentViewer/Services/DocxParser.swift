import Foundation

struct DocxContent: Equatable {
    var paragraphs: [DocxParagraph]
    var tables: [DocxTable] = []
    var totalPages: Int = 0
}

struct DocxParagraph: Equatable {
    var text: String
    var isBold: Bool = false
    var isItalic: Bool = false
    var isUnderline: Bool = false
    var fontSize: Int = 12
    var fontFamily: String? = nil
    var alignment: String = "LEFT"
    var isHeading: Bool = false
    var headingLevel: Int = 0
}

struct DocxTable: Equatable {
    var rows: [[String]]
}

/// Reads a .docx the way the Android app does with Apache POI (`core/util/DocxParser.kt`):
/// the paragraphs of the body, one entry each, with the formatting found on their runs, then the tables.
/// A file that cannot be read gives an empty result, never an error.
enum DocxParser {
    static func parse(url: URL) -> DocxContent {
        guard let data = try? Data(contentsOf: url) else { return DocxContent(paragraphs: []) }
        return parse(data: data)
    }

    static func parse(data: Data) -> DocxContent {
        guard let entries = try? ZipReader.entries(data),
              let documentData = entries["word/document.xml"],
              let root = XMLTree.parse(documentData),
              let body = root.child("body") else {
            return DocxContent(paragraphs: [])
        }
        let notes = NoteTexts(entries: entries)
        var paragraphs: [DocxParagraph] = []
        var tables: [DocxTable] = []
        for node in body.children {
            if node.name == "p" {
                paragraphs.append(paragraph(node, notes: notes))
            } else if node.name == "tbl" {
                tables.append(table(node, notes: notes))
            }
        }
        let estimatedPages = max(paragraphs.count / 30, 1)
        return DocxContent(paragraphs: paragraphs, tables: tables, totalPages: estimatedPages)
    }

    // MARK: Paragraphs

    private enum RunPart {
        case run(XNode)
        case contentControl(XNode)
    }

    /// The runs of a paragraph in reading order, also those inside links, fields, tracked insertions and smart tags.
    private static func runParts(_ paragraph: XNode) -> [RunPart] {
        var out: [RunPart] = []
        collectRuns(paragraph, &out)
        return out
    }

    private static func collectRuns(_ node: XNode, _ out: inout [RunPart]) {
        for child in node.children {
            switch child.name {
            case "r":
                out.append(.run(child))
            case "hyperlink", "fldSimple", "ins", "smartTag":
                collectRuns(child, &out)
            case "sdt":
                out.append(.contentControl(child))
            default:
                break
            }
        }
    }

    private static func runText(_ run: XNode) -> String {
        var text = ""
        for child in run.children {
            switch child.name {
            case "t":
                text += child.text
            case "tab", "ptab":
                text += "\t"
            case "br", "cr":
                text += "\n"
            case "footnoteReference":
                text += "[footnoteRef:\(child.attrs["id"] ?? "")]"
            case "endnoteReference":
                text += "[endnoteRef:\(child.attrs["id"] ?? "")]"
            default:
                break
            }
        }
        return text
    }

    /// The text of one paragraph as Apache POI's `XWPFParagraph.getText()` gives it: the runs, then the text of
    /// the footnotes and endnotes that the paragraph points to.
    static func paragraphText(_ paragraph: XNode, notes: NoteTexts?) -> String {
        var text = ""
        var noteText = ""
        for part in runParts(paragraph) {
            switch part {
            case .run(let run):
                text += runText(run)
                guard let notes else { continue }
                for child in run.children {
                    if child.name == "footnoteReference" {
                        noteText += notes.reference(id: child.attrs["id"] ?? "", endnote: false)
                    } else if child.name == "endnoteReference" {
                        noteText += notes.reference(id: child.attrs["id"] ?? "", endnote: true)
                    }
                }
            case .contentControl(let control):
                text += control.collectText(of: "t")
            }
        }
        return text + noteText
    }

    private static func isOn(_ properties: XNode?, _ name: String) -> Bool {
        guard let flag = properties?.child(name) else { return false }
        guard let value = flag.attrs["val"]?.lowercased() else { return true }
        return !(value == "0" || value == "false" || value == "off")
    }

    private static func paragraph(_ node: XNode, notes: NoteTexts) -> DocxParagraph {
        let text = paragraphText(node, notes: notes)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return DocxParagraph(text: "")
        }
        var runs: [XNode] = []
        for part in runParts(node) {
            if case .run(let run) = part { runs.append(run) }
        }
        var bold = false
        var italic = false
        var underline = false
        for run in runs {
            let properties = run.child("rPr")
            if isOn(properties, "b") { bold = true }
            if isOn(properties, "i") { italic = true }
            if let value = properties?.child("u")?.attrs["val"], value.lowercased() != "none" { underline = true }
        }
        let firstProperties = runs.first?.child("rPr")
        var fontSize = 12
        if let halfPoints = firstProperties?.child("sz")?.attrs["val"], let number = Double(halfPoints) {
            let points = Int((number / 2).rounded(.toNearestOrAwayFromZero))
            if points > 0 { fontSize = points }
        }
        let fontFamily = firstProperties?.child("rFonts")?.attrs["ascii"]
        let paragraphProperties = node.child("pPr")
        let styleName = paragraphProperties?.child("pStyle")?.attrs["val"] ?? ""
        let isHeading = styleName.lowercased().hasPrefix("heading")
        var headingLevel = 0
        if isHeading {
            let rest = String(styleName.dropFirst("heading".count)).trimmingCharacters(in: .whitespaces)
            headingLevel = Int(rest) ?? 1
        }
        return DocxParagraph(text: text, isBold: bold, isItalic: italic, isUnderline: underline,
                             fontSize: fontSize, fontFamily: fontFamily,
                             alignment: alignmentName(paragraphProperties?.child("jc")?.attrs["val"]),
                             isHeading: isHeading, headingLevel: headingLevel)
    }

    /// The names of POI's `ParagraphAlignment`.
    private static func alignmentName(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "LEFT" }
        switch value {
        case "start": return "START"
        case "end": return "END"
        case "both": return "BOTH"
        case "center": return "CENTER"
        case "right": return "RIGHT"
        case "left": return "LEFT"
        case "distribute": return "DISTRIBUTE"
        default: return value.uppercased()
        }
    }

    // MARK: Tables

    private static func table(_ node: XNode, notes: NoteTexts) -> DocxTable {
        var rows: [[String]] = []
        for row in node.all("tr") {
            var cells: [String] = []
            for cell in row.all("tc") {
                var text = ""
                for paragraph in cell.all("p") { text += paragraphText(paragraph, notes: notes) }
                cells.append(text)
            }
            rows.append(cells)
        }
        return DocxTable(rows: rows)
    }

    // MARK: Footnotes and endnotes

    /// POI adds the note itself after the paragraph, as "[1: note text] ".
    struct NoteTexts {
        private var footnotes: [String: String] = [:]
        private var endnotes: [String: String] = [:]

        init(entries: [String: Data]) {
            footnotes = NoteTexts.read(entries["word/footnotes.xml"], element: "footnote")
            endnotes = NoteTexts.read(entries["word/endnotes.xml"], element: "endnote")
        }

        private static func read(_ data: Data?, element: String) -> [String: String] {
            guard let data, let root = XMLTree.parse(data) else { return [:] }
            var out: [String: String] = [:]
            for note in root.all(element) {
                guard let id = note.attrs["id"] else { continue }
                let lines = note.all("p").map { DocxParser.paragraphText($0, notes: nil) }
                out[id] = lines.joined(separator: "\n")
            }
            return out
        }

        func reference(id: String, endnote: Bool) -> String {
            let found = endnote ? endnotes[id] : footnotes[id]
            let body = found ?? "!!! End note with ID \"\(id)\" not found in document."
            return "[\(id): \(body)] "
        }
    }
}
