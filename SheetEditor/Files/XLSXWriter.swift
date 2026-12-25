import Foundation

/// Writes a minimal, valid SpreadsheetML package that Excel, Numbers and Google Sheets open:
/// [Content_Types].xml, _rels/.rels, docProps, xl/workbook.xml (+ rels), one worksheet per sheet,
/// xl/styles.xml and xl/sharedStrings.xml. Entries are stored (no compression) with CRC-32.
enum XLSXWriter {
    static let mainNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    static let relNS = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    static let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"

    static func write(_ source: Workbook, date: Date = Date()) -> Data {
        var workbook = source
        var strings = SharedStrings()
        var styles = StyleRegistry()
        let names = sheetNames(workbook.sheets.map(\.name))
        // A name Excel doesn't allow is changed in the formulas that use it too.
        for (i, name) in names.enumerated() where workbook.sheets[i].name != name { workbook.renameSheet(i, to: name) }
        let known = Set(names.map { $0.lowercased() })

        var sheetXML: [String] = []
        for (i, sheet) in workbook.sheets.enumerated() {
            sheetXML.append(worksheet(sheet, selected: i == 0, sheetNames: known, strings: &strings, styles: &styles))
        }

        var zip = ZipWriter(date: date)
        zip.add("[Content_Types].xml", data: Data(contentTypes(sheetCount: workbook.sheets.count).utf8))
        zip.add("_rels/.rels", data: Data(rootRels.utf8))
        zip.add("docProps/core.xml", data: Data(coreProps(title: workbook.name, date: date).utf8))
        zip.add("docProps/app.xml", data: Data(appProps.utf8))
        zip.add("xl/workbook.xml", data: Data(workbookXML(names, definedNames: definedNamesXML(workbook)).utf8))
        zip.add("xl/_rels/workbook.xml.rels", data: Data(workbookRels(sheetCount: workbook.sheets.count).utf8))
        for (i, xml) in sheetXML.enumerated() {
            zip.add("xl/worksheets/sheet\(i + 1).xml", data: Data(xml.utf8))
        }
        zip.add("xl/styles.xml", data: Data(styles.xml.utf8))
        zip.add("xl/sharedStrings.xml", data: Data(strings.xml.utf8))
        return zip.finish()
    }

    // MARK: Parts

    static func contentTypes(sheetCount: Int) -> String {
        var s = header + "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">"
        s += "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>"
        s += "<Default Extension=\"xml\" ContentType=\"application/xml\"/>"
        s += "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>"
        for i in 1...max(sheetCount, 1) {
            s += "<Override PartName=\"/xl/worksheets/sheet\(i).xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>"
        }
        s += "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>"
        s += "<Override PartName=\"/xl/sharedStrings.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sharedStrings+xml\"/>"
        s += "<Override PartName=\"/docProps/core.xml\" ContentType=\"application/vnd.openxmlformats-package.core-properties+xml\"/>"
        s += "<Override PartName=\"/docProps/app.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.extended-properties+xml\"/>"
        return s + "</Types>"
    }

    static let rootRels = header
        + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        + "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>"
        + "<Relationship Id=\"rId2\" Type=\"http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties\" Target=\"docProps/core.xml\"/>"
        + "<Relationship Id=\"rId3\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties\" Target=\"docProps/app.xml\"/>"
        + "</Relationships>"

    static let appProps = header
        + "<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/extended-properties\">"
        + "<Application>XLS Sheets</Application></Properties>"

    static func coreProps(title: String, date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        let stamp = f.string(from: date)
        return header
            + "<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" "
            + "xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" "
            + "xmlns:dcmitype=\"http://purl.org/dc/dcmitype/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\">"
            + "<dc:title>\(XMLEscape.escape(title))</dc:title><dc:creator>XLS Sheets</dc:creator>"
            + "<dcterms:created xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:created>"
            + "<dcterms:modified xsi:type=\"dcterms:W3CDTF\">\(stamp)</dcterms:modified>"
            + "</cp:coreProperties>"
    }

    static func workbookXML(_ names: [String], definedNames: String = "") -> String {
        var s = header + "<workbook xmlns=\"\(mainNS)\" xmlns:r=\"\(relNS)\">"
        s += "<bookViews><workbookView activeTab=\"0\"/></bookViews><sheets>"
        for (i, name) in names.enumerated() {
            s += "<sheet name=\"\(XMLEscape.escape(name))\" sheetId=\"\(i + 1)\" r:id=\"rId\(i + 1)\"/>"
        }
        // Ask Excel to recalculate on open so every formula is fresh.
        s += "</sheets>" + definedNames + "<calcPr calcId=\"191029\" fullCalcOnLoad=\"1\"/></workbook>"
        return s
    }

