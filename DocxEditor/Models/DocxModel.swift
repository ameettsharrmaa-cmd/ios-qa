import Foundation

/// The subset of a Word document this app understands. Pure value types: the reader
/// produces it from document.xml, the writer serializes it, and the editor converts it
/// to and from NSAttributedString.

struct DocxRun: Equatable {
    var text: String
    var bold = false
    var italic = false
    var underline = false
    var strike = false
    /// Font size in points. nil = the paragraph's default (12 pt body, heading size for headings).
    var size: Double? = nil
    /// Text colour as RRGGBB. nil = automatic (black, or the heading colour).
    var color: String? = nil
    /// Highlight colour as RRGGBB.
    var highlight: String? = nil
    /// Web or mail address when the text is a link.
    var link: String? = nil
    /// Ids of the review comments attached to this text.
    var comments: [String] = []
    /// The formatting this text has in the file it was read from.
    var format = Carried<RunFormat>()

    func sameStyle(as other: DocxRun) -> Bool {
        bold == other.bold && italic == other.italic && underline == other.underline && strike == other.strike
            && size == other.size && color == other.color && highlight == other.highlight
            && link == other.link && comments == other.comments && format.value === other.format.value
    }
}

struct DocxImage: Equatable {
    var data: Data
    /// "png", "jpeg" or "gif".
    var ext: String
    /// Display size in points (0 = unknown, use the image's own size).
    var width: Double
    var height: Double
    /// The picture element in the file: position, cropping and borders.
    var origin = Carried<ImageOrigin>()
}

/// The small number in the text that points to a footnote or endnote.
struct DocxNote: Equatable {
    enum Kind: String {
        case footnote, endnote
    }

    var kind: Kind
    /// The note's id in footnotes.xml or endnotes.xml.
    var id: String
    /// The number shown to the reader.
    var number: Int

    /// Identifies the note across both files.
    var key: String { kind.rawValue + "/" + id }

    /// The label as raised characters, for places that only draw plain text.
    var raisedLabel: String {
        let raised: [Character: Character] = ["0": "⁰", "1": "¹", "2": "²", "3": "³", "4": "⁴", "5": "⁵", "6": "⁶",
                                              "7": "⁷", "8": "⁸", "9": "⁹", "i": "ⁱ", "v": "ᵛ", "x": "ˣ", "l": "ˡ", "c": "ᶜ"]
        return String(label.map { raised[$0] ?? $0 })
    }

    /// 1, 2, 3 for footnotes and i, ii, iii for endnotes, as in Word.
    var label: String {
        guard kind == .endnote else { return String(number) }
        var left = number
        var out = ""
        for (value, digits) in [(100, "c"), (90, "xc"), (50, "l"), (40, "xl"), (10, "x"), (9, "ix"), (5, "v"), (4, "iv"), (1, "i")] {
            while left >= value {
                out += digits
                left -= value
            }
        }
        return out
    }
}

enum DocxInline: Equatable {
    case run(DocxRun)
    case image(DocxImage)
    case note(DocxNote)

    var textRun: DocxRun? {
        if case .run(let r) = self { return r }
        return nil
    }
}

enum DocxListKind: String, Equatable {
    case off, bullet, numbered
}

enum DocxAlignment: String, CaseIterable, Equatable {
    case left, center, right, justify
}

struct DocxParagraph: Equatable {
    var inlines: [DocxInline] = []
    /// 0 = body text, 1...3 = Heading 1...3.
    var heading = 0
    var alignment: DocxAlignment = .left
    var list: DocxListKind = .off
    /// The number of a numbered item that carries on after other text ("1. … text … 2. …").
    /// nil = the item simply follows the one above it, or starts a list at 1.
    var listStart: Int? = nil
    /// The "• " or "3. " in front of it in the editor.
    var marker = Carried<String>()
    var origin = Carried<ParagraphOrigin>()

