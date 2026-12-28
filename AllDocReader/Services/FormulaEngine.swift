import Foundation

/// The error values a cell can show.
enum FormulaError: String, Error, Equatable {
    case divisionByZero = "#DIV/0!"
    case reference = "#REF!"
    case name = "#NAME?"
    case cycle = "#CYCLE!"
    case value = "#VALUE!"
    case number = "#NUM!"
    case notAvailable = "#N/A"
    case null = "#NULL!"
}

/// What a cell holds: the value itself, not the text shown for it.
enum FormulaValue: Equatable {
    case blank
    case number(Double)
    case text(String)
    case bool(Bool)
    case error(FormulaError)

    /// The value without a number format.
    var plainText: String {
        switch self {
        case .blank: return ""
        case .number(let number): return CellNumberFormat.general(number)
        case .text(let text): return text
        case .bool(let on): return on ? "TRUE" : "FALSE"
        case .error(let error): return error.rawValue
        }
    }

    /// A number with all its digits, as it is written into a file and shown for editing.
    static func fullText(_ number: Double) -> String {
        if number == number.rounded() && abs(number) < 1e15 { return String(Int64(number)) }
        return String(number)
    }
}

/// One cell or a block of cells named in a formula. Rows and columns count from 0.
struct CellArea: Equatable {
    /// The sheet's name, or nil for the sheet of the formula.
    let sheet: String?
    let top: Int
    let left: Int
    let bottom: Int
    let right: Int
    /// The reference lies outside the largest sheet Excel has (row 1048576, column XFD).
    let outside: Bool

    var isSingle: Bool { top == bottom && left == right }
}

indirect enum FormulaNode {
    case number(Double)
    case error(FormulaError)
    case area(CellArea)
    case negate(FormulaNode)
    case percent(FormulaNode)
    /// "+", "-", "*", "/" or "^".
    case binary(Character, FormulaNode, FormulaNode)
    case call(String, [FormulaNode])
    /// A name or function this app does not know.
    case unknown
}

struct ParsedFormula {
    let root: FormulaNode
    /// The formula as it is written into a file: without "=", in capitals.
    let text: String
    let areas: [CellArea]
    /// False when the formula has a name or function this app does not know.
    let isKnown: Bool
}

/// Reads formulas with numbers, cells (A1), blocks (A1:B3), + - * / ^, %, parentheses and the functions below.
/// Everything else (texts, comparisons, "&", lists) throws.
struct FormulaParser {
    struct SyntaxError: Error {}

    static let functions: Set<String> = ["SUM", "AVERAGE", "MIN", "MAX", "COUNT", "ROUND", "ABS"]
    private static let maxLength = 2000
    private static let maxDepth = 40
    /// The tree of a long sum is as deep as the sum has signs; it is walked with calls inside calls.
    private static let maxSigns = 150
    private static let errors: [FormulaError] = [.divisionByZero, .reference, .name, .value, .number, .notAvailable, .null]

    private let chars: [Character]
    private var pos = 0
    private var depth = 0
    private var signs = 0
    private var out = ""
    private var areas: [CellArea] = []
    private var isKnown = true

    private init(_ text: String) {
        chars = Array(text)
    }

    /// `text` is the formula with or without its "=".
    static func parse(_ text: String) throws -> ParsedFormula {
        var body: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("=") { body.removeFirst() }
        if body.isEmpty || body.count > maxLength { throw SyntaxError() }
        var parser = FormulaParser(body)
        let root: FormulaNode = try parser.sum()
        parser.skipSpaces()
        if parser.pos != parser.chars.count { throw SyntaxError() }
        return ParsedFormula(root: root, text: parser.out, areas: parser.areas, isKnown: parser.isKnown)
    }

    // MARK: Characters

    private var peek: Character? { pos < chars.count ? chars[pos] : nil }

    private mutating func skipSpaces() {
        while let ch = peek, ch == " " || ch == "\n" || ch == "\t" { pos += 1 }
    }

