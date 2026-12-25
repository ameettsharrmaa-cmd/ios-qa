import Foundation

enum NumberFormat: String, Codable, CaseIterable, Identifiable {
    case general, number, currency, percent, date, time, dateTime
    var id: String { rawValue }

    var label: String {
        switch self {
        case .general: return "General"
        case .number: return "Number (0.00)"
        case .currency: return "Currency ($)"
        case .percent: return "Percent (%)"
        case .date: return "Date"
        case .time: return "Time"
        case .dateTime: return "Date and time"
        }
    }

    var example: String {
        switch self {
        case .general: return "1234.5"
        case .number: return "1,234.50"
        case .currency: return "$1,234.50"
        case .percent: return "12.50%"
        case .date: return "12/31/2026"
        case .time: return "14:30"
        case .dateTime: return "12/31/2026 14:30"
        }
    }
}

enum CellAlignment: String, Codable, CaseIterable, Identifiable {
    case auto, left, center, right
    var id: String { rawValue }

    var icon: String {
        switch self {
        case .auto: return "wand.and.stars"
        case .left: return "text.alignleft"
        case .center: return "text.aligncenter"
        case .right: return "text.alignright"
        }
    }

    var label: String {
        switch self {
        case .auto: return "Automatic"
        case .left: return "Left"
        case .center: return "Center"
        case .right: return "Right"
        }
    }
}

/// The parts of a number format that few cells have. Shared by reference: a big sheet has a style per cell,
/// and these three fields in every one of them cost a lot of memory.
final class FormatDetails: Codable, Hashable, Sendable {
    let currency: String?
    let id: Int?
    let code: String?

    init?(currency: String?, id: Int?, code: String?) {
        if currency == nil && id == nil && code == nil { return nil }
        self.currency = currency
        self.id = id
        self.code = code
    }

    static func == (a: FormatDetails, b: FormatDetails) -> Bool {
        a === b || (a.currency == b.currency && a.id == b.id && a.code == b.code)
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(currency)
        hasher.combine(id)
        hasher.combine(code)
    }
}

/// The order of the fields keeps this small.
struct CellStyle: Codable, Hashable {
    private var details: FormatDetails?
    /// "RRGGBB" hex, nil = default text colour.
    var textColor: String?
    /// "RRGGBB" hex, nil = no fill.
    var fillColor: String?
    var bold = false
    var format: NumberFormat = .general {
        // A newly chosen format replaces the one that came with the file.
        didSet { details = nil }
    }
    var alignment: CellAlignment = .auto

    init(bold: Bool = false, textColor: String? = nil, fillColor: String? = nil, format: NumberFormat = .general,
         alignment: CellAlignment = .auto) {
        self.textColor = textColor
        self.fillColor = fillColor
        self.bold = bold
        self.format = format
        self.alignment = alignment
    }

    /// Currency sign, nil = "$".
    var currency: String? {
        get { details?.currency }
        set { details = FormatDetails(currency: newValue, id: formatID, code: formatCode) }
    }
    /// Excel's own number format, written back when the file is exported: a built-in id or a format code.
    var formatID: Int? {
        get { details?.id }
        set { details = FormatDetails(currency: currency, id: newValue, code: formatCode) }
    }
    var formatCode: String? {
        get { details?.code }
        set { details = FormatDetails(currency: currency, id: formatID, code: newValue) }
    }

    var isPlain: Bool { self == CellStyle() }
}

struct Cell: Codable, Hashable {
    /// What the user typed: "12", "Rent", "=SUM(A1:A3)", or "'00123" to force text.
    var input: String
    var style = CellStyle()
    /// True when something changed since `cached` was calculated, so it may be out of date.
    var stale = false
    /// Value stored by another app for a formula we can't evaluate (e.g. VLOOKUP from Excel).
    var cached: String?

    init(input: String, style: CellStyle = CellStyle(), cached: String? = nil) {
        self.input = input
        self.style = style
        self.cached = cached
    }