    var runs: [DocxRun] { inlines.compactMap { $0.textRun } }
    var text: String { runs.map(\.text).joined() }
}

/// One table cell with everything in it: formatting, links, pictures, notes and comments.
struct DocxCell: Equatable {
    var paragraphs: [DocxParagraph] = []
    /// How many columns the cell covers.
    var span = 1
    /// Vertical merge: "restart" on the top cell, "continue" on the ones below it.
    var merge: String?
    /// Width in twips. nil = as wide as its columns.
    var width: Int?
    /// Background colour as RRGGBB.
    var fill: String?

    /// The words of the cell, one line per paragraph.
    var text: String { editText.replacingOccurrences(of: "\u{2028}", with: "\n") }

    /// Like `text`, but line breaks inside a paragraph stay different from new paragraphs.
    var editText: String { paragraphs.map(\.text).joined(separator: "\n") }

    /// What the table picture shows: note numbers and pictures get a stand-in.
    var displayText: String {
        paragraphs.map { p in
            p.inlines.map { inline -> String in
                switch inline {
                case .run(let r): return r.text.replacingOccurrences(of: "\u{2028}", with: "\n")
                case .image: return "[Picture]"
                case .note(let n): return n.raisedLabel
                }
            }.joined()
        }.joined(separator: "\n")
    }

    /// Puts in edited words. Paragraphs that didn't change are left alone, and in those that did only the
    /// changed part is replaced, so formatting, links, notes and comments around it stay.
    mutating func setText(_ newText: String) {
        guard newText != editText else { return }
        let lines = newText.components(separatedBy: "\n")
        var head = 0
        while head < min(lines.count, paragraphs.count), paragraphs[head].text == lines[head] { head += 1 }
        var tail = 0
        while tail < min(lines.count, paragraphs.count) - head,
              paragraphs[paragraphs.count - 1 - tail].text == lines[lines.count - 1 - tail] { tail += 1 }
        let old = Array(paragraphs[head..<(paragraphs.count - tail)])
        var middle: [DocxParagraph] = []
        for (i, line) in lines[head..<(lines.count - tail)].enumerated() {
            var p = i < old.count ? old[i] : DocxParagraph()
            if i >= old.count, let like = middle.last ?? (head > 0 ? paragraphs[head - 1] : nil) {
                p.alignment = like.alignment
                p.list = like.list
            }
            p.replaceText(with: line)
            middle.append(p)
        }
        paragraphs = Array(paragraphs[..<head]) + middle + Array(paragraphs[(paragraphs.count - tail)...])
    }
}

extension DocxParagraph {
    /// Replaces only the characters that differ, inside the run they belong to. Works on Unicode scalars:
    /// a run may end in the middle of a Hindi syllable, so counting whole characters would go wrong.
    mutating func replaceText(with newText: String) {
        let old = Array(text.unicodeScalars), new = Array(newText.unicodeScalars)
        guard old != new else { return }
        var head = 0
        while head < min(old.count, new.count), old[head] == new[head] { head += 1 }
        var tail = 0
        while tail < min(old.count, new.count) - head, old[old.count - 1 - tail] == new[new.count - 1 - tail] { tail += 1 }
        let cut = head..<(old.count - tail)
        func string(_ scalars: ArraySlice<Unicode.Scalar>) -> String {
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars)
            return String(view)
        }
        var insert = string(new[head..<(new.count - tail)])
        let hasRuns = inlines.contains { $0.textRun != nil }
        var position = 0
        var result: [DocxInline] = []
        for inline in inlines {
            guard var run = inline.textRun else {
                result.append(inline)
                continue
            }
            let letters = Array(run.text.unicodeScalars)
            let start = position, end = position + letters.count
            position = end
            let from = min(max(cut.lowerBound, start), end), to = min(max(cut.upperBound, start), end)
            var words = string(letters[..<(from - start)])
            if !insert.isEmpty, cut.lowerBound <= end {
                words += insert
                insert = ""
            }
            words += string(letters[(to - start)...])
            run.text = words
            if !words.isEmpty { result.append(.run(run)) }
        }
        if !hasRuns { result.insert(.run(DocxRun(text: insert)), at: 0) }
        inlines = result
    }
}