    /// Names that came with the file. Those of a deleted sheet, of another file or of a filter are left out.
    static func definedNamesXML(_ workbook: Workbook) -> String {
        var s = ""
        for name in workbook.definedNames ?? [] {
            guard let title = name.attributes["name"], title != "_xlnm._FilterDatabase",
                  !FormulaRewriter.outsideReads(of: "=" + name.text).needsMissingPart else { continue }
            var attributes = name.attributes
            attributes["localSheetId"] = nil
            if let id = name.sheet {
                guard let index = workbook.sheets.firstIndex(where: { $0.id == id }) else { continue }
                attributes["localSheetId"] = String(index)
            }
            s += "<definedName"
            for (key, value) in attributes.sorted(by: { $0.key < $1.key }) { s += " \(key)=\"\(XMLEscape.escape(value))\"" }
            s += ">\(XMLEscape.escape(name.text))</definedName>"
        }
        return s.isEmpty ? "" : "<definedNames>" + s + "</definedNames>"
    }

    static func workbookRels(sheetCount: Int) -> String {
        var s = header + "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">"
        let n = max(sheetCount, 1)
        for i in 1...n {
            s += "<Relationship Id=\"rId\(i)\" Type=\"\(relNS)/worksheet\" Target=\"worksheets/sheet\(i).xml\"/>"
        }
        s += "<Relationship Id=\"rId\(n + 1)\" Type=\"\(relNS)/styles\" Target=\"styles.xml\"/>"
        s += "<Relationship Id=\"rId\(n + 2)\" Type=\"\(relNS)/sharedStrings\" Target=\"sharedStrings.xml\"/>"
        return s + "</Relationships>"
    }

    static func worksheet(_ sheet: Sheet, selected: Bool, sheetNames: Set<String>,
                          strings: inout SharedStrings, styles: inout StyleRegistry) -> String {
        let calc = Calculator(sheet: sheet)
        var s = header + "<worksheet xmlns=\"\(mainNS)\" xmlns:r=\"\(relNS)\">"
        s += "<dimension ref=\"\(sheet.usedRange?.name ?? "A1")\"/>"
        s += "<sheetViews><sheetView workbookViewId=\"0\"\(selected ? " tabSelected=\"1\"" : "")/></sheetViews>"
        s += "<sheetFormatPr defaultRowHeight=\"15\"/>"

        let widths = sheet.colWidths.filter { $0.key >= 0 && $0.key < CellRef.maxCols }.sorted { $0.key < $1.key }
        if !widths.isEmpty {
            s += "<cols>"
            for (col, points) in widths {
                let chars = ((points - 5) / 7 * 100).rounded() / 100
                s += "<col min=\"\(col + 1)\" max=\"\(col + 1)\" width=\"\(max(1, chars))\" customWidth=\"1\"/>"
            }
            s += "</cols>"
        }