    /// Takes the next character when it is this one.
    private mutating func take(_ wanted: Character) -> Bool {
        skipSpaces()
        if peek == wanted {
            pos += 1
            out.append(wanted)
            return true
        }
        return false
    }

    private static func isDigit(_ ch: Character) -> Bool { ch >= "0" && ch <= "9" }

    private static func isWord(_ ch: Character) -> Bool {
        ch.isLetter || isDigit(ch) || ch == "_" || ch == "." || ch == "$"
    }

    /// Counts one more sign between two values.
    private mutating func countSign() throws {
        signs += 1
        if signs > FormulaParser.maxSigns { throw SyntaxError() }
    }

    private mutating func word() -> String {
        var text = ""
        while let ch = peek, FormulaParser.isWord(ch) {
            text.append(ch)
            pos += 1
        }
        return text
    }

    // MARK: Grammar, from the weakest to the strongest

    private mutating func sum() throws -> FormulaNode {
        var left: FormulaNode = try product()
        while true {
            if take("+") {
                try countSign()
                left = .binary("+", left, try product())
            } else if take("-") {
                try countSign()
                left = .binary("-", left, try product())
            } else {
                return left
            }
        }
    }

    private mutating func product() throws -> FormulaNode {
        var left: FormulaNode = try power()
        while true {
            if take("*") {
                try countSign()
                left = .binary("*", left, try power())
            } else if take("/") {
                try countSign()
                left = .binary("/", left, try power())
            } else {
                return left
            }
        }
    }

    private mutating func power() throws -> FormulaNode {
        var left: FormulaNode = try signed()
        while take("^") {
            try countSign()
            left = .binary("^", left, try signed())
        }
        return left
    }

    /// As in Excel a sign binds stronger than "^": =-2^2 is 4.
    private mutating func signed() throws -> FormulaNode {
        depth += 1
        defer { depth -= 1 }
        if depth > FormulaParser.maxDepth { throw SyntaxError() }
        if take("-") { return .negate(try signed()) }
        if take("+") { return try signed() }
        var node: FormulaNode = try primary()
        while take("%") {
            try countSign()
            node = .percent(node)
        }
        return node
    }

    private mutating func primary() throws -> FormulaNode {
        if take("(") {
            let inside: FormulaNode = try sum()
            if !take(")") { throw SyntaxError() }
            return inside
        }
        skipSpaces()
        guard let ch = peek else { throw SyntaxError() }
        if FormulaParser.isDigit(ch) || ch == "." { return .number(try number()) }
        if ch == "#" { return .error(try errorValue()) }
        if ch == "'" { return try sheetArea(try quotedSheet()) }
        if ch.isLetter || ch == "_" || ch == "$" { return try named() }
        throw SyntaxError()
    }

    private mutating func number() throws -> Double {
        var text = ""
        while let ch = peek, FormulaParser.isDigit(ch) || ch == "." {
            text.append(ch)
            pos += 1
        }
        if let ch = peek, ch == "E" || ch == "e" {
            var exponent = "E"
            pos += 1
            if let sign = peek, sign == "+" || sign == "-" {
                exponent.append(sign)
                pos += 1
            }
            while let digit = peek, FormulaParser.isDigit(digit) {
                exponent.append(digit)
                pos += 1
            }
            text += exponent
        }
        guard let value = Double(text), value.isFinite else { throw SyntaxError() }
        // "2A" is not a number followed by a name.
        if let next = peek, FormulaParser.isWord(next) { throw SyntaxError() }
        out += FormulaValue.fullText(value).uppercased()
        return value
    }

    private mutating func errorValue() throws -> FormulaError {
        let rest: String = String(chars[pos...].prefix(8)).uppercased()
        for error in FormulaParser.errors where rest.hasPrefix(error.rawValue) {
            pos += error.rawValue.count
            out += error.rawValue
            return error
        }
        throw SyntaxError()
    }

