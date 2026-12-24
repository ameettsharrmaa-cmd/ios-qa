import Foundation

enum XLSXError: Error, LocalizedError {
    case noSheets
    case notXLSX

    var errorDescription: String? {
        switch self {
        case .noSheets: return "This workbook has no worksheets."
        case .notXLSX: return "This file isn't an .xlsx workbook."
        }
    }
}

/// Parts of an Excel file that this app doesn't keep. The user is told when such a file is opened.
enum LeftOut: String, CaseIterable {
    case rows, columns, mergedCells, charts, pictures, tables, pivotTables, comments, macros, links, colourRules, lists

    var label: String {
        switch self {
        case .rows: return "rows after \(Sheet.maxRowCount.formatted())"
        case .columns: return "columns after \(Sheet.maxColCount.formatted())"
        case .mergedCells: return "merged cells"
        case .charts: return "charts"
        case .pictures: return "pictures"
        case .tables: return "table designs and filters"
        case .pivotTables: return "pivot tables"
        case .comments: return "comments"
        case .macros: return "macros"
        case .links: return "links"
        case .colourRules: return "automatic cell colors"
        case .lists: return "drop-down lists"
        }
    }

    /// Shown once after opening the file. Nil when everything was kept.
    static func message(_ parts: Set<LeftOut>) -> String? {
        guard !parts.isEmpty else { return nil }
        let list = allCases.filter { parts.contains($0) }.map(\.label).formatted(.list(type: .and))
        return "Not included in this copy: \(list). Your original file is not changed."
    }
}

/// Reads .xlsx packages: workbook.xml, relationships, sharedStrings.xml, styles.xml and worksheets.
enum XLSXReader {
    static func read(_ data: Data, name: String) throws -> Workbook {
        var leftOut = Set<LeftOut>()
        return try read(data, name: name, leftOut: &leftOut)
    }

