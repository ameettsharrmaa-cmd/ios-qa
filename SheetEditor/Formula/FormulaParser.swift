import Foundation

// MARK: - Values and errors

enum FormulaError: String, Error, Equatable, CaseIterable {
    case div0 = "#DIV/0!"
    case ref = "#REF!"
    case name = "#NAME?"
    case value = "#VALUE!"
    case num = "#NUM!"
    case na = "#N/A"
    case cycle = "#CYCLE!"
    case syntax = "#ERROR!"
}

enum FormulaValue: Equatable {
    case empty
    case number(Double)
    case text(String)
    case bool(Bool)
    case error(FormulaError)

    var number: Double? {
        if case .number(let n) = self { return n }
        return nil
    }
}

// MARK: - Lexer

enum TokenKind: Equatable {
    case number(Double)
    case string(String)
    case ident
    case op
    case lparen
    case rparen
    case comma
    case colon
    case error(FormulaError)
    /// Sheet name in front of a reference, without its quotes: Sheet2! or 'My Sheet'!
    case sheet(String)
    /// Excel syntax this app keeps but can't calculate: {1,2}, Table1[Total], @, #
    case other
    case space
}

/// One token plus the exact text it came from, so formulas can be rewritten losslessly.
struct LexToken: Equatable {
    let kind: TokenKind
    let text: String
}

struct FormulaSyntaxError: Error, Equatable {
    let message: String
}

