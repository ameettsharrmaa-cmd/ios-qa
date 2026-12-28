import Foundation

/// Shows a number the way Excel would for a cell's number format (the job of POI's DataFormatter on Android).
enum CellNumberFormat {
    static let builtIn: [Int: String] = [
        1: "0", 2: "0.00", 3: "#,##0", 4: "#,##0.00", 9: "0%", 10: "0.00%", 11: "0.00E+00",
        14: "m/d/yy", 15: "d-mmm-yy", 16: "d-mmm", 17: "mmm-yy", 18: "h:mm AM/PM", 19: "h:mm:ss AM/PM",
        20: "h:mm", 21: "h:mm:ss", 22: "m/d/yy h:mm", 37: "#,##0;(#,##0)", 38: "#,##0;(#,##0)",
        39: "#,##0.00;(#,##0.00)", 40: "#,##0.00;(#,##0.00)", 45: "mm:ss", 46: "h:mm:ss", 47: "mm:ss.0",
    ]

    /// A number without a format: whole numbers without decimals, others with up to 10 significant digits.
    static func general(_ value: Double) -> String {
        if !value.isFinite { return "" }
        if value == value.rounded() && abs(value) < 1e15 { return String(Int64(value)) }
        return String(format: "%.10g", value)
    }

    /// One piece of a format code: literal text or a run of format letters.
    private struct Piece {
        var literal: Bool
        var text: String
    }