        let byRow = Dictionary(grouping: sheet.cells.keys, by: \.row)
        if byRow.isEmpty {
            s += "<sheetData/>"
        } else {
            s += "<sheetData>"
            for row in byRow.keys.sorted() {
                s += "<row r=\"\(row + 1)\">"
                for ref in (byRow[row] ?? []).sorted() {
                    guard let cell = sheet.cells[ref] else { continue }
                    s += cellXML(ref, cell, value: calc.value(at: ref), sheetNames: sheetNames,
                                 strings: &strings, styles: &styles)
                }
                s += "</row>"
            }
            s += "</sheetData>"
        }
        return s + "</worksheet>"
    }

    static func cellXML(_ ref: CellRef, _ cell: Cell, value: FormulaValue, sheetNames: Set<String>,
                        strings: inout SharedStrings, styles: inout StyleRegistry) -> String {
        let styleIndex = styles.index(for: cell.style)
        let r = "r=\"\(ref.name)\"" + (styleIndex > 0 ? " s=\"\(styleIndex)\"" : "")

        if cell.isFormula, !canExport(cell, value: value, sheetNames: sheetNames) {
            // Excel would call the file damaged: keep the value, or what was typed as text.
            switch value {
            case .number(let n): return "<c \(r)><v>\(number(n))</v></c>"
            case .bool(let b): return "<c \(r) t=\"b\"><v>\(b ? 1 : 0)</v></c>"
            case .text(let t): return "<c \(r) t=\"s\"><v>\(strings.index(t))</v></c>"
            case .error, .empty: return "<c \(r) t=\"s\"><v>\(strings.index(cell.input))</v></c>"
            }
        }
        if cell.isFormula {
            let f = "<f>" + XMLEscape.escape(FormulaRewriter.excelBody(String(cell.input.dropFirst()))) + "</f>"
            // A saved value that may be out of date isn't passed on: the other app calculates it again.
            if cell.stale { return "<c \(r)>\(f)</c>" }
            switch value {
            case .number(let n): return "<c \(r)>\(f)<v>\(number(n))</v></c>"
            case .text(let t): return "<c \(r) t=\"str\">\(f)<v>\(XMLEscape.escape(t))</v></c>"
            case .bool(let b): return "<c \(r) t=\"b\">\(f)<v>\(b ? 1 : 0)</v></c>"
            // Errors (including our #CYCLE!) are left for the other app to calculate.
            case .error, .empty: return "<c \(r)>\(f)</c>"
            }
        }

        switch Calculator.constant(cell.input) {
        case .empty:
            return "<c \(r)/>"
        case .number(let n):
            return "<c \(r)><v>\(number(n))</v></c>"
        case .bool(let b):
            return "<c \(r) t=\"b\"><v>\(b ? 1 : 0)</v></c>"
        case .text(let t):
            return "<c \(r) t=\"s\"><v>\(strings.index(t))</v></c>"
        case .error(let e):
            // #CYCLE! and #ERROR! are ours, not Excel error values, so they are stored as text.
            if e == .cycle || e == .syntax { return "<c \(r) t=\"s\"><v>\(strings.index(e.rawValue))</v></c>" }
            return "<c \(r) t=\"e\"><v>\(XMLEscape.escape(e.rawValue))</v></c>"
        }
    }

    /// False for unfinished formulas ("=A1+") and for those that read a sheet, table or file the exported workbook doesn't have.
    private static func canExport(_ cell: Cell, value: FormulaValue, sheetNames: Set<String>) -> Bool {
        if case .error(.syntax) = value, (try? FormulaParser.parse(String(cell.input.dropFirst()))) == nil { return false }
        guard cell.input.contains("!") || cell.input.contains("[") else { return true }
        let reads = FormulaRewriter.outsideReads(of: cell.input)
        return !reads.needsMissingPart && reads.sheets.isSubset(of: sheetNames)
    }

    static func number(_ n: Double) -> String {
        if n == n.rounded(), abs(n) < 1e15 { return String(Int64(n)) }
        return String(n)
    }

    /// Excel sheet names: 1-31 chars, none of []:*?/\, unique ignoring case.
    static func sheetNames(_ raw: [String]) -> [String] {
        var used = Set<String>()
        var out: [String] = []
        for (i, name) in raw.enumerated() {
            var clean = String(name.filter { !"[]:*?/\\".contains($0) })
                .trimmingCharacters(in: CharacterSet(charactersIn: "' ").union(.whitespacesAndNewlines))
            if clean.isEmpty { clean = "Sheet\(i + 1)" }
            clean = String(clean.prefix(31))
            var candidate = clean
            var n = 2
            while used.contains(candidate.lowercased()) {
                let suffix = " (\(n))"
                candidate = String(clean.prefix(31 - suffix.count)) + suffix
                n += 1
            }
            used.insert(candidate.lowercased())
            out.append(candidate)
        }
        return out
    }
}

struct SharedStrings {
    private var lookup: [String: Int] = [:]
    private var list: [String] = []
    private var uses = 0

    mutating func index(_ s: String) -> Int {
        uses += 1
        if let i = lookup[s] { return i }
        list.append(s)
        lookup[s] = list.count - 1
        return list.count - 1
    }

    var xml: String {
        var s = XLSXWriter.header + "<sst xmlns=\"\(XLSXWriter.mainNS)\" count=\"\(uses)\" uniqueCount=\"\(list.count)\">"
        for t in list { s += "<si><t xml:space=\"preserve\">\(XMLEscape.escape(t))</t></si>" }
        return s + "</sst>"
    }
}

/// Builds the fonts, fills and cellXfs tables. Style 0 is the default.
struct StyleRegistry {
    struct FontKey: Hashable { let bold: Bool; let color: String? }
    struct XfKey: Hashable { let numFmt: Int; let font: Int; let fill: Int; let alignment: CellAlignment }

    static let currencyFormatID = 164