enum FormulaLexer {
    static func tokenize(_ source: String) throws -> [LexToken] {
        let chars = Array(source)
        var tokens: [LexToken] = []
        var i = 0

        func isDigit(_ c: Character) -> Bool { c.asciiValue.map { $0 >= 48 && $0 <= 57 } ?? false }
        func isIdentStart(_ c: Character) -> Bool {
            guard let a = c.asciiValue else { return c.isLetter }
            return (a >= 65 && a <= 90) || (a >= 97 && a <= 122) || c == "_" || c == "$"
        }
        func isIdentBody(_ c: Character) -> Bool { isIdentStart(c) || isDigit(c) || c == "." }
        /// The name starting at "from" when it is followed by "!", as in Sheet2!A1.
        func sheetName(from: Int) -> String? {
            var j = from
            while j < chars.count, isIdentBody(chars[j]) { j += 1 }
            return j > from && j < chars.count && chars[j] == "!" ? String(chars[from..<j]) : nil
        }

        while i < chars.count {
            let c = chars[i]
            if c == " " || c == "\t" || c == "\n" || c == "\r" {
                var s = ""
                while i < chars.count, chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r" {
                    s.append(chars[i]); i += 1
                }
                tokens.append(LexToken(kind: .space, text: s))
            } else if isDigit(c) || (c == "." && i + 1 < chars.count && isDigit(chars[i + 1])) {
                var s = ""
                while i < chars.count, isDigit(chars[i]) { s.append(chars[i]); i += 1 }
                if i < chars.count, chars[i] == "." {
                    s.append("."); i += 1
                    while i < chars.count, isDigit(chars[i]) { s.append(chars[i]); i += 1 }
                }
                if i < chars.count, chars[i] == "e" || chars[i] == "E" {
                    var j = i + 1
                    if j < chars.count, chars[j] == "+" || chars[j] == "-" { j += 1 }
                    if j < chars.count, isDigit(chars[j]) {
                        while i < j { s.append(chars[i]); i += 1 }
                        while i < chars.count, isDigit(chars[i]) { s.append(chars[i]); i += 1 }
                    }
                }
                guard let n = Double(s) else { throw FormulaSyntaxError(message: "Bad number \(s)") }
                tokens.append(LexToken(kind: .number(n), text: s))
            } else if c == "\"" {
                var value = ""
                var raw = "\""
                i += 1
                var closed = false
                while i < chars.count {
                    if chars[i] == "\"" {
                        if i + 1 < chars.count, chars[i + 1] == "\"" {
                            value.append("\""); raw += "\"\""; i += 2
                        } else {
                            raw += "\""; i += 1; closed = true; break
                        }
                    } else {
                        value.append(chars[i]); raw.append(chars[i]); i += 1
                    }
                }
                guard closed else { throw FormulaSyntaxError(message: "Missing closing quote") }
                tokens.append(LexToken(kind: .string(value), text: raw))
            } else if isIdentStart(c) {
                var s = ""
                while i < chars.count, isIdentBody(chars[i]) { s.append(chars[i]); i += 1 }
                var afterSheet = false
                if case .sheet? = tokens.last?.kind { afterSheet = true }
                if i < chars.count, chars[i] == "!" {
                    tokens.append(LexToken(kind: .sheet(s), text: s + "!")); i += 1
                } else if !afterSheet, i < chars.count, chars[i] == ":", let last = sheetName(from: i + 1) {
                    // Jan:Dec!A1 reads the same cell of several sheets.
                    s += ":" + last
                    tokens.append(LexToken(kind: .sheet(s), text: s + "!")); i += last.count + 2
                } else {
                    tokens.append(LexToken(kind: .ident, text: s))
                }
            } else if c == "'" {
                var name = ""
                var raw = "'"
                i += 1
                while i < chars.count {
                    if chars[i] == "'" {
                        guard i + 1 < chars.count, chars[i + 1] == "'" else { break }
                        name.append("'"); raw += "''"; i += 2
                    } else {
                        name.append(chars[i]); raw.append(chars[i]); i += 1
                    }
                }
                guard i + 1 < chars.count, chars[i + 1] == "!" else { throw FormulaSyntaxError(message: "Bad sheet name") }
                tokens.append(LexToken(kind: .sheet(name), text: raw + "'!")); i += 2
            } else if c == "{" {
                let start = i
                var inText = false
                while i < chars.count, inText || chars[i] != "}" {
                    if chars[i] == "\"" { inText.toggle() }
                    i += 1
                }
                guard i < chars.count else { throw FormulaSyntaxError(message: "Missing }") }
                i += 1
                tokens.append(LexToken(kind: .other, text: String(chars[start..<i])))
            } else if c == "[" {
                let start = i
                var depth = 0
                while i < chars.count {
                    // An apostrophe escapes the next character inside table references.
                    if chars[i] == "'" { i += 2; continue }
                    if chars[i] == "[" { depth += 1 }
                    if chars[i] == "]" { depth -= 1 }
                    i += 1
                    if depth == 0 { break }
                }
                guard depth == 0, i <= chars.count else { throw FormulaSyntaxError(message: "Missing ]") }
                let text = String(chars[start..<i])
                if let name = sheetName(from: i) {
                    // [1]Sheet1!A1 reads another file.
                    tokens.append(LexToken(kind: .sheet(text + name), text: text + name + "!"))
                    i += name.count + 1
                } else {
                    tokens.append(LexToken(kind: .other, text: text))
                }
            } else if c == "@" || c == "!" {
                tokens.append(LexToken(kind: .other, text: String(c))); i += 1
            } else if c == "#" {
                let rest = String(chars[i...].prefix(10)).uppercased()
                if let err = FormulaError.allCases.first(where: { rest.hasPrefix($0.rawValue) }) {
                    tokens.append(LexToken(kind: .error(err), text: err.rawValue))
                    i += err.rawValue.count
                } else {
                    // A1# is the whole result of a formula that fills several cells.
                    tokens.append(LexToken(kind: .other, text: "#")); i += 1
                }
            } else if c == "(" {
                tokens.append(LexToken(kind: .lparen, text: "(")); i += 1
            } else if c == ")" {
                tokens.append(LexToken(kind: .rparen, text: ")")); i += 1
            } else if c == "," || c == ";" {
                tokens.append(LexToken(kind: .comma, text: String(c))); i += 1
            } else if c == ":" {
                tokens.append(LexToken(kind: .colon, text: ":")); i += 1
            } else if c == "<" || c == ">" {
                if i + 1 < chars.count, chars[i + 1] == "=" || (c == "<" && chars[i + 1] == ">") {
                    tokens.append(LexToken(kind: .op, text: String(c) + String(chars[i + 1]))); i += 2
                } else {
                    tokens.append(LexToken(kind: .op, text: String(c))); i += 1
                }
            } else if "+-*/^&=%".contains(c) {
                tokens.append(LexToken(kind: .op, text: String(c))); i += 1
            } else {
                throw FormulaSyntaxError(message: "Unexpected character \(c)")
            }
        }
        return tokens
    }
}