    /// Splits the first (or negative) section of a format code into literal text and code letters.
    private static func pieces(_ code: String) -> [Piece] {
        var out: [Piece] = []
        func add(_ text: String, literal: Bool) {
            if text.isEmpty { return }
            if let last = out.last, last.literal == literal {
                out[out.count - 1].text += text
            } else {
                out.append(Piece(literal: literal, text: text))
            }
        }
        let chars = Array(code)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                var j = i + 1
                var text = ""
                while j < chars.count && chars[j] != "\"" { text.append(chars[j]); j += 1 }
                add(text, literal: true)
                i = j + 1
            } else if ch == "[" {
                var j = i + 1
                var inside = ""
                while j < chars.count && chars[j] != "]" { inside.append(chars[j]); j += 1 }
                // "[$€-407]" carries a currency sign; colours and conditions are dropped.
                if inside.hasPrefix("$") {
                    let afterDollar = String(inside.dropFirst())
                    let sign: String = afterDollar.components(separatedBy: "-").first ?? ""
                    add(sign, literal: true)
                }
                i = j + 1
            } else if ch == "\\" {
                if i + 1 < chars.count { add(String(chars[i + 1]), literal: true) }
                i += 2
            } else if ch == "_" || ch == "*" {
                // "_x" leaves a gap as wide as x; "*x" repeats x: neither shows a character here.
                i += 2
            } else {
                add(String(ch), literal: false)
                i += 1
            }
        }
        return out
    }

    private static func sections(_ code: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in code {
            if ch == "\"" { quoted.toggle() }
            if ch == ";" && !quoted {
                out.append(current)
                current = ""
            } else {
                current.append(ch)
            }
        }
        out.append(current)
        return out
    }

    static func isDate(_ code: String) -> Bool {
        let letters = pieces(sections(code)[0]).filter { !$0.literal }.map { $0.text }.joined().lowercased()
        if letters.contains("general") { return false }
        if letters.contains("y") || letters.contains("d") || letters.contains("h") || letters.contains("s") { return true }
        return letters.contains("m") && !letters.contains("0") && !letters.contains("#")
    }

    static func format(_ value: Double, formatID: Int, code: String?) -> String {
        let pattern: String = code ?? builtIn[formatID] ?? "General"
        let lower = pattern.lowercased()
        if lower == "general" || pattern == "@" || pattern.isEmpty { return general(value) }
        if isDate(pattern) { return date(value, pattern: pattern) }
        let parts = sections(pattern)
        if value < 0 && parts.count > 1 { return number(abs(value), section: parts[1], negative: false) }
        return number(abs(value), section: parts[0], negative: value < 0)
    }

    private static func number(_ value: Double, section: String, negative: Bool) -> String {
        let list = pieces(section)
        var prefix = ""
        var suffix = ""
        var code = ""
        for piece in list {
            if piece.literal {
                if code.isEmpty { prefix += piece.text } else { suffix += piece.text }
                continue
            }
            for ch in piece.text {
                if "0#?.,%Ee+".contains(ch) {
                    code.append(ch)
                } else if ch == "-" && !code.isEmpty && (code.hasSuffix("E") || code.hasSuffix("e")) {
                    code.append(ch)
                } else if code.isEmpty {
                    prefix.append(ch)
                } else {
                    suffix.append(ch)
                }
            }
        }
        if code.isEmpty { return prefix + general(value) + suffix }
        let percent = code.contains("%")
        let shown: Double = percent ? value * 100 : value
        if code.contains("E") || code.contains("e") {
            return (negative ? "-" : "") + prefix + String(format: "%.2E", shown) + suffix
        }
        var decimals = 0
        if let dot = code.firstIndex(of: ".") {
            decimals = code[code.index(after: dot)...].filter { $0 == "0" || $0 == "#" || $0 == "?" }.count
        }
        let grouping = code.contains(",")
        var digits = String(format: "%.\(decimals)f", shown)
        if grouping { digits = group(digits) }
        return (negative ? "-" : "") + prefix + digits + (percent ? "%" : "") + suffix
    }

    /// "1234567.5" -> "1,234,567.5".
    static func group(_ digits: String) -> String {
        let parts = digits.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let whole = Array(parts[0])
        var out = ""
        for (i, ch) in whole.enumerated() {
            let left = whole.count - i
            if i > 0 && left % 3 == 0 && ch != "-" && out.last != "-" { out.append(",") }
            out.append(ch)
        }
        return parts.count > 1 ? out + "." + parts[1] : out
    }

    private static func date(_ serial: Double, pattern: String) -> String {
        let list = pieces(sections(pattern)[0])
        // Runs of the same letter, in order.
        var tokens: [(kind: Character, text: String, literal: Bool)] = []
        var usesAmPm = false
        for piece in list {
            if piece.literal {
                tokens.append((kind: " ", text: piece.text, literal: true))
                continue
            }
            let chars = Array(piece.text)
            var i = 0
            while i < chars.count {
                let rest = String(chars[i...]).uppercased()
                if rest.hasPrefix("AM/PM") {
                    tokens.append((kind: "a", text: "a", literal: false))
                    usesAmPm = true
                    i += 5
                    continue
                }
                if rest.hasPrefix("A/P") {
                    tokens.append((kind: "a", text: "a", literal: false))
                    usesAmPm = true
                    i += 3
                    continue
                }
                let lower: Character = String(chars[i]).lowercased().first ?? chars[i]
                if "ymdhs".contains(lower) {
                    var j = i
                    while j < chars.count && String(chars[j]).lowercased() == String(lower) { j += 1 }
                    tokens.append((kind: lower, text: String(repeating: String(lower), count: j - i), literal: false))
                    i = j
                } else if chars[i] == "0" {
                    // Fractions of a second ("ss.0") are not shown.
                    i += 1
                } else {
                    tokens.append((kind: " ", text: String(chars[i]), literal: true))
                    i += 1
                }
            }
        }
        var format = ""
        for (index, token) in tokens.enumerated() {
            if token.literal {
                format += "'" + token.text.replacingOccurrences(of: "'", with: "''") + "'"
                continue
            }
            let count = token.text.count
            switch token.kind {
            case "y": format += count <= 2 ? "yy" : "yyyy"
            case "d": format += count == 1 ? "d" : (count == 2 ? "dd" : (count == 3 ? "EEE" : "EEEE"))
            case "h": format += usesAmPm ? (count == 1 ? "h" : "hh") : (count == 1 ? "H" : "HH")
            case "s": format += count == 1 ? "s" : "ss"
            case "a": format += "a"
            case "m":
                var previous: Character = " "
                var k = index - 1
                while k >= 0 { if !tokens[k].literal { previous = tokens[k].kind; break }; k -= 1 }
                var next: Character = " "
                k = index + 1
                while k < tokens.count { if !tokens[k].literal { next = tokens[k].kind; break }; k += 1 }
                if previous == "h" || next == "s" {
                    format += count == 1 ? "m" : "mm"
                } else {
                    format += count == 1 ? "M" : (count == 2 ? "MM" : (count == 3 ? "MMM" : (count == 4 ? "MMMM" : "MMMMM")))
                }
            default: break
            }
        }
        // Excel day 0 is 30 December 1899.
        let seconds: Double = (serial - 25569) * 86400
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = format
        return formatter.string(from: Date(timeIntervalSince1970: seconds.rounded()))
    }
}