struct DocxTable: Equatable {
    /// The words of every cell in a full grid, what search, export and the preview work with.
    var rows: [[String]]
    /// The complete cells of a table read from a file. Empty for a table made in the app until it is saved.
    var cells: [[DocxCell]] = []
    /// Column widths in twips. Empty = equal columns.
    var columnWidths: [Int] = []
    var origin = Carried<TableOrigin>()

    init(rows: [[String]]) {
        self.rows = rows
    }

    init(cells: [[DocxCell]], columnWidths: [Int] = []) {
        self.cells = cells
        self.columnWidths = columnWidths
        rows = []
        rows = grid { $0.text }
    }

    /// A table made in the app equals the same table read back from its file.
    static func == (a: DocxTable, b: DocxTable) -> Bool {
        a.rows == b.rows && (a.cells.isEmpty || b.cells.isEmpty || (a.cells == b.cells && a.columnWidths == b.columnWidths))
    }

    /// Cells with their note numbers, as drawn in the editor and in PDFs.
    var displayRows: [[String]] { cells.isEmpty ? rows : grid { $0.displayText } }

    private func grid(_ value: (DocxCell) -> String) -> [[String]] {
        let lines = cells.map { row in row.flatMap { [value($0)] + Array(repeating: "", count: max($0.span, 1) - 1) } }
        let columns = lines.map(\.count).max() ?? 0
        return lines.map { $0 + Array(repeating: "", count: columns - $0.count) }
    }

    /// The same table with a full cell for every position, ready to be edited.
    var editable: DocxTable {
        guard cells.isEmpty else { return self }
        return DocxTable(cells: rows.map { row in
            row.map { text in
                DocxCell(paragraphs: text.components(separatedBy: "\n").map {
                    DocxParagraph(inlines: $0.isEmpty ? [] : [.run(DocxRun(text: $0))])
                })
            }
        })
    }

    mutating func setText(_ text: String, row: Int, cell: Int) {
        guard cells.indices.contains(row), cells[row].indices.contains(cell) else { return }
        cells[row][cell].setText(text)
        rows = grid { $0.text }
    }

    /// Adds an empty row laid out like the last one.
    mutating func addRow() {
        guard let last = cells.last else { return }
        cells.append(last.map { DocxCell(paragraphs: [DocxParagraph()], span: $0.span, width: $0.width, fill: $0.fill) })
        rows = grid { $0.text }
    }
}

enum DocxBlock: Equatable {
    case paragraph(DocxParagraph)
    case table(DocxTable)
}

struct DocxModel: Equatable {
    var blocks: [DocxBlock]
    /// The file it was read from.
    var source = Carried<DocxSource>()

    static let empty = DocxModel(blocks: [.paragraph(DocxParagraph())])

    var paragraphs: [DocxParagraph] {
        blocks.compactMap { block -> DocxParagraph? in
            if case .paragraph(let p) = block { return p }
            return nil
        }
    }

    /// Every paragraph, those in table cells included.
    var allParagraphs: [DocxParagraph] {
        blocks.flatMap { block -> [DocxParagraph] in
            switch block {
            case .paragraph(let p): return [p]
            case .table(let t): return t.cells.flatMap { row in row.flatMap(\.paragraphs) }
            }
        }
    }

    var tables: [DocxTable] {
        blocks.compactMap { block -> DocxTable? in
            if case .table(let t) = block { return t }
            return nil
        }
    }