    /// 'My sheet' with '' for a quote inside; the "!" is left.
    private mutating func quotedSheet() throws -> String {
        var name = ""
        pos += 1
        while let ch = peek {
            pos += 1
            if ch != "'" {
                name.append(ch)
            } else if peek == "'" {
                name.append(ch)
                pos += 1
            } else {
                return name
            }
        }
        throw SyntaxError()
    }

    /// "!A1" or "!A1:B2" after a sheet's name.
    private mutating func sheetArea(_ sheet: String) throws -> FormulaNode {
        guard peek == "!" else { throw SyntaxError() }
        pos += 1
        guard let first = FormulaParser.reference(word()) else { throw SyntaxError() }
        return try area(first, sheet: sheet)
    }

    private mutating func named() throws -> FormulaNode {
        let text: String = word()
        if peek == "!" { return try sheetArea(text) }
        if peek == "(" { return try call(text.uppercased()) }
        if let first = FormulaParser.reference(text) { return try area(first, sheet: nil) }
        if text.contains("$") { throw SyntaxError() }
        out += text
        isKnown = false
        return .unknown
    }

    private mutating func call(_ name: String) throws -> FormulaNode {
        out += name
        guard take("(") else { throw SyntaxError() }
        var arguments: [FormulaNode] = []
        if !take(")") {
            while true {
                arguments.append(try sum())
                if take(",") { continue }
                if take(")") { break }
                throw SyntaxError()
            }
        }
        if !FormulaParser.functions.contains(name) {
            isKnown = false
            return .unknown
        }
        let count: Int = arguments.count
        let fits: Bool
        switch name {
        case "ROUND": fits = count == 2
        case "ABS": fits = count == 1
        default: fits = count >= 1 && count <= 255
        }
        if !fits { throw SyntaxError() }
        return .call(name, arguments)
    }

    // MARK: References

    private struct Reference {
        let row: Int
        let col: Int
        let outside: Bool
        let text: String
    }

    /// "B3", "$B$3"; nil when the word is not a cell.
    private static func reference(_ word: String) -> Reference? {
        let list: [Character] = Array(word.uppercased())
        var i = 0
        var col = 0
        var letters = 0
        if i < list.count && list[i] == "$" { i += 1 }
        while i < list.count, let scalar = list[i].unicodeScalars.first, scalar.value >= 65, scalar.value <= 90 {
            col = col * 26 + Int(scalar.value) - 64
            letters += 1
            if letters > 3 { return nil }
            i += 1
        }
        if letters == 0 { return nil }
        if i < list.count && list[i] == "$" { i += 1 }
        let digits = String(list[i...])
        guard !digits.isEmpty, digits.count <= 9, digits.allSatisfy({ isDigit($0) }), let row = Int(digits), row > 0 else { return nil }
        return Reference(row: row - 1, col: col - 1, outside: row > 1048576 || col > 16384, text: String(list))
    }

    private mutating func area(_ first: Reference, sheet: String?) throws -> FormulaNode {
        var last: Reference = first
        var text: String = first.text
        if peek == ":" {
            pos += 1
            guard let second = FormulaParser.reference(word()) else { throw SyntaxError() }
            last = second
            text += ":" + second.text
        }
        let made = CellArea(sheet: sheet, top: min(first.row, last.row), left: min(first.col, last.col),
                            bottom: max(first.row, last.row), right: max(first.col, last.col), outside: first.outside || last.outside)
        if made.outside {
            // Excel writes a lost reference in this way.
            out += FormulaError.reference.rawValue
        } else {
            if let sheet { out += "'" + sheet.replacingOccurrences(of: "'", with: "''") + "'!" }
            out += text
        }
        areas.append(made)
        return .area(made)
    }
}

/// What a typed text means.
enum CellEntry {
    case blank
    case number(Double)
    case text(String)
    case formula(ParsedFormula)