enum XlsxError: LocalizedError {
    case noWorkbook

    var errorDescription: String? { "The spreadsheet has no workbook part." }
}

/// Knowledge shared by the .xlsx reader and editor.
enum Xlsx {
    static let mime = "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"

    static func workbookPart(_ package: OfficePackage) -> String {
        if let root = package.tree("_rels/.rels") {
            for rel in root.all("Relationship") {
                let type: String = rel.attr("Type") ?? ""
                if type.hasSuffix("/officeDocument"), let target = rel.attr("Target") {
                    return OfficePackage.resolve(target, from: "")
                }
            }
        }
        return "xl/workbook.xml"
    }

    /// Sheet names with the part that holds each sheet, in workbook order.
    static func sheets(_ package: OfficePackage) throws -> [(name: String, path: String)] {
        let part = workbookPart(package)
        guard let workbook = package.tree(part) else { throw XlsxError.noWorkbook }
        let rels = package.relationships(of: part)
        var out: [(name: String, path: String)] = []
        for sheet in workbook.child("sheets")?.all("sheet") ?? [] {
            let name: String = sheet.attr("name") ?? "Sheet"
            guard let id = sheet.attr("id"), let path = rels[id] else { continue }
            // Chart sheets and macro sheets have no cell grid.
            if !path.contains("worksheets/") { continue }
            out.append((name: name, path: path))
        }
        return out
    }

    /// "BC12" -> (row 11, column 54), both 0-based. Missing digits give row -1.
    static func parseRef(_ ref: String) -> (row: Int, col: Int) {
        var col = 0
        var digits = ""
        for scalar in ref.unicodeScalars {
            let v = Int(scalar.value)
            if v >= 65 && v <= 90 {
                col = col * 26 + (v - 64)
            } else if v >= 97 && v <= 122 {
                col = col * 26 + (v - 96)
            } else if v >= 48 && v <= 57 {
                digits.unicodeScalars.append(scalar)
            }
        }
        let row: Int = (Int(digits) ?? 0) - 1
        return (row: row, col: col - 1)
    }

    /// 0 -> A, 25 -> Z, 26 -> AA …
    static func colName(_ index: Int) -> String {
        var n = index
        var s = ""
        while true {
            let letter = Character(UnicodeScalar(UInt8(65 + n % 26)))
            s.insert(letter, at: s.startIndex)
            n = n / 26 - 1
            if n < 0 { break }
        }
        return s
    }
}

/// Reads an .xlsx into a grid per sheet. Each cell reads as Excel would display it; formula cells also carry
/// their formula for the formula bar. Sheets are capped at 500 rows x 40 columns.
enum XlsxReader {
    static let maxRows = 500
    static let maxCols = 40

    /// `keepAll` also keeps the cells beyond the cap (`SheetContent.beyond`).
    static func read(_ data: Data, keepAll: Bool = false) throws -> WorkbookContent {
        let package = try OfficePackage(data: data)
        let part = Xlsx.workbookPart(package)
        let shared = sharedStrings(package, workbookPart: part)
        let styles = cellFormats(package, workbookPart: part)
        var sheets: [SheetContent] = []
        for entry in try Xlsx.sheets(package) {
            guard let root = package.tree(entry.path) else { continue }
            sheets.append(sheet(root, name: entry.name, shared: shared, styles: styles, keepAll: keepAll))
        }
        return WorkbookContent(sheets: sheets)
    }