    /// `leftOut` gets what the file holds that this app doesn't keep.
    static func read(_ data: Data, name: String, leftOut: inout Set<LeftOut>) throws -> Workbook {
        let zip = try ZipReader(data: data)

        // Locate the workbook part through the package relationships.
        var workbookPath = "xl/workbook.xml"
        if let relsData = try? zip.read("_rels/.rels"), let rels = try? XMLTree.parse(relsData) {
            for r in rels.children("Relationship") where (r["Type"] ?? "").hasSuffix("/officeDocument") {
                if let target = r["Target"] { workbookPath = normalize(target, base: "") }
            }
        }
        guard zip.entryName(matching: workbookPath) != nil else { throw XLSXError.notXLSX }
        let baseDir = (workbookPath as NSString).deletingLastPathComponent
        let workbookXML = try XMLTree.parse(try zip.read(workbookPath))

        // Workbook relationships: sheet targets, shared strings and styles.
        var targets: [String: String] = [:]
        var sharedStringsPath = baseDir.isEmpty ? "sharedStrings.xml" : baseDir + "/sharedStrings.xml"
        var stylesPath = baseDir.isEmpty ? "styles.xml" : baseDir + "/styles.xml"
        let relsPath = (baseDir.isEmpty ? "" : baseDir + "/") + "_rels/" + (workbookPath as NSString).lastPathComponent + ".rels"
        if let relsData = try? zip.read(relsPath), let rels = try? XMLTree.parse(relsData) {
            for r in rels.children("Relationship") {
                guard let id = r["Id"], let target = r["Target"] else { continue }
                let path = normalize(target, base: baseDir)
                targets[id] = path
                let type = r["Type"] ?? ""
                if type.hasSuffix("/sharedStrings") { sharedStringsPath = path }
                if type.hasSuffix("/styles") { stylesPath = path }
            }
        }

        let strings = (try? zip.read(sharedStringsPath)).flatMap { try? sharedStrings($0) } ?? []
        let styles = (try? zip.read(stylesPath)).flatMap { try? XMLTree.parse($0) }.map(StyleTable.init) ?? StyleTable()

        let sheetNodes = workbookXML.child("sheets")?.children("sheet") ?? []
        guard !sheetNodes.isEmpty else { throw XLSXError.noSheets }

        // Files from old Macs count days from 1904 instead of 1900.
        let date1904 = ["1", "true"].contains((workbookXML.child("workbookPr")?["date1904"] ?? "").lowercased())
        var sheets: [Sheet] = []
        for (i, node) in sheetNodes.enumerated() {
            let sheetName = node["name"] ?? "Sheet\(i + 1)"
            let fallback = (baseDir.isEmpty ? "" : baseDir + "/") + "worksheets/sheet\(i + 1).xml"
            let path = node["id"].flatMap { targets[$0] } ?? fallback
            guard let partData = (try? zip.read(path)) ?? (try? zip.read(fallback)) else {
                sheets.append(Sheet(name: sheetName))
                continue
            }
            let reader = WorksheetParser(name: sheetName, strings: strings, styles: styles, date1904: date1904)
            try autoreleasepool { try stream(partData, into: reader) }
            sheets.append(reader.finish())
            leftOut.formUnion(reader.leftOut)
        }
        for part in zip.order {
            let path = part.lowercased()
            if path.contains("/charts/") { leftOut.insert(.charts) }
            if path.contains("/media/") { leftOut.insert(.pictures) }
            if path.contains("/tables/") { leftOut.insert(.tables) }
            if path.contains("/pivottables/") { leftOut.insert(.pivotTables) }
            if path.contains("/comments") || path.contains("/threadedcomments") { leftOut.insert(.comments) }
            if path.hasSuffix("vbaproject.bin") { leftOut.insert(.macros) }
        }
        var wb = Workbook(name: name, sheets: sheets)
        let names = (workbookXML.child("definedNames")?.children("definedName") ?? []).map { node -> DefinedName in
            let sheet = node["localSheetId"].flatMap { Int($0) }
            return DefinedName(attributes: node.attributes, text: node.text.trimmingCharacters(in: .whitespacesAndNewlines),
                               sheet: sheet.flatMap { $0 >= 0 && $0 < sheets.count ? sheets[$0].id : nil })
        }
        if !names.isEmpty { wb.definedNames = names }
        wb.modified = Date()
        return wb
    }

    /// Resolves a relationship target against the folder of the part that owns it.
    static func normalize(_ target: String, base: String) -> String {
        if target.hasPrefix("/") { return String(target.dropFirst()) }
        var parts = base.isEmpty ? [] : base.split(separator: "/").map(String.init)
        for piece in target.split(separator: "/").map(String.init) {
            if piece == ".." { _ = parts.popLast() } else if piece != "." { parts.append(piece) }
        }
        return parts.joined(separator: "/")
    }

    /// Streams sharedStrings.xml: one string per <si> (plain <t> or rich-text runs, without <rPh> hints).
    /// Streamed instead of a DOM because a big table holds hundreds of thousands of nodes.
    static func sharedStrings(_ data: Data) throws -> [String] {
        let reader = SharedStringsParser()
        try stream(data, into: reader)
        return reader.strings
    }

    /// Text of an <si> or <is> element: plain <t> or rich-text runs, without phonetic hints (<rPh>).
    static func richText(_ node: XMLElementNode) -> String {
        let text = node.descendants("t", skipping: ["rPh"]).map(\.text).joined()
        return XMLEscape.decodeExcelEscapes(text)
    }

    private static func stream(_ data: Data, into delegate: XMLParserDelegate) throws {
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        guard parser.parse() else {
            throw XMLTree.ParseError(message: parser.parserError?.localizedDescription ?? "unknown error")
        }
    }