    /// Plain text with list markers restored and table cells separated by tabs.
    var plainText: String {
        var lines: [String] = []
        var number = 0
        for block in blocks {
            switch block {
            case .paragraph(let p):
                if p.list == .numbered { number = p.listStart ?? (number + 1) } else { number = 0 }
                let prefix: String
                switch p.list {
                case .bullet: prefix = "• "
                case .numbered: prefix = "\(number). "
                case .off: prefix = ""
                }
                lines.append(prefix + p.text.replacingOccurrences(of: "\u{2028}", with: "\n"))
            case .table(let t):
                number = 0
                lines.append(contentsOf: t.rows.map { $0.joined(separator: "\t") })
            }
        }
        return lines.joined(separator: "\n")
    }
}

/// Shared typographic constants (document points, not screen points).
enum DocxMetrics {
    static let bodySize: Double = 12
    static let headingColorHex = "1E40AF"
    static let linkColorHex = "0563C1"

    static func headingSize(_ level: Int) -> Double {
        switch level {
        case 1: return 20
        case 2: return 16
        case 3: return 14
        default: return bodySize
        }
    }

    /// Word's named highlight colours.
    static let highlightNames: [(name: String, hex: String)] = [
        ("yellow", "FFFF00"), ("green", "00FF00"), ("cyan", "00FFFF"), ("magenta", "FF00FF"),
        ("blue", "0000FF"), ("red", "FF0000"), ("darkBlue", "000080"), ("darkCyan", "008080"),
        ("darkGreen", "008000"), ("darkMagenta", "800080"), ("darkRed", "800000"), ("darkYellow", "808000"),
        ("darkGray", "808080"), ("lightGray", "C0C0C0"), ("black", "000000"), ("white", "FFFFFF"),
    ]

    static func highlightHex(forName name: String) -> String? {
        highlightNames.first { $0.name.lowercased() == name.lowercased() }?.hex
    }

    static func highlightName(forHex hex: String) -> String? {
        highlightNames.first { $0.hex == hex.uppercased() }?.name
    }
}

/// Small helper for building documents in code (templates, sample data, tests).
struct DocBuilder {
    private(set) var blocks: [DocxBlock] = []

    mutating func heading(_ text: String, level: Int = 1, align: DocxAlignment = .left) {
        blocks.append(.paragraph(DocxParagraph(inlines: [.run(DocxRun(text: text))], heading: level, alignment: align)))
    }

    mutating func text(_ text: String, bold: Bool = false, italic: Bool = false, size: Double? = nil,
                       color: String? = nil, align: DocxAlignment = .left) {
        let inlines: [DocxInline] = text.isEmpty ? [] : [.run(DocxRun(text: text, bold: bold, italic: italic, size: size, color: color))]
        blocks.append(.paragraph(DocxParagraph(inlines: inlines, alignment: align)))
    }

    mutating func runs(_ runs: [DocxRun], align: DocxAlignment = .left) {
        blocks.append(.paragraph(DocxParagraph(inlines: runs.map { DocxInline.run($0) }, alignment: align)))
    }

    mutating func bullets(_ items: [String]) {
        for item in items {
            blocks.append(.paragraph(DocxParagraph(inlines: [.run(DocxRun(text: item))], list: .bullet)))
        }
    }

    mutating func numbered(_ items: [String]) {
        for item in items {
            blocks.append(.paragraph(DocxParagraph(inlines: [.run(DocxRun(text: item))], list: .numbered)))
        }
    }

    mutating func table(_ rows: [[String]]) {
        blocks.append(.table(DocxTable(rows: rows)))
    }

    mutating func blank() {
        blocks.append(.paragraph(DocxParagraph()))
    }

    var model: DocxModel {
        DocxModel(blocks: blocks.isEmpty ? [.paragraph(DocxParagraph())] : blocks)
    }

    /// One paragraph per line of plain text (used when importing .txt files).
    static func plain(_ text: String) -> DocxModel {
        var b = DocBuilder()
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        for line in normalized.components(separatedBy: "\n") { b.text(line) }
        return b.model
    }
}