    private(set) var fonts: [FontKey] = [FontKey(bold: false, color: nil)]
    /// 0 = none and 1 = gray125 are required by Excel.
    private(set) var fills: [String?] = [nil, nil]
    private(set) var xfs: [XfKey] = [XfKey(numFmt: 0, font: 0, fill: 0, alignment: .auto)]
    private var xfIndex: [XfKey: Int] = [XfKey(numFmt: 0, font: 0, fill: 0, alignment: .auto): 0]
    /// Number formats of other files and other currencies. The first one gets the id after the "$" format.
    private(set) var codes: [String] = [StyleRegistry.currencyCode("$")]
    private var codeIndex: [String: Int] = [:]

    static func formatID(_ f: NumberFormat) -> Int {
        switch f {
        case .general: return 0
        case .number: return 4
        case .currency: return currencyFormatID
        case .percent: return 10
        case .date: return 14
        case .time: return 20
        case .dateTime: return 22
        }
    }

    static func currencyCode(_ symbol: String) -> String {
        "\"\(symbol.replacingOccurrences(of: "\"", with: ""))\"#,##0.00"
    }

    private mutating func formatID(for style: CellStyle) -> Int {
        let code: String
        if let own = style.formatCode {
            code = own
        } else if let id = style.formatID {
            return id
        } else if style.format == .currency, let symbol = style.currency, symbol != "$" {
            code = StyleRegistry.currencyCode(symbol)
        } else {
            return StyleRegistry.formatID(style.format)
        }
        if let i = codeIndex[code] { return StyleRegistry.currencyFormatID + i }
        codes.append(code)
        codeIndex[code] = codes.count - 1
        return StyleRegistry.currencyFormatID + codes.count - 1
    }

    mutating func index(for style: CellStyle) -> Int {
        let font = FontKey(bold: style.bold, color: style.textColor)
        let fontIndex: Int
        if let i = fonts.firstIndex(of: font) { fontIndex = i } else { fonts.append(font); fontIndex = fonts.count - 1 }

        var fillIndex = 0
        if let color = style.fillColor {
            if let i = fills.firstIndex(where: { $0 == color }), i >= 2 { fillIndex = i } else { fills.append(color); fillIndex = fills.count - 1 }
        }
        let key = XfKey(numFmt: formatID(for: style), font: fontIndex, fill: fillIndex, alignment: style.alignment)
        if let i = xfIndex[key] { return i }
        xfs.append(key)
        xfIndex[key] = xfs.count - 1
        return xfs.count - 1
    }

    var xml: String {
        var s = XLSXWriter.header + "<styleSheet xmlns=\"\(XLSXWriter.mainNS)\">"
        s += "<numFmts count=\"\(codes.count)\">"
        for (i, code) in codes.enumerated() {
            s += "<numFmt numFmtId=\"\(StyleRegistry.currencyFormatID + i)\" formatCode=\"\(XMLEscape.escape(code))\"/>"
        }
        s += "</numFmts>"
        s += "<fonts count=\"\(fonts.count)\">"
        for f in fonts {
            s += "<font>" + (f.bold ? "<b/>" : "") + "<sz val=\"11\"/>"
            if let c = f.color { s += "<color rgb=\"FF\(c)\"/>" }
            s += "<name val=\"Calibri\"/><family val=\"2\"/></font>"
        }
        s += "</fonts><fills count=\"\(fills.count)\">"
        s += "<fill><patternFill patternType=\"none\"/></fill><fill><patternFill patternType=\"gray125\"/></fill>"
        for case let color? in fills.dropFirst(2) {
            s += "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF\(color)\"/><bgColor indexed=\"64\"/></patternFill></fill>"
        }
        s += "</fills>"
        s += "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"
        s += "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>"
        s += "<cellXfs count=\"\(xfs.count)\">"
        for x in xfs {
            var attrs = "numFmtId=\"\(x.numFmt)\" fontId=\"\(x.font)\" fillId=\"\(x.fill)\" borderId=\"0\" xfId=\"0\""
            if x.numFmt != 0 { attrs += " applyNumberFormat=\"1\"" }
            if x.font != 0 { attrs += " applyFont=\"1\"" }
            if x.fill != 0 { attrs += " applyFill=\"1\"" }
            if x.alignment == .auto {
                s += "<xf \(attrs)/>"
            } else {
                s += "<xf \(attrs) applyAlignment=\"1\"><alignment horizontal=\"\(x.alignment.rawValue)\"/></xf>"
            }
        }
        s += "</cellXfs><cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles>"
        return s + "</styleSheet>"
    }
}