    /// Builds a cell from what a <c> element held. `formula` is the raw <f> body, already expanded for shared formulas.
    static func makeCell(type: String, raw: String?, inline: String?, formula: String?,
                         style: CellStyle, strings: [String]) -> Cell {
        var value: String?
        var isText = false
        switch type {
        case "s":
            if let raw, let i = Int(raw.trimmingCharacters(in: .whitespaces)), i >= 0, i < strings.count { value = strings[i] }
            isText = true
        case "inlineStr":
            value = inline.map(XMLEscape.decodeExcelEscapes)
            isText = true
        case "str":
            value = raw.map(XMLEscape.decodeExcelEscapes)
            isText = true
        case "b":
            value = raw.map { $0.trimmingCharacters(in: .whitespaces) == "1" ? "TRUE" : "FALSE" }
        case "e":
            value = raw
        default:
            value = raw.map { $0.trimmingCharacters(in: .whitespaces) }
        }
        if let formula {
            let cleaned = cleanFormula(formula)
            let cached = value.map { isText ? Cell.textInput($0) : $0 }
            return Cell(input: "=" + cleaned, style: style, cached: cached)
        }
        let v = value ?? ""
        return Cell(input: isText ? Cell.textInput(v) : v, style: style)
    }

    /// Drops "_xlfn." style prefixes so our function names match.
    static func cleanFormula(_ body: String) -> String {
        guard body.contains("_xl") else { return body }
        var s = body
        for prefix in ["_xlfn._xlws.", "_xlfn.", "_xlws."] {
            s = s.replacingOccurrences(of: prefix, with: "", options: .caseInsensitive)
        }
        // A function we don't know keeps its prefix, or the exported file would lose it.
        return FormulaRewriter.excelBody(s).caseInsensitiveCompare(body) == .orderedSame ? s : body
    }
}

/// Cell formats from styles.xml, reduced to what the editor supports.
struct StyleTable {
    private(set) var xfs: [CellStyle] = []

    init() {}

    init(_ root: XMLElementNode) {
        var codes: [Int: String] = [:]
        for f in root.child("numFmts")?.children("numFmt") ?? [] {
            if let id = f["numFmtId"].flatMap({ Int($0) }), let code = f["formatCode"] { codes[id] = code }
        }
        let fonts: [(bold: Bool, color: String?)] = (root.child("fonts")?.children("font") ?? []).map { font in
            var bold = false
            if let b = font.child("b") { bold = !["0", "false"].contains((b["val"] ?? "1").lowercased()) }
            return (bold, StyleTable.rgb(font.child("color")?["rgb"]))
        }
        let fills: [String?] = (root.child("fills")?.children("fill") ?? []).map { fill in
            guard let p = fill.child("patternFill"), p["patternType"] == "solid" else { return nil }
            return StyleTable.rgb(p.child("fgColor")?["rgb"])
        }
        for xf in root.child("cellXfs")?.children("xf") ?? [] {
            var style = CellStyle()
            if let fontId = xf["fontId"].flatMap({ Int($0) }), fontId >= 0, fontId < fonts.count {
                style.bold = fonts[fontId].bold
                style.textColor = fonts[fontId].color
            }
            if let fillId = xf["fillId"].flatMap({ Int($0) }), fillId >= 0, fillId < fills.count {
                style.fillColor = fills[fillId]
            }
            let numFmtId = xf["numFmtId"].flatMap { Int($0) } ?? 0
            StyleTable.apply(id: numFmtId, code: codes[numFmtId], to: &style)
            switch xf.child("alignment")?["horizontal"] ?? "" {
            case "left": style.alignment = .left
            case "center", "centerContinuous": style.alignment = .center
            case "right": style.alignment = .right
            default: style.alignment = .auto
            }
            // Black text is the default; storing it would break Dark Mode.
            if style.textColor == "000000" { style.textColor = nil }
            xfs.append(style)
        }
    }

    func style(at index: Int) -> CellStyle {
        index >= 0 && index < xfs.count ? xfs[index] : CellStyle()
    }