    /// A text that starts with "=" but cannot be read as a formula (also while it is still being typed) is a text.
    /// So is one that names a sheet the workbook does not have.
    static func read(_ text: String, sheets: [String]) -> CellEntry {
        if text.isEmpty { return .blank }
        let trimmed: String = text.trimmingCharacters(in: .whitespaces)
        if let number = Double(trimmed), number.isFinite { return .number(number) }
        if trimmed.hasPrefix("="), let parsed = try? FormulaParser.parse(trimmed), knowsSheets(parsed, sheets) { return .formula(parsed) }
        return .text(text)
    }

    static func knowsSheets(_ parsed: ParsedFormula, _ sheets: [String]) -> Bool {
        let names: [String] = sheets.map { $0.lowercased() }
        return parsed.areas.allSatisfy { area in
            guard let sheet = area.sheet else { return true }
            return names.contains(sheet.lowercased())
        }
    }
}

/// Works out the formulas of a workbook again after cells were changed.
///
/// A formula of the file keeps the result saved in the file until a cell it depends on changes. Formulas this app
/// cannot read always keep it: Excel works them out when it opens the file.
final class FormulaEngine {
    typealias Key = XlsxEditor.CellKey

    private struct Cell {
        var value: FormulaValue
        var formula: ParsedFormula?
        var isEdited = false
        /// The file has a formula here but no result for it.
        var needsResult = false
    }

    private struct Size {
        var rows = 0
        var cols = 0
    }

    private struct Result {
        let value: FormulaValue
        let changed: Bool
    }

    private struct Frame {
        let key: Key
        let formula: ParsedFormula
        /// The cells with formulas this one needs.
        let needs: [Key]
        var next = 0
        var changed: Bool
        var inCycle = false
    }

    private(set) var sheets: [String]
    private var sizes: [Int: Size] = [:]
    private var cells: [Key: Cell] = [:]
    /// The cells of the file under the edited ones.
    private var original: [Key: Cell] = [:]
    private var formulaKeys: Set<Key> = []
    private var done: [Key: Result] = [:]

    init(sheets: [String]) {
        self.sheets = sheets
    }

    func addSheet(_ name: String) {
        sheets.append(name)
    }

    /// A cell of the file. `formula` is nil for a plain value; `saved` is false when a formula has no saved result.
    /// Returns false when the formula is one this app cannot work out.
    @discardableResult
    func setCell(_ key: Key, _ value: FormulaValue, formula: String? = nil, saved: Bool = true) -> Bool {
        var cell = Cell(value: value)
        if let formula, let parsed = try? FormulaParser.parse(formula), parsed.isKnown, CellEntry.knowsSheets(parsed, sheets) {
            cell.formula = parsed
            cell.needsResult = !saved
        }
        put(cell, at: key)
        return formula == nil || cell.formula != nil
    }

    /// A typed text.
    func edit(_ key: Key, _ text: String) {
        if original[key] == nil { original[key] = cells[key] ?? Cell(value: .blank) }
        var cell = Cell(value: .blank)
        cell.isEdited = true
        switch CellEntry.read(text, sheets: sheets) {
        case .blank: cell.value = .blank
        case .number(let number): cell.value = .number(number)
        case .text(let shown): cell.value = .text(shown)
        case .formula(let parsed): cell.formula = parsed
        }
        put(cell, at: key)
    }

    /// The cell is again as it is in the file.
    func clearEdit(_ key: Key) {
        guard let before = original.removeValue(forKey: key) else { return }
        put(before, at: key)
    }

    private func put(_ cell: Cell, at key: Key) {
        cells[key] = cell
        if cell.formula != nil { formulaKeys.insert(key) } else { formulaKeys.remove(key) }
        var size: Size = sizes[key.sheet] ?? Size()
        size.rows = max(size.rows, key.row + 1)
        size.cols = max(size.cols, key.col + 1)
        sizes[key.sheet] = size
    }

    /// The results of the typed formulas and of every formula whose result may be another one now.
    func results() -> [Key: FormulaValue] {
        done = [:]
        for key in formulaKeys { workOut(key) }
        var out: [Key: FormulaValue] = [:]
        for (key, result) in done where result.changed { out[key] = result.value }
        return out
    }