    private enum CodingKeys: String, CodingKey { case input, style, cached, stale }

    // The default style is left out of the saved JSON: written for every cell it made a 1M-cell
    // workbook's autosave about 5x bigger and slower. Files without it still load.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        input = try c.decode(String.self, forKey: .input)
        style = try c.decodeIfPresent(CellStyle.self, forKey: .style) ?? CellStyle()
        cached = try c.decodeIfPresent(String.self, forKey: .cached)
        stale = try c.decodeIfPresent(Bool.self, forKey: .stale) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(input, forKey: .input)
        if !style.isPlain { try c.encode(style, forKey: .style) }
        try c.encodeIfPresent(cached, forKey: .cached)
        if stale { try c.encode(true, forKey: .stale) }
    }

    var isFormula: Bool { input.hasPrefix("=") && input.count > 1 }
    var isEmpty: Bool { input.isEmpty && style.isPlain }

    /// Input that keeps `text` as text even if it looks like a number, boolean or formula.
    static func textInput(_ text: String) -> String {
        if text.isEmpty { return "" }
        if text.hasPrefix("'") || text.hasPrefix("=") { return "'" + text }
        if case .text = Calculator.constant(text) { return text }
        return "'" + text
    }
}

enum StructuralEdit: Equatable {
    case insertRows(at: Int, count: Int)
    case deleteRows(at: Int, count: Int)
    case insertColumns(at: Int, count: Int)
    case deleteColumns(at: Int, count: Int)
}