    /// "FF16A34A" or "16A34A" -> "16A34A".
    static func rgb(_ argb: String?) -> String? {
        guard let s = argb?.uppercased(), s.count >= 6 else { return nil }
        let hex = String(s.suffix(6))
        guard hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// Sets how the numbers of a cell are shown, and remembers Excel's own format for the export.
    static func apply(id: Int, code: String?, to style: inout CellStyle) {
        guard let code, code.lowercased() != "general" else {
            style.format = builtIn(id)
            if StyleRegistry.formatID(style.format) != id { style.formatID = id }
            return
        }
        let symbol = currencySymbol(code)
        style.format = kind(code, isCurrency: symbol != nil)
        if style.format == .currency, let symbol, symbol != "$" { style.currency = symbol }
        // Our own currency formats don't need to be remembered.
        if style.format != .currency || code != StyleRegistry.currencyCode(symbol ?? "$") { style.formatCode = code }
    }

    private static func builtIn(_ id: Int) -> NumberFormat {
        switch id {
        case 2, 4, 39, 40, 43: return .number
        case 5...8, 42, 44: return .currency
        case 9, 10: return .percent
        case 14...17, 27...31, 36, 50...54, 57, 58: return .date
        case 18...21, 32...35, 45...47, 55, 56: return .time
        case 22: return .dateTime
        default: return .general
        }
    }

    /// The sign in [$€-407], or one written in the format itself.
    private static func currencySymbol(_ code: String) -> String? {
        var rest = code
        while let open = rest.firstIndex(of: "["), let close = rest[open...].firstIndex(of: "]") {
            let inside = rest[rest.index(after: open)..<close]
            if inside.hasPrefix("$") {
                let symbol = inside.dropFirst().prefix { $0 != "-" }.trimmingCharacters(in: .whitespaces)
                if !symbol.isEmpty { return symbol }
            }
            rest.removeSubrange(open...close)
        }
        return rest.first(where: CellFormatter.isCurrencySymbol).map(String.init)
    }

    private static func kind(_ code: String, isCurrency: Bool) -> NumberFormat {
        // Only the first section (positive numbers) counts. Quoted, escaped and padding characters are not format letters.
        var letters = "", bracket = ""
        var inQuote = false, inBracket = false, skipNext = false
        scan: for ch in code.lowercased() {
            if skipNext { skipNext = false; continue }
            if inQuote { inQuote = ch != "\""; continue }
            if inBracket {
                if ch != "]" { bracket.append(ch); continue }
                inBracket = false
                // [h]:mm counts hours past 24. Other brackets hold a colour, a condition or a language.
                if ["h", "hh", "m", "mm", "s", "ss"].contains(bracket) { letters += bracket }
                continue
            }
            switch ch {
            case "\"": inQuote = true
            case "[": inBracket = true; bracket = ""
            case "\\", "_", "*": skipNext = true
            case ";": break scan
            default: letters.append(ch)
            }
        }
        let hasTime = letters.contains("h") || letters.contains("s")
        let hasDate = letters.contains("y") || letters.contains("d")
            || (letters.contains("m") && !hasTime && !letters.contains("0"))
        if hasDate { return hasTime ? .dateTime : .date }
        if hasTime { return .time }
        if isCurrency { return .currency }
        if letters.contains("%") { return .percent }
        if letters.contains("0.00") || letters.contains("#.##") { return .number }
        return .general
    }
}

/// SAX state for sharedStrings.xml.
private final class SharedStringsParser: NSObject, XMLParserDelegate {
    private(set) var strings: [String] = []
    private var depth = 0
    private var inItem = false
    private var rPhDepth = 0
    /// Depth of the <t> whose text is being collected.
    private var textDepth: Int?
    private var current = ""

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        depth += 1
        let name = XMLTree.localName(elementName)
        if depth == 2, name == "si" {
            inItem = true
            current = ""
            rPhDepth = 0
            return
        }
        guard inItem else { return }
        if name == "rPh" {
            rPhDepth += 1
        } else if name == "t", rPhDepth == 0 {
            textDepth = depth
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        defer { depth -= 1 }
        guard inItem else { return }
        if textDepth == depth {
            textDepth = nil
            return
        }
        if depth == 2 {
            strings.append(XMLEscape.decodeExcelEscapes(current))
            inItem = false
        } else if XMLTree.localName(elementName) == "rPh" {
            rPhDepth -= 1
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if textDepth == depth { current += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if textDepth == depth { current += String(decoding: CDATABlock, as: UTF8.self) }
    }
}

/// SAX state for one worksheet: column widths and every <c> in <sheetData>, turned into cells as they stream past.
/// It is streamed with XMLParser instead of built as a DOM: a 100k-row sheet has millions of elements, and a
/// node tree of them took several hundred MB on top of the sheet.
private final class WorksheetParser: NSObject, XMLParserDelegate {
    private let strings: [String]
    private let styles: StyleTable
    private var sheet: Sheet
    /// Local names of the open elements, root first.
    private var path: [String] = []
    private var sharedFormulas: [String: (origin: CellRef, body: String)] = [:]
    private var maxRow = 0, maxCol = 0
    private let date1904: Bool
    private(set) var leftOut = Set<LeftOut>()
    private var rowIndex = -1, colIndex = -1

    // The <c> being read. `cellRef` is nil for a cell past the sheet limits (it is skipped).
    private var inCell = false
    private var cellRef: CellRef?
    private var cellAttrs: [String: String] = [:]
    private var raw: String?
    private var formulaText: String?
    private var formulaAttrs: [String: String] = [:]
    private var inline: String?
    private var inInline = false
    private var rPhDepth = 0
    /// Depth of the element whose text is being collected (<v>, <f> or an inline-string <t>).
    private var textDepth: Int?
    private var text = ""

    init(name: String, strings: [String], styles: StyleTable, date1904: Bool) {
        self.date1904 = date1904
        self.strings = strings
        self.styles = styles
        sheet = Sheet(name: name)
    }

    func finish() -> Sheet {
        sheet.rowCount = min(Sheet.maxRowCount, max(100, maxRow + 51))
        sheet.colCount = min(Sheet.maxColCount, max(26, maxCol + 6))
        return sheet
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let name = XMLTree.localName(elementName)
        let depth = path.count
        let parent = path.last
        path.append(name)

        if inCell {
            guard cellRef != nil else {
                // Past the size limit. A cell with only a colour is no loss.
                if depth == 4 { leftOut.insert(rowIndex >= Sheet.maxRowCount ? .rows : .columns) }
                return
            }
            if depth == 4 {
                switch name {
                case "v" where raw == nil && textDepth == nil:
                    textDepth = path.count
                    text = ""
                case "f" where formulaText == nil && textDepth == nil:
                    formulaAttrs = XMLTree.localAttributes(attributeDict)
                    textDepth = path.count
                    text = ""
                case "is" where inline == nil:
                    inline = ""
                    inInline = true
                default:
                    break
                }
            } else if inInline {
                if name == "rPh" {
                    rPhDepth += 1
                } else if name == "t", rPhDepth == 0, textDepth == nil {
                    textDepth = path.count
                    text = ""
                }
            }
            return
        }

        switch name {
        case "c" where depth == 3 && parent == "row" && path[1] == "sheetData":
            let attrs = XMLTree.localAttributes(attributeDict)
            let ref: CellRef
            if let r = attrs["r"], let parsed = CellRef(r) {
                ref = parsed
            } else {
                ref = CellRef(row: max(rowIndex, 0), col: colIndex + 1)
            }
            colIndex = ref.col
            inCell = true
            cellRef = ref.row < Sheet.maxRowCount && ref.col < Sheet.maxColCount ? ref : nil
            cellAttrs = attrs
            raw = nil
            formulaText = nil
            formulaAttrs = [:]
            inline = nil
            inInline = false
            rPhDepth = 0
            textDepth = nil
        case "row" where depth == 2 && parent == "sheetData":
            if let r = XMLTree.localAttributes(attributeDict)["r"].flatMap({ Int($0) }) { rowIndex = r - 1 } else { rowIndex += 1 }
            colIndex = -1
        case "mergeCell" where depth == 2: leftOut.insert(.mergedCells)
        case "autoFilter" where depth == 1: leftOut.insert(.tables)
        case "hyperlink" where depth == 2: leftOut.insert(.links)
        case "conditionalFormatting" where depth == 1: leftOut.insert(.colourRules)
        case "dataValidation" where depth == 2: leftOut.insert(.lists)
        case "col" where depth == 2 && parent == "cols":
            readColumn(XMLTree.localAttributes(attributeDict))
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let depth = path.count
        let name = path.popLast() ?? XMLTree.localName(elementName)
        guard inCell else { return }

        if textDepth == depth {
            textDepth = nil
            switch name {
            case "v": raw = text
            case "f": formulaText = text
            default: inline = (inline ?? "") + text
            }
            text = ""
            return
        }
        if inInline {
            if name == "rPh" {
                rPhDepth -= 1
                return
            }
            if depth == 5, name == "is" {
                inInline = false
                return
            }
        }
        if depth == 4, name == "c" { finishCell() }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if textDepth == path.count { text += string }
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if textDepth == path.count { text += String(decoding: CDATABlock, as: UTF8.self) }
    }

    private func readColumn(_ col: [String: String]) {
        guard let minText = col["min"], let lo = Int(minText), let widthText = col["width"],
              let chars = Double(widthText) else { return }
        let hi = col["max"].flatMap { Int($0) } ?? lo
        let points = max(Sheet.minColWidth, (chars * 7 + 5).rounded())
        let upper = min(hi, Sheet.maxColCount)
        // Spans like 5...16384 just restate the default width for the rest of the sheet.
        guard lo >= 1, upper >= lo, upper - lo <= 100 else { return }
        for c in lo...upper {
            sheet.colWidths[c - 1] = points
        }
    }

    private func finishCell() {
        inCell = false
        guard let ref = cellRef else { return }
        var style = cellAttrs["s"].flatMap { Int($0) }.map { styles.style(at: $0) } ?? CellStyle()

        var formula: String?
        if let f = formulaText {
            let body = f.trimmingCharacters(in: .whitespacesAndNewlines)
            if formulaAttrs["t"] == "shared", let si = formulaAttrs["si"] {
                if !body.isEmpty {
                    sharedFormulas[si] = (ref, body)
                    formula = body
                } else if let master = sharedFormulas[si] {
                    formula = FormulaRewriter.translate(master.body, dRow: ref.row - master.origin.row,
                                                        dCol: ref.col - master.origin.col)
                }
            } else if !body.isEmpty {
                formula = body
            }
        }

        if raw == nil, inline == nil, formula == nil, style.format == .general {
            // An empty cell isn't kept just for its number format.
            style.formatID = nil
            style.formatCode = nil
        }
        if date1904, style.format == .date || style.format == .dateTime, (cellAttrs["t"] ?? "n") == "n",
           let days = raw.flatMap({ Calculator.parseNumber($0) }) {
            raw = CellFormatter.numberText(days + 1462)
        }
        let cell = XLSXReader.makeCell(type: cellAttrs["t"] ?? "n", raw: raw, inline: inline, formula: formula,
                                       style: style, strings: strings)
        if cell.isEmpty { return }
        sheet.cells[ref] = cell
        maxRow = max(maxRow, ref.row)
        maxCol = max(maxCol, ref.col)
    }
}