    private static func sharedStrings(_ package: OfficePackage, workbookPart: String) -> [String] {
        let path = OfficePackage.resolve("sharedStrings.xml", from: workbookPart)
        guard let root = package.tree(path) else { return [] }
        return root.all("si").map { richText($0) }
    }

    /// Text of a string item: its plain text or the text of its formatted runs (phonetic hints are skipped).
    static func richText(_ node: XNode) -> String {
        var s = ""
        for child in node.children {
            if child.name == "t" { s += child.text }
            if child.name == "r" { s += child.all("t").map { $0.text }.joined() }
        }
        return s
    }

    /// For every cell style index: the number format id and its custom code, if any.
    private static func cellFormats(_ package: OfficePackage, workbookPart: String) -> [(id: Int, code: String?)] {
        let path = OfficePackage.resolve("styles.xml", from: workbookPart)
        guard let root = package.tree(path) else { return [] }
        var custom: [Int: String] = [:]
        for format in root.child("numFmts")?.all("numFmt") ?? [] {
            if let id = Int(format.attr("numFmtId") ?? ""), let code = format.attr("formatCode") { custom[id] = code }
        }
        var out: [(id: Int, code: String?)] = []
        for xf in root.child("cellXfs")?.all("xf") ?? [] {
            let id: Int = Int(xf.attr("numFmtId") ?? "") ?? 0
            out.append((id: id, code: custom[id]))
        }
        return out
    }

    private static func sheet(_ root: XNode, name: String, shared: [String], styles: [(id: Int, code: String?)],
                              keepAll: Bool) -> SheetContent {
        // Row index -> (column index -> cell).
        var grid: [Int: [Int: SheetCell]] = [:]
        var beyond: [Int: [Int: SheetCell]] = [:]
        var lastRowNum = -1
        var nextRow = 0
        var masters: [String: SharedFormula] = [:]
        for row in root.child("sheetData")?.all("row") ?? [] {
            var r = nextRow
            if let given = Int(row.attr("r") ?? "") { r = given - 1 }
            nextRow = r + 1
            lastRowNum = max(lastRowNum, r)
            if r >= maxRows && !keepAll { continue }
            var cells: [Int: SheetCell] = [:]
            var nextCol = 0
            for c in row.all("c") {
                var col = nextCol
                if let ref = c.attr("r") {
                    let parsed = Xlsx.parseRef(ref)
                    if parsed.col >= 0 { col = parsed.col }
                }
                nextCol = col + 1
                if col >= maxCols && !keepAll { continue }
                let made: SheetCell = cell(c, row: r, col: col, shared: shared, styles: styles, masters: &masters)
                if r >= maxRows || col >= maxCols {
                    beyond[r, default: [:]][col] = made
                } else {
                    cells[col] = made
                }
            }
            if r < maxRows { grid[r] = cells }
        }
        let truncated = lastRowNum >= maxRows
        let lastRow: Int = min(lastRowNum, maxRows - 1)
        var rows: [[SheetCell]] = []
        var widest = 0
        if lastRow >= 0 {
            for r in 0...lastRow {
                guard let cells = grid[r], let lastCol = cells.keys.max() else {
                    rows.append([])
                    continue
                }
                var line: [SheetCell] = []
                for col in 0...lastCol { line.append(cells[col] ?? SheetCell("")) }
                widest = max(widest, line.count)
                rows.append(line)
            }
        }
        return SheetContent(name: name, rows: rows, maxCols: widest, truncated: truncated, beyond: beyond)
    }

    /// The first cell of a formula that Excel stored once for a block of cells.
    struct SharedFormula {
        let row: Int
        let col: Int
        let text: String
    }