    // MARK: Order of work

    /// Works out a formula after the formulas it needs. A list of open formulas is used in place of calls inside
    /// calls: a column of running totals can be thousands of formulas deep.
    private func workOut(_ start: Key) {
        if done[start] != nil { return }
        var open: [Frame] = []
        var place: [Key: Int] = [:]
        func begin(_ key: Key) {
            guard let cell = cells[key], let formula = cell.formula else { return }
            place[key] = open.count
            open.append(frame(key, cell, formula))
        }
        begin(start)
        while let top = open.last {
            let at: Int = open.count - 1
            if top.next < top.needs.count {
                let need: Key = top.needs[top.next]
                open[at].next += 1
                if let result = done[need] {
                    if result.changed { open[at].changed = true }
                } else if let first = place[need] {
                    // A circle. One that is in the file as it was keeps its saved results.
                    let isNew: Bool = open[first...].contains { (step: Frame) -> Bool in
                        let cell = cells[step.key]
                        return cell?.isEdited == true || cell?.needsResult == true
                    }
                    if isNew { open[at].inCycle = true }
                } else {
                    open[at].next -= 1
                    begin(need)
                }
                continue
            }
            open.removeLast()
            place[top.key] = nil
            if top.inCycle {
                done[top.key] = Result(value: .error(.cycle), changed: true)
            } else if top.changed {
                done[top.key] = Result(value: evaluate(top.formula, sheet: top.key.sheet), changed: true)
            } else {
                done[top.key] = Result(value: cells[top.key]?.value ?? .blank, changed: false)
            }
        }
    }

    private func frame(_ key: Key, _ cell: Cell, _ formula: ParsedFormula) -> Frame {
        var needs: [Key] = []
        var changed: Bool = cell.isEdited || cell.needsResult
        for area in formula.areas {
            visit(area, sheet: key.sheet) { used, found in
                if found.formula != nil { needs.append(used) }
                if found.isEdited { changed = true }
            }
        }
        return Frame(key: key, formula: formula, needs: needs, changed: changed)
    }

    /// Every cell of an area that holds something.
    private func visit(_ area: CellArea, sheet: Int, _ body: (Key, Cell) throws -> Void) rethrows {
        if area.outside { return }
        guard let index = sheetIndex(area.sheet, from: sheet), let size = sizes[index] else { return }
        let bottom: Int = min(area.bottom, size.rows - 1)
        let right: Int = min(area.right, size.cols - 1)
        if area.top > bottom || area.left > right { return }
        for row in area.top...bottom {
            for col in area.left...right {
                let key = Key(sheet: index, row: row, col: col)
                if let cell = cells[key] { try body(key, cell) }
            }
        }
    }

    private func sheetIndex(_ name: String?, from sheet: Int) -> Int? {
        guard let name else { return sheet }
        return sheets.firstIndex { $0.lowercased() == name.lowercased() }
    }

    // MARK: Values

    private func evaluate(_ formula: ParsedFormula, sheet: Int) -> FormulaValue {
        do {
            let value: FormulaValue = try scalar(formula.root, sheet: sheet)
            // A formula that only names an empty cell shows 0.
            return value == .blank ? .number(0) : value
        } catch let error as FormulaError {
            return .error(error)
        } catch {
            return .error(.value)
        }
    }

    private func current(_ key: Key) -> FormulaValue {
        done[key]?.value ?? cells[key]?.value ?? .blank
    }