struct Sheet: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var cells: [CellRef: Cell] = [:]
    /// Custom column widths in points, keyed by column index.
    var colWidths: [Int: Double] = [:]
    var rowCount = 100
    var colCount = 26

    static let defaultColWidth: Double = 92
    static let minColWidth: Double = 36
    /// Was 20,000: bigger files lost every row past it on open, and saving wrote the cut file back.
    /// The grid only draws visible rows, so 100k rows (the size LargeFileTests checks) is fine.
    static let maxRowCount = 100_000
    static let maxColCount = 300

    init(name: String) { self.name = name }

    func width(of col: Int) -> Double { colWidths[col] ?? Sheet.defaultColWidth }

    func cell(_ ref: CellRef) -> Cell? { cells[ref] }
    func input(_ ref: CellRef) -> String { cells[ref]?.input ?? "" }
    func style(_ ref: CellRef) -> CellStyle { cells[ref]?.style ?? CellStyle() }

    /// Smallest range that holds every non-empty cell.
    var usedRange: CellRange? {
        guard let first = cells.keys.first else { return nil }
        var t = first.row, b = first.row, l = first.col, r = first.col
        for k in cells.keys {
            t = min(t, k.row); b = max(b, k.row); l = min(l, k.col); r = max(r, k.col)
        }
        return CellRange(top: t, left: l, bottom: b, right: r)
    }

    mutating func setInput(_ input: String, at ref: CellRef) {
        var c = cells[ref] ?? Cell(input: "")
        c.input = input
        c.cached = nil
        c.stale = false
        store(c, at: ref)
    }

    mutating func setStyle(_ style: CellStyle, at ref: CellRef) {
        var c = cells[ref] ?? Cell(input: "")
        c.style = style
        store(c, at: ref)
    }

    mutating func store(_ cell: Cell, at ref: CellRef) {
        if cell.isEmpty { cells.removeValue(forKey: ref) } else { cells[ref] = cell }
        growToFit(ref)
    }

    mutating func growToFit(_ ref: CellRef) {
        if ref.row >= rowCount - 1 { rowCount = min(Sheet.maxRowCount, ref.row + 50) }
        if ref.col >= colCount - 1 { colCount = min(Sheet.maxColCount, ref.col + 5) }
    }

    // MARK: Rows and columns

    mutating func apply(_ edit: StructuralEdit) {
        var moved: [CellRef: Cell] = [:]
        for (ref, var cell) in cells {
            guard let newRef = Sheet.map(ref, edit) else { continue }
            if cell.isFormula { cell.input = FormulaRewriter.adjust(cell.input, for: edit, editedSheet: name, formulaSheet: name) }
            moved[newRef] = cell
        }
        cells = moved

        switch edit {
        case .insertRows(_, let n):
            rowCount = min(Sheet.maxRowCount, rowCount + n)
        case .deleteRows(_, let n):
            rowCount = max(1, rowCount - n)
        case .insertColumns(let at, let n):
            colCount = min(Sheet.maxColCount, colCount + n)
            var w: [Int: Double] = [:]
            for (c, v) in colWidths { w[c >= at ? c + n : c] = v }
            colWidths = w
        case .deleteColumns(let at, let n):
            colCount = max(1, colCount - n)
            var w: [Int: Double] = [:]
            for (c, v) in colWidths where c < at || c >= at + n { w[c >= at + n ? c - n : c] = v }
            colWidths = w
        }
    }

    /// Where a cell lands after the edit; nil when it is deleted.
    static func map(_ ref: CellRef, _ edit: StructuralEdit) -> CellRef? {
        switch edit {
        case .insertRows(let at, let n):
            return ref.row >= at ? CellRef(row: ref.row + n, col: ref.col) : ref
        case .deleteRows(let at, let n):
            if ref.row < at { return ref }
            if ref.row < at + n { return nil }
            return CellRef(row: ref.row - n, col: ref.col)
        case .insertColumns(let at, let n):
            return ref.col >= at ? CellRef(row: ref.row, col: ref.col + n) : ref
        case .deleteColumns(let at, let n):
            if ref.col < at { return ref }
            if ref.col < at + n { return nil }
            return CellRef(row: ref.row, col: ref.col - n)
        }
    }

    // MARK: Sorting

    /// Sorts the rows of `range` by the values in `column`. Formulas keep pointing at their own row.
    mutating func sort(_ range: CellRange, by column: Int, ascending: Bool, hasHeader: Bool,
                       value: (CellRef) -> FormulaValue) {
        let firstRow = range.top + (hasHeader ? 1 : 0)
        guard firstRow < range.bottom, column >= range.left, column <= range.right else { return }
        let rows = Array(firstRow...range.bottom)
        let keyed: [(index: Int, row: Int, key: FormulaValue)] = rows.enumerated().map { pair in
            (index: pair.offset, row: pair.element, key: value(CellRef(row: pair.element, col: column)))
        }
        let sorted = keyed.sorted { a, b in
            let c = Sheet.sortCompare(a.key, b.key)
            if c == 0 { return a.index < b.index }
            // Empty cells always go last, whichever the direction.
            if case .empty = a.key { return false }
            if case .empty = b.key { return true }
            return ascending ? c < 0 : c > 0
        }
        var snapshot: [CellRef: Cell] = [:]
        for r in rows {
            for c in range.left...range.right {
                let ref = CellRef(row: r, col: c)
                if let cell = cells[ref] { snapshot[ref] = cell }
                cells.removeValue(forKey: ref)
            }
        }
        for (newIndex, entry) in sorted.enumerated() {
            let newRow = rows[newIndex]
            let dRow = newRow - entry.row
            for c in range.left...range.right {
                guard var cell = snapshot[CellRef(row: entry.row, col: c)] else { continue }
                if cell.isFormula, dRow != 0 {
                    cell.input = "=" + FormulaRewriter.translate(String(cell.input.dropFirst()), dRow: dRow, dCol: 0)
                }
                cells[CellRef(row: newRow, col: c)] = cell
            }
        }
    }

    /// Numbers < text < booleans; empty last. Text compares case-insensitively.
    static func sortCompare(_ a: FormulaValue, _ b: FormulaValue) -> Int {
        func rank(_ v: FormulaValue) -> Int {
            switch v {
            case .number: return 0
            case .text: return 1
            case .bool: return 2
            case .error: return 3
            case .empty: return 4
            }
        }
        let ra = rank(a), rb = rank(b)
        if ra != rb { return ra < rb ? -1 : 1 }
        switch (a, b) {
        case (.number(let x), .number(let y)): return x == y ? 0 : (x < y ? -1 : 1)
        case (.text(let x), .text(let y)):
            let r = x.localizedCaseInsensitiveCompare(y)
            return r == .orderedSame ? 0 : (r == .orderedAscending ? -1 : 1)
        case (.bool(let x), .bool(let y)): return x == y ? 0 : (!x ? -1 : 1)
        default: return 0
        }
    }
}