    /// A formula moved by some rows and columns: relative references move, "$" ones stay.
    static func shiftFormula(_ formula: String, rows: Int, cols: Int) -> String {
        let chars = Array(formula)
        var out = ""
        var i = 0
        var inString = false
        func isWord(_ ch: Character) -> Bool { ch.isLetter || ch.isNumber || ch == "_" || ch == "." }
        func isUpper(_ ch: Character) -> Bool { ch >= "A" && ch <= "Z" }
        func isDigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                inString.toggle()
                out.append(ch)
                i += 1
                continue
            }
            let startsToken = !inString && (ch == "$" || isUpper(ch)) && (i == 0 || !isWord(chars[i - 1]))
            if startsToken {
                var j = i
                var colFixed = false
                if chars[j] == "$" {
                    colFixed = true
                    j += 1
                }
                var letters = ""
                while j < chars.count && isUpper(chars[j]) && letters.count < 3 {
                    letters.append(chars[j])
                    j += 1
                }
                var rowFixed = false
                if j < chars.count && chars[j] == "$" {
                    rowFixed = true
                    j += 1
                }
                var digits = ""
                while j < chars.count && isDigit(chars[j]) {
                    digits.append(chars[j])
                    j += 1
                }
                let next: Character = j < chars.count ? chars[j] : " "
                let endsToken = !(next.isLetter || next == "(" || next == "_")
                if !letters.isEmpty, !digits.isEmpty, endsToken, let rowNumber = Int(digits) {
                    let column = Xlsx.parseRef(letters + "1").col
                    let newColumn: Int = colFixed ? column : column + cols
                    let newRow: Int = rowFixed ? rowNumber : rowNumber + rows
                    if newColumn >= 0 && newRow >= 1 {
                        if colFixed { out += "$" }
                        out += Xlsx.colName(newColumn)
                        if rowFixed { out += "$" }
                        out += String(newRow)
                        i = j
                        continue
                    }
                }
            }
            out.append(ch)
            i += 1
        }
        return out
    }

    private static func cell(_ c: XNode, row: Int, col: Int, shared: [String], styles: [(id: Int, code: String?)],
                             masters: inout [String: SharedFormula]) -> SheetCell {
        let type: String = c.attr("t") ?? "n"
        let raw: String = c.child("v")?.text ?? ""
        var formula: String?
        var isLocked = false
        if let f = c.child("f") {
            var text = f.text
            let kind: String = f.attr("t") ?? ""
            if kind == "array" || kind == "dataTable" { isLocked = true }
            if f.attr("t") == "shared", let key = f.attr("si") {
                if !text.isEmpty {
                    masters[key] = SharedFormula(row: row, col: col, text: text)
                } else if let master = masters[key] {
                    text = shiftFormula(master.text, rows: row - master.row, cols: col - master.col)
                }
            }
            formula = "=" + text
        }
        var value = ""
        var number: FormulaValue?
        var format: CellFormat?
        let styleIndex: Int = Int(c.attr("s") ?? "") ?? 0
        if styleIndex >= 0 && styleIndex < styles.count { format = CellFormat(id: styles[styleIndex].id, code: styles[styleIndex].code) }
        switch type {
        case "s":
            if let index = Int(raw.trimmingCharacters(in: .whitespaces)), index >= 0, index < shared.count { value = shared[index] }
        case "inlineStr":
            if let item = c.child("is") { value = richText(item) }
        case "str":
            value = raw
        case "b":
            let on: Bool = raw.trimmingCharacters(in: .whitespaces) == "1"
            value = on ? "TRUE" : "FALSE"
            number = .bool(on)
        case "e":
            // "#DIV/0!", "#NAME?" …, as Excel shows them.
            value = raw.isEmpty ? "#ERR" : raw
            number = .error(FormulaError(rawValue: raw) ?? .value)
        default:
            if let parsed = Double(raw.trimmingCharacters(in: .whitespaces)) {
                number = .number(parsed)
                if let format {
                    value = CellNumberFormat.format(parsed, formatID: format.id, code: format.code)
                } else {
                    value = CellNumberFormat.general(parsed)
                }
            } else {
                value = raw
            }
        }
        // A formula whose saved result is an empty text has a result; one without any "v" has none.
        if number == nil && type == "str" { number = .text(value) }
        return SheetCell(value, formula: formula, raw: number, format: format, isLocked: isLocked)
    }

    /// Sheet names and rows as text, as the Android `extractText()`.
    static func plainText(_ workbook: WorkbookContent) -> String {
        workbook.sheets.map { sheet -> String in
            let lines = sheet.rows.map { row in row.map { $0.value }.joined(separator: "\t") }
            return sheet.name + "\n" + lines.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }
}