// MARK: - AST and parser

indirect enum Expr: Equatable {
    case number(Double)
    case text(String)
    case bool(Bool)
    case error(FormulaError)
    case ref(CellRef)
    case range(CellRange)
    /// "-", "+" (prefix) or "%" (postfix).
    case unary(String, Expr)
    case binary(String, Expr, Expr)
    case call(String, [Expr])
}

/// Recursive-descent parser with Excel precedence, lowest first:
/// comparison (= <> < <= > >=), & (concat), + -, * /, ^, unary - +, postfix %.
/// Like Excel, unary minus binds tighter than ^ (so -2^2 = 4) and ^ is left-associative.
struct FormulaParser {
    private let tokens: [LexToken]
    private var pos = 0

    /// Parses a formula body (without the leading "=").
    static func parse(_ formula: String) throws -> Expr {
        var p = FormulaParser(tokens: try FormulaLexer.tokenize(formula).filter { $0.kind != .space })
        guard !p.tokens.isEmpty else { throw FormulaSyntaxError(message: "Empty formula") }
        let e = try p.parseComparison()
        guard p.pos == p.tokens.count else { throw FormulaSyntaxError(message: "Unexpected \(p.tokens[p.pos].text)") }
        return e
    }

    private init(tokens: [LexToken]) { self.tokens = tokens }

    private var peek: LexToken? { pos < tokens.count ? tokens[pos] : nil }

    private func peekOp(_ ops: Set<String>) -> String? {
        guard let t = peek, t.kind == .op, ops.contains(t.text) else { return nil }
        return t.text
    }

    private mutating func parseComparison() throws -> Expr {
        var lhs = try parseConcat()
        while let op = peekOp(["=", "<>", "<", "<=", ">", ">="]) {
            pos += 1
            lhs = .binary(op, lhs, try parseConcat())
        }
        return lhs
    }

    private mutating func parseConcat() throws -> Expr {
        var lhs = try parseAdditive()
        while let op = peekOp(["&"]) {
            pos += 1
            lhs = .binary(op, lhs, try parseAdditive())
        }
        return lhs
    }

    private mutating func parseAdditive() throws -> Expr {
        var lhs = try parseMultiplicative()
        while let op = peekOp(["+", "-"]) {
            pos += 1
            lhs = .binary(op, lhs, try parseMultiplicative())
        }
        return lhs
    }

    private mutating func parseMultiplicative() throws -> Expr {
        var lhs = try parsePower()
        while let op = peekOp(["*", "/"]) {
            pos += 1
            lhs = .binary(op, lhs, try parsePower())
        }
        return lhs
    }

    private mutating func parsePower() throws -> Expr {
        var lhs = try parseUnary()
        while let op = peekOp(["^"]) {
            pos += 1
            lhs = .binary(op, lhs, try parseUnary())
        }
        return lhs
    }

    private mutating func parseUnary() throws -> Expr {
        if let op = peekOp(["-", "+"]) {
            pos += 1
            return .unary(op, try parseUnary())
        }
        return try parsePostfix()
    }

    private mutating func parsePostfix() throws -> Expr {
        var e = try parsePrimary()
        // Valid in Excel but not calculated here: Table1[Total], A1#, A1:INDEX(...).
        while let t = peek, t.kind == .colon || (t.kind == .other && (t.text == "#" || t.text.hasPrefix("["))) {
            pos += 1
            if t.kind == .colon {
                guard let next = peek, isName(next) else { throw FormulaSyntaxError(message: "Bad range") }
                _ = try parsePrimary()
            }
            e = .error(.name)
        }
        while peekOp(["%"]) != nil {
            pos += 1
            e = .unary("%", e)
        }
        return e
    }