/// One name from Excel's Name Manager, as it stands in the file.
struct DefinedName: Codable, Hashable {
    var attributes: [String: String]
    /// "Sheet1!$A$1:$B$5"
    var text: String
    /// The sheet it is limited to, nil = the whole workbook.
    var sheet: UUID?
}

struct Workbook: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var sheets: [Sheet]
    var modified = Date()
    /// Names for ranges in an opened Excel file. Not shown; kept so that formulas using them still work in Excel.
    var definedNames: [DefinedName]?

    init(id: UUID = UUID(), name: String, sheets: [Sheet]) {
        self.id = id
        self.name = name
        self.sheets = sheets.isEmpty ? [Sheet(name: "Sheet1")] : sheets
    }

    static func blank(name: String) -> Workbook {
        Workbook(name: name, sheets: [Sheet(name: "Sheet1")])
    }

    /// Inserts or deletes rows or columns of one sheet and moves the references to it everywhere.
    /// Returns true when formulas on other sheets changed too.
    @discardableResult
    mutating func apply(_ edit: StructuralEdit, sheet index: Int) -> Bool {
        let name = sheets[index].name
        sheets[index].apply(edit)
        return rewriteOutsideFormulas(except: index) { input, formulaSheet in
            FormulaRewriter.adjust(input, for: edit, editedSheet: name, formulaSheet: formulaSheet)
        }
    }

    /// Renames a sheet, also in the formulas that read it.
    mutating func renameSheet(_ index: Int, to newName: String) {
        let old = sheets[index].name
        sheets[index].name = newName
        // With two sheets of the same name it isn't clear which one a formula means.
        guard !sheets.contains(where: { $0.name.caseInsensitiveCompare(old) == .orderedSame }) || old.caseInsensitiveCompare(newName) == .orderedSame else { return }
        rewriteOutsideFormulas(except: nil) { input, _ in FormulaRewriter.renameSheet(input, from: old, to: newName) }
    }

    /// Changes formulas and names that mention a sheet ("Sheet2!A1").
    @discardableResult
    private mutating func rewriteOutsideFormulas(except skipped: Int?, _ change: (String, String?) -> String) -> Bool {
        var changed = false
        for i in sheets.indices where i != skipped {
            let sheetName = sheets[i].name
            var edits: [CellRef: String] = [:]
            for (ref, cell) in sheets[i].cells where cell.isFormula && cell.input.contains("!") {
                let input = change(cell.input, sheetName)
                if input != cell.input { edits[ref] = input }
            }
            for (ref, input) in edits { sheets[i].cells[ref]?.input = input }
            if !edits.isEmpty { changed = true }
        }
        definedNames = definedNames?.map { name -> DefinedName in
            var out = name
            out.text = String(change("=" + name.text, nil).dropFirst())
            return out
        }
        return changed
    }

    /// "Sheet2", "Sheet3"... avoiding names already used.
    func nextSheetName(base: String = "Sheet") -> String {
        var n = sheets.count + 1
        while sheets.contains(where: { $0.name.caseInsensitiveCompare("\(base)\(n)") == .orderedSame }) { n += 1 }
        return "\(base)\(n)"
    }
}