/// Light .xlsx cell editor. Writes the values and formulas of edited cells and keeps everything else.
/// Formula cells are only overwritten when `apply` is told so.
enum XlsxEditor {
    struct CellKey: Hashable {
        let sheet: Int
        let row: Int
        let col: Int
    }

    struct SaveResult {
        let bytes: Data
        let wroteToOriginal: Bool
    }

    /// - Parameters:
    ///   - results: the new results of formulas, typed ones and those of the file.
    ///   - formulas: a text that starts with "=" becomes a formula, and an edit may replace a formula of the file.
    ///     Block formulas are never replaced.
    static func apply(edits: [CellKey: String], results: [CellKey: FormulaValue] = [:], formulas: Bool = false,
                      to data: Data) throws -> Data {
        var package = try OfficePackage(data: data)
        let sheets = try Xlsx.sheets(package)
        let names: [String] = sheets.map { $0.name }
        var formulasChanged = false
        var strings = StringTable(package: package)
        var bySheet: [Int: [(row: Int, col: Int, text: String)]] = [:]
        for (key, text) in edits {
            bySheet[key.sheet, default: []].append((row: key.row, col: key.col, text: text))
        }
        var resultsBySheet: [Int: [(row: Int, col: Int, value: FormulaValue)]] = [:]
        for (key, value) in results where edits[key] == nil {
            resultsBySheet[key.sheet, default: []].append((row: key.row, col: key.col, value: value))
        }
        for index in Set(bySheet.keys).union(resultsBySheet.keys) {
            let list: [(row: Int, col: Int, text: String)] = bySheet[index] ?? []
            guard index >= 0, index < sheets.count, let root = package.tree(sheets[index].path) else { continue }
            guard let sheetData = root.child("sheetData") else { continue }
            let prefix = sheetData.prefix
            for edit in list.sorted(by: { ($0.row, $0.col) < ($1.row, $1.col) }) {
                let row = findRow(edit.row, in: sheetData, prefix: prefix)
                let cell = findCell(row: edit.row, col: edit.col, in: row, prefix: prefix)
                if let old = cell.child("f") {
                    let kind: String = old.attr("t") ?? ""
                    if !formulas || kind == "array" || kind == "dataTable" { continue }
                    if kind == "shared" { unshareFormulas(in: sheetData) }
                    cell.removeAll("f")
                    formulasChanged = true
                }
                if formulas, case .formula(let parsed) = CellEntry.read(edit.text, sheets: names), parsed.isKnown {
                    let key = CellKey(sheet: index, row: edit.row, col: edit.col)
                    writeResult(results[key] ?? .number(0), to: cell, prefix: prefix)
                    cell.children.insert(XNode(prefix + "f", [:], [], text: parsed.text), at: 0)
                    formulasChanged = true
                } else {
                    write(edit.text, to: cell, prefix: prefix, strings: &strings)
                }
            }
            for result in resultsBySheet[index] ?? [] {
                let row = findRow(result.row, in: sheetData, prefix: prefix)
                let cell = findCell(row: result.row, col: result.col, in: row, prefix: prefix)
                if cell.child("f") != nil { writeResult(result.value, to: cell, prefix: prefix) }
            }
            package.set(sheets[index].path, tree: root)
        }
        if strings.changed, let table = strings.root { package.set(strings.path, tree: table) }
        if formulasChanged { removeCalculationChain(&package) }
        markForRecalculation(&package)
        return package.data()
    }