    private func isName(_ t: LexToken) -> Bool {
        if case .sheet = t.kind { return true }
        return t.kind == .ident
    }

    /// The token after a colon, unless it is the name of a function.
    private func rangeEnd() -> String? {
        guard let colon = peek, colon.kind == .colon, pos + 1 < tokens.count else { return nil }
        if pos + 2 < tokens.count, tokens[pos + 2].kind == .lparen { return nil }
        return tokens[pos + 1].text
    }

    private mutating func expect(_ kind: TokenKind) throws {
        guard let t = peek, t.kind == kind else { throw FormulaSyntaxError(message: "Expected \(kind)") }
        pos += 1
    }

    private mutating func parsePrimary() throws -> Expr {
        guard let t = peek else { throw FormulaSyntaxError(message: "Unexpected end of formula") }
        pos += 1
        switch t.kind {
        case .number(let n):
            // 1:3 is whole rows.
            if let end = rangeEnd(), let range = CellRange(wholeFrom: t.text, to: end) {
                pos += 2
                return .range(range)
            }
            return .number(n)
        case .string(let s):
            return .text(s)
        case .error(let e):
            return .error(e)
        case .lparen:
            let e = try parseComparison()
            try expect(.rparen)
            return e
        case .ident:
            if let next = peek, next.kind == .lparen {
                pos += 1
                return .call(FormulaParser.functionName(t.text), try parseArguments())
            }
            let upper = t.text.uppercased()
            if upper == "TRUE" { return .bool(true) }
            if upper == "FALSE" { return .bool(false) }
            if let a = CellRef(t.text) {
                if let end = rangeEnd(), let b = CellRef(end) {
                    pos += 2
                    return .range(CellRange(a, b))
                }
                return .ref(a)
            }
            // A:C is whole columns.
            if let end = rangeEnd(), let range = CellRange(wholeFrom: t.text, to: end) {
                pos += 2
                return .range(range)
            }
            // Unknown names (named ranges and the like) evaluate to #NAME?, as in Excel.
            return .error(.name)
        case .sheet:
            // Another sheet: valid, but each sheet is calculated on its own, so the saved value is shown.
            guard let next = peek, isName(next) || isNumberOrError(next) else { throw FormulaSyntaxError(message: "Missing cell") }
            let e = try parsePrimary()
            return e == .error(.ref) ? e : .error(.name)
        case .other where t.text == "@" || t.text == "!":
            _ = try parsePrimary()
            return .error(.name)
        case .other where t.text != "#":
            if let next = peek, next.kind == .other, next.text == "!" { return try parsePrimary() }
            return .error(.name)
        default:
            throw FormulaSyntaxError(message: "Unexpected \(t.text)")
        }
    }

    private func isNumberOrError(_ t: LexToken) -> Bool {
        switch t.kind {
        case .number, .error: return true
        default: return false
        }
    }

    private mutating func parseArguments() throws -> [Expr] {
        var args: [Expr] = []
        if let t = peek, t.kind == .rparen { pos += 1; return args }
        while true {
            if let t = peek, t.kind == .comma || t.kind == .rparen {
                // Left empty, as in VLOOKUP(A1,B:C,2,): valid in Excel, not calculated here.
                args.append(.error(.name))
            } else {
                args.append(try parseComparison())
            }
            guard let t = peek else { throw FormulaSyntaxError(message: "Missing )") }
            pos += 1
            if t.kind == .rparen { return args }
            guard t.kind == .comma else { throw FormulaSyntaxError(message: "Expected , or )") }
        }
    }

    /// Upper-cases and drops Excel's "_xlfn." future-function prefix.
    static func functionName(_ raw: String) -> String {
        var name = raw.uppercased()
        for prefix in ["_XLFN._XLWS.", "_XLFN.", "_XLWS."] where name.hasPrefix(prefix) {
            name = String(name.dropFirst(prefix.count))
            break
        }
        return name
    }
}