    /// One value. An error in a cell is thrown, so that it runs through the whole formula.
    private func scalar(_ node: FormulaNode, sheet: Int) throws -> FormulaValue {
        switch node {
        case .area(let area):
            if area.outside { throw FormulaError.reference }
            if !area.isSingle { throw FormulaError.value }
            guard let index = sheetIndex(area.sheet, from: sheet) else { throw FormulaError.reference }
            let value: FormulaValue = current(Key(sheet: index, row: area.top, col: area.left))
            if case .error(let error) = value { throw error }
            return value
        case .unknown:
            throw FormulaError.name
        case .error(let error):
            throw error
        case .number(let number):
            return .number(number)
        case .negate(let inside):
            return .number(-(try number(inside, sheet: sheet)))
        case .percent(let inside):
            return .number(try number(inside, sheet: sheet) / 100)
        case .binary(let sign, let left, let right):
            return .number(try calculate(sign, try number(left, sheet: sheet), try number(right, sheet: sheet)))
        case .call(let name, let arguments):
            return .number(try call(name, arguments, sheet: sheet))
        }
    }

    private func number(_ node: FormulaNode, sheet: Int) throws -> Double {
        switch try scalar(node, sheet: sheet) {
        case .blank: return 0
        case .number(let number): return number
        case .bool(let on): return on ? 1 : 0
        case .text(let text):
            guard let number = Double(text.trimmingCharacters(in: .whitespaces)), number.isFinite else { throw FormulaError.value }
            return number
        case .error(let error): throw error
        }
    }

    private func calculate(_ sign: Character, _ a: Double, _ b: Double) throws -> Double {
        let result: Double
        switch sign {
        case "+": result = a + b
        case "-": result = a - b
        case "*": result = a * b
        case "/":
            if b == 0 { throw FormulaError.divisionByZero }
            result = a / b
        default:
            if a == 0 && b < 0 { throw FormulaError.divisionByZero }
            result = pow(a, b)
        }
        if !result.isFinite { throw FormulaError.number }
        return result
    }

    private func call(_ name: String, _ arguments: [FormulaNode], sheet: Int) throws -> Double {
        switch name {
        case "ABS":
            return abs(try number(arguments[0], sheet: sheet))
        case "ROUND":
            return FormulaEngine.round(try number(arguments[0], sheet: sheet), digits: try number(arguments[1], sheet: sheet))
        case "COUNT":
            return Double(try numbers(arguments, sheet: sheet, skipErrors: true).count)
        default:
            break
        }
        let list: [Double] = try numbers(arguments, sheet: sheet, skipErrors: false)
        let result: Double
        switch name {
        case "SUM": result = list.reduce(0, +)
        case "AVERAGE":
            if list.isEmpty { throw FormulaError.divisionByZero }
            result = list.reduce(0, +) / Double(list.count)
        case "MIN": result = list.min() ?? 0
        case "MAX": result = list.max() ?? 0
        default: throw FormulaError.name
        }
        if !result.isFinite { throw FormulaError.number }
        return result
    }

    /// The numbers of the arguments. As in Excel, texts and empty cells of a block are passed over.
    private func numbers(_ arguments: [FormulaNode], sheet: Int, skipErrors: Bool) throws -> [Double] {
        var out: [Double] = []
        for argument in arguments {
            if case .area(let area) = argument {
                if area.outside {
                    if skipErrors { continue }
                    throw FormulaError.reference
                }
                try visit(area, sheet: sheet) { key, _ in
                    switch current(key) {
                    case .number(let number): out.append(number)
                    case .error(let error): if !skipErrors { throw error }
                    case .blank, .text, .bool: break
                    }
                }
            } else if skipErrors {
                if let single = try? number(argument, sheet: sheet) { out.append(single) }
            } else {
                out.append(try number(argument, sheet: sheet))
            }
        }
        return out
    }

    /// Half away from zero, as Excel does. A last digit lost in binary (1.005) does not turn the result.
    static func round(_ value: Double, digits: Double) -> Double {
        let places: Double = min(max(digits.rounded(.towardZero), -300), 300)
        if places > 15 { return value }
        let factor: Double = pow(10, abs(places))
        let scaled: Double = places >= 0 ? value * factor : value / factor
        if !scaled.isFinite || abs(scaled) >= 1e15 { return value }
        let nudged: Double = scaled * (1 + 1e-15)
        let whole: Double = nudged.rounded(.toNearestOrAwayFromZero)
        return places >= 0 ? whole / factor : whole * factor
    }
}