    /// Writes the result of a formula next to it, the way Excel saves one.
    private static func writeResult(_ value: FormulaValue, to cell: XNode, prefix: String) {
        cell.children.removeAll { $0.name == "v" || $0.name == "is" }
        // Links to extra data about the old value.
        cell.setAttr("vm", nil)
        cell.setAttr("cm", nil)
        var type: String?
        var text: String?
        switch value {
        case .blank: text = "0"
        case .number(let number): text = FormulaValue.fullText(number)
        case .text(let shown):
            type = "str"
            text = shown
        case .bool(let on):
            type = "b"
            text = on ? "1" : "0"
        case .error(let error):
            // Excel has no value for a circle: the formula is written without a result.
            if error != .cycle {
                type = "e"
                text = error.rawValue
            }
        }
        cell.setAttr("t", type)
        if let text {
            var at = 0
            if let f = cell.child("f"), let index = cell.index(of: f) { at = index + 1 }
            cell.children.insert(XNode(prefix + "v", [:], [], text: text), at: at)
        }
    }

    /// Gives every cell its own formula where Excel stored one for a block of cells, so that one of them can go.
    private static func unshareFormulas(in sheetData: XNode) {
        var masters: [String: XlsxReader.SharedFormula] = [:]
        for row in sheetData.all("row") {
            for cell in row.all("c") {
                guard let f = cell.child("f"), f.attr("t") == "shared", let id = f.attr("si") else { continue }
                let place = Xlsx.parseRef(cell.attr("r") ?? "")
                if !f.text.isEmpty {
                    masters[id] = XlsxReader.SharedFormula(row: place.row, col: place.col, text: f.text)
                } else if let master = masters[id] {
                    f.text = XlsxReader.shiftFormula(master.text, rows: place.row - master.row, cols: place.col - master.col)
                } else {
                    continue
                }
                for name in ["t", "si", "ref"] { f.setAttr(name, nil) }
            }
        }
    }

    /// The list of formula cells in the order of their calculation. Excel makes a new one; an old one that names a
    /// cell without a formula makes Excel repair the file.
    private static func removeCalculationChain(_ package: inout OfficePackage) {
        let part = Xlsx.workbookPart(package)
        for (id, path) in package.relationships(of: part) where path.hasSuffix("calcChain.xml") {
            package.removeRelationship(id, of: part)
            package.removePart(path)
        }
    }

    // MARK: Sheets

    /// "Sheet2" when there is one sheet, or the next free number.
    static func newSheetName(_ names: [String]) -> String {
        let used: Set<String> = Set(names.map { $0.lowercased() })
        var n: Int = names.count + 1
        while used.contains("sheet\(n)") { n += 1 }
        return "Sheet\(n)"
    }

    /// Adds an empty sheet after the last one. Returns the new file and the name of the sheet.
    static func addSheet(to data: Data) throws -> (data: Data, name: String) {
        var package = try OfficePackage(data: data)
        let part = Xlsx.workbookPart(package)
        guard let workbook = package.tree(part), let list = workbook.child("sheets") else { throw XlsxError.noWorkbook }
        let old = list.all("sheet")
        let name: String = newSheetName(old.map { $0.attr("name") ?? "" })
        var number = 0
        var relKey = "r:id"
        for sheet in old {
            number = max(number, Int(sheet.attr("sheetId") ?? "") ?? 0)
            for key in sheet.qualifiedAttrs.keys where key.contains(":") && XNode.localName(key) == "id" { relKey = key }
        }
        let folder: String = (part as NSString).deletingLastPathComponent
        let base: String = folder.isEmpty ? "" : folder + "/"
        var n: Int = old.count + 1
        while package.has("\(base)worksheets/sheet\(n).xml") { n += 1 }
        let path = "\(base)worksheets/sheet\(n).xml"
        let sheet = XNode("worksheet", ["xmlns": "http://schemas.openxmlformats.org/spreadsheetml/2006/main"], [XNode("sheetData")])
        package.set(path, tree: sheet)
        package.addOverrideContentType(part: path, type: "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml")
        let relID = package.addRelationship(to: part, type: Docx.relBase + "worksheet", target: "worksheets/sheet\(n).xml")
        list.children.append(XNode(list.prefix + "sheet", ["name": name, "sheetId": String(number + 1), relKey: relID]))
        package.set(part, tree: workbook)
        return (data: package.data(), name: name)
    }

    private static func findRow(_ index: Int, in sheetData: XNode, prefix: String) -> XNode {
        var at = sheetData.children.count
        for (i, row) in sheetData.children.enumerated() where row.name == "row" {
            let r: Int = (Int(row.attr("r") ?? "") ?? 0) - 1
            if r == index { return row }
            if r > index { at = i; break }
        }
        let made = XNode(prefix + "row", ["r": String(index + 1)])
        sheetData.children.insert(made, at: at)
        return made
    }

    private static func findCell(row: Int, col: Int, in rowNode: XNode, prefix: String) -> XNode {
        var at = rowNode.children.count
        for (i, cell) in rowNode.children.enumerated() where cell.name == "c" {
            let c = Xlsx.parseRef(cell.attr("r") ?? "").col
            if c == col { return cell }
            if c > col { at = i; break }
        }
        let made = XNode(prefix + "c", ["r": Xlsx.colName(col) + String(row + 1)])
        rowNode.children.insert(made, at: at)
        return made
    }

    /// The workbook's table of texts. New texts are added to it, as Excel does.
    private struct StringTable {
        let path: String
        let root: XNode?
        var changed = false

        init(package: OfficePackage) {
            path = OfficePackage.resolve("sharedStrings.xml", from: Xlsx.workbookPart(package))
            root = package.tree(path)
        }

        /// Adds a text and returns its index, or nil when the workbook has no table.
        mutating func add(_ text: String) -> Int? {
            guard let root else { return nil }
            var index = 0
            var at = 0
            for (i, child) in root.children.enumerated() where child.name == "si" {
                index += 1
                at = i + 1
            }
            let t = XNode(root.prefix + "t", ["xml:space": "preserve"], [], text: text)
            root.children.insert(XNode(root.prefix + "si", [:], [t]), at: at)
            // The counts are optional; none is better than a wrong one.
            root.setAttr("count", nil)
            root.setAttr("uniqueCount", nil)
            changed = true
            return index
        }
    }

    private static func write(_ text: String, to cell: XNode, prefix: String, strings: inout StringTable) {
        cell.children.removeAll { $0.name == "v" || $0.name == "is" }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if text.isEmpty {
            cell.setAttr("t", nil)
            return
        }
        if let number = Double(trimmed), number.isFinite {
            cell.setAttr("t", nil)
            let shown: String = number == number.rounded() && abs(number) < 1e15 ? String(Int64(number)) : String(number)
            cell.children.append(XNode(prefix + "v", [:], [], text: shown))
        } else if let index = strings.add(text) {
            cell.setAttr("t", "s")
            cell.children.append(XNode(prefix + "v", [:], [], text: String(index)))
        } else {
            cell.setAttr("t", "inlineStr")
            let t = XNode(prefix + "t", ["xml:space": "preserve"], [], text: text)
            cell.children.append(XNode(prefix + "is", [:], [t]))
        }
    }

    /// Asks Excel to work out the formulas again when the file is opened: their saved results may be old now.
    private static func markForRecalculation(_ package: inout OfficePackage) {
        let part = Xlsx.workbookPart(package)
        guard let workbook = package.tree(part) else { return }
        if let calc = workbook.child("calcPr") {
            calc.setAttr("fullCalcOnLoad", "1")
        } else {
            var at = 0
            for (i, child) in workbook.children.enumerated()
            where ["sheets", "functionGroups", "externalReferences", "definedNames"].contains(child.name) {
                at = i + 1
            }
            if at == 0 { return }
            workbook.children.insert(XNode(workbook.prefix + "calcPr", ["fullCalcOnLoad": "1"]), at: at)
        }
        package.set(part, tree: workbook)
    }
}
