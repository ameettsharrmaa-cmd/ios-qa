import Foundation

/// Rewrites the references inside formula text: after inserting or deleting rows and columns,
/// when copying or sorting a formula to another row, and when saving for Excel.
/// Formulas that can't be tokenized are returned unchanged.
enum FormulaRewriter {
    /// A reference found in a formula. Whole columns and rows are ranges over the full height or width.
    struct Reference {
        enum Kind { case cell, range, columns, rows }
        let kind: Kind
        var a: RefPart
        /// Same as "a" for a single cell.
        var b: RefPart

        var text: String {
            switch kind {
            case .cell: return a.text
            case .range: return a.text + ":" + b.text
            case .columns:
                return (a.absCol ? "$" : "") + CellRef.columnName(a.ref.col) + ":" + (b.absCol ? "$" : "") + CellRef.columnName(b.ref.col)
            case .rows:
                return (a.absRow ? "$" : "") + String(a.ref.row + 1) + ":" + (b.absRow ? "$" : "") + String(b.ref.row + 1)
            }
        }
    }

    /// Calls "transform" for every reference in a formula body (no leading "=") whose sheet name passes
    /// "applies" (nil = no sheet name), and splices in the result; nil becomes "#REF!".
    static func rewriteBody(_ body: String, where applies: (String?) -> Bool = { _ in true },
                            _ transform: (Reference) -> Reference?) -> String {
        guard let tokens = try? FormulaLexer.tokenize(body) else { return body }
        var out = ""
        var i = 0
        while i < tokens.count {
            guard let (found, end) = findReference(in: tokens, at: i) else {
                out += tokens[i].text
                i += 1
                continue
            }
            // A range is left alone as a whole: its last cell has no sheet name of its own.
            guard applies(sheetName(in: tokens, before: i)) else {
                out += tokens[i...end].map(\.text).joined()
                i = end + 1
                continue
            }
            out += transform(found)?.text ?? FormulaError.ref.rawValue
            i = end + 1
        }
        return out
    }

    /// The reference starting at token "i" and the index of its last token.
    private static func findReference(in tokens: [LexToken], at i: Int) -> (Reference, Int)? {
        func nextNonSpace(_ from: Int) -> Int? {
            var j = from
            while j < tokens.count, tokens[j].kind == .space { j += 1 }
            return j < tokens.count ? j : nil
        }
        let t = tokens[i]
        switch t.kind {
        case .ident, .number: break
        default: return nil
        }
        // "#REF!A1": what is left of a deleted sheet.
        if i > 0, case .error = tokens[i - 1].kind { return nil }
        let after = nextNonSpace(i + 1)
        if let after, tokens[after].kind == .lparen { return nil }
        if let after, tokens[after].kind == .colon, let end = nextNonSpace(after + 1) {
            let isCall = nextNonSpace(end + 1).map { tokens[$0].kind == .lparen } ?? false
            if !isCall, let whole = wholeReference(t.text, tokens[end].text) { return (whole, end) }
            if !isCall, let a = RefPart(t.text), let b = RefPart(tokens[end].text) {
                return (Reference(kind: .range, a: a, b: b), end)
            }
        }
        guard let a = RefPart(t.text) else { return nil }
        return (Reference(kind: .cell, a: a, b: a), i)
    }

    /// "A:C" or "1:3".
    private static func wholeReference(_ first: String, _ last: String) -> Reference? {
        guard let x = WholePart(first), let y = WholePart(last), x.isColumn == y.isColumn else { return nil }
        if x.isColumn {
            return Reference(kind: .columns,
                             a: RefPart(ref: CellRef(row: 0, col: x.index), absCol: x.isAbsolute, absRow: true),
                             b: RefPart(ref: CellRef(row: CellRef.maxRows - 1, col: y.index), absCol: y.isAbsolute, absRow: true))
        }
        return Reference(kind: .rows,
                         a: RefPart(ref: CellRef(row: x.index, col: 0), absCol: true, absRow: x.isAbsolute),
                         b: RefPart(ref: CellRef(row: y.index, col: CellRef.maxCols - 1), absCol: true, absRow: y.isAbsolute))
    }

    private static func sheetName(in tokens: [LexToken], before i: Int) -> String? {
        guard i > 0, case .sheet(let name) = tokens[i - 1].kind else { return nil }
        return name
    }

    // MARK: Structural edits

    /// "input" is the full cell input, starting with "=". Only references to "editedSheet" move;
    /// those without a sheet name belong to "formulaSheet", the sheet the formula is on.
    static func adjust(_ input: String, for edit: StructuralEdit, editedSheet: String? = nil,
                       formulaSheet: String? = nil) -> String {
        guard input.hasPrefix("=") else { return input }
        let edited = editedSheet?.lowercased()
        return "=" + rewriteBody(String(input.dropFirst()), where: { ($0 ?? formulaSheet)?.lowercased() == edited }) { reference in
            var out = reference
            if reference.kind == .cell {
                guard let moved = Sheet.map(reference.a.ref, edit) else { return nil }
                out.a.ref = moved
            } else {
                guard let span = adjustSpan(reference.a.ref, reference.b.ref, edit) else { return nil }
                out.a.ref = span.0
                out.b.ref = span.1
            }
            return out
        }
    }

    /// Puts the new name of a sheet in front of the references to it.
    static func renameSheet(_ input: String, from old: String, to new: String) -> String {
        guard input.hasPrefix("="), input.contains("!"),
              let tokens = try? FormulaLexer.tokenize(String(input.dropFirst())) else { return input }
        return "=" + tokens.map { token -> String in
            guard case .sheet(let name) = token.kind else { return token.text }
            // "Jan:Dec" names a first and a last sheet.
            let parts = name.components(separatedBy: ":")
            guard parts.contains(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) else { return token.text }
            return quoted(parts.map { $0.caseInsensitiveCompare(old) == .orderedSame ? new : $0 }.joined(separator: ":")) + "!"
        }.joined()
    }

    /// Sheet names need quotes unless they are plain words that can't be read as a cell.
    private static func quoted(_ name: String) -> String {
        let isWord = name.range(of: "^[A-Za-z_][A-Za-z0-9_]*$", options: .regularExpression) != nil
        let looksLikeCell = RefPart(name) != nil || name.range(of: "^[Rr]?[0-9]*[Cc]?[0-9]*$", options: .regularExpression) != nil
        return isWord && !looksLikeCell ? name : "'" + name.replacingOccurrences(of: "'", with: "''") + "'"
    }

    /// Ranges grow with inserts inside them and shrink with deletes; nil when fully deleted.
    private static func adjustSpan(_ a: CellRef, _ b: CellRef, _ edit: StructuralEdit) -> (CellRef, CellRef)? {
        let r1 = min(a.row, b.row), r2 = max(a.row, b.row)
        let c1 = min(a.col, b.col), c2 = max(a.col, b.col)
        func insert(_ lo: Int, _ hi: Int, at: Int, n: Int) -> (Int, Int) {
            (lo >= at ? lo + n : lo, hi >= at ? hi + n : hi)
        }
        func last(_ hi: Int, _ limit: Int) -> Int { min(hi, limit - 1) }
        func delete(_ lo: Int, _ hi: Int, at: Int, n: Int) -> (Int, Int)? {
            let newLo = lo < at ? lo : (lo >= at + n ? lo - n : at)
            let newHi = hi < at ? hi : (hi >= at + n ? hi - n : at - 1)
            return newHi < newLo ? nil : (newLo, newHi)
        }
        switch edit {
        case .insertRows(let at, let n):
            let (lo, hi) = insert(r1, r2, at: at, n: n)
            return (CellRef(row: lo, col: c1), CellRef(row: last(hi, CellRef.maxRows), col: c2))
        case .deleteRows(let at, let n):
            guard let span = delete(r1, r2, at: at, n: n) else { return nil }
            return (CellRef(row: span.0, col: c1), CellRef(row: span.1, col: c2))
        case .insertColumns(let at, let n):
            let (lo, hi) = insert(c1, c2, at: at, n: n)
            return (CellRef(row: r1, col: lo), CellRef(row: r2, col: last(hi, CellRef.maxCols)))
        case .deleteColumns(let at, let n):
            guard let span = delete(c1, c2, at: at, n: n) else { return nil }
            return (CellRef(row: r1, col: span.0), CellRef(row: r2, col: span.1))
        }
    }

    // MARK: Relative copy

    /// Moves relative references by the offset (absolute $ parts stay). Body has no leading "=".
    static func translate(_ body: String, dRow: Int, dCol: Int) -> String {
        rewriteBody(body) { reference in
            func move(_ p: RefPart) -> RefPart? {
                var q = p
                let row = p.absRow ? p.ref.row : p.ref.row + dRow
                let col = p.absCol ? p.ref.col : p.ref.col + dCol
                guard row >= 0, col >= 0, row < CellRef.maxRows, col < CellRef.maxCols else { return nil }
                q.ref = CellRef(row: row, col: col)
                return q
            }
            guard let a = move(reference.a), let b = move(reference.b) else { return nil }
            var out = reference
            out.a = a
            out.b = b
            return out
        }
    }

    // MARK: Inspection

    /// Upper-cased names of the functions called in a cell input.
    static func functionNames(in input: String) -> Set<String> {
        let body = input.hasPrefix("=") ? String(input.dropFirst()) : input
        guard let tokens = try? FormulaLexer.tokenize(body).filter({ $0.kind != .space }) else { return [] }
        var names = Set<String>()
        for (i, t) in tokens.enumerated() where t.kind == .ident && i + 1 < tokens.count && tokens[i + 1].kind == .lparen {
            names.insert(FormulaParser.functionName(t.text))
        }
        return names
    }

    /// What a formula reads besides the cells of its own sheet.
    struct OutsideReads {
        /// Lower-cased sheet names.
        var sheets = Set<String>()
        /// Names, tables or another file: it isn't known which cells those are.
        var isUnknown = false
        /// Tables and other files are not part of an exported workbook, so Excel would call the file damaged.
        var needsMissingPart = false
    }

    static func outsideReads(of input: String) -> OutsideReads {
        var out = OutsideReads()
        guard let tokens = try? FormulaLexer.tokenize(String(input.dropFirst())).filter({ $0.kind != .space }) else { return out }
        for (i, t) in tokens.enumerated() {
            switch t.kind {
            case .sheet(let name):
                if name.contains("[") { out.isUnknown = true; out.needsMissingPart = true }
                for part in name.lowercased().components(separatedBy: ":") { out.sheets.insert(part) }
            case .other where t.text.hasPrefix("["):
                out.isUnknown = true
                out.needsMissingPart = true
            case .ident:
                let isCall = i + 1 < tokens.count && tokens[i + 1].kind == .lparen
                let isColumn = WholePart(t.text) != nil
                    && ((i > 0 && tokens[i - 1].kind == .colon) || (i + 1 < tokens.count && tokens[i + 1].kind == .colon))
                if !isCall, !isColumn, RefPart(t.text) == nil, !["TRUE", "FALSE"].contains(t.text.uppercased()) {
                    out.isUnknown = true
                }
            default:
                break
            }
        }
        return out
    }

    // MARK: Typing

    /// Straightens curly quotes and adds the closing brackets left off at the end, like Excel does.
    static func completed(_ input: String) -> String {
        guard input.hasPrefix("=") else { return input }
        var s = input
        for (curly, straight) in [("“", "\""), ("”", "\""), ("‘", "'"), ("’", "'")] {
            s = s.replacingOccurrences(of: curly, with: straight)
        }
        // Curly quotes inside a text in straight quotes were meant as they are.
        if (try? FormulaParser.parse(String(input.dropFirst()))) != nil { return input }
        guard let tokens = try? FormulaLexer.tokenize(String(s.dropFirst())) else { return input }
        let open = tokens.filter { $0.kind == .lparen }.count - tokens.filter { $0.kind == .rparen }.count
        if open > 0 { s += String(repeating: ")", count: open) }
        return (try? FormulaParser.parse(String(s.dropFirst()))) != nil ? s : input
    }

    // MARK: Excel

    /// Functions added after 2007. Excel files store them with a prefix; without it Excel shows #NAME?.
    private static let newerFunctions: Set<String> = [
        "ACOT", "ACOTH", "AGGREGATE", "ANCHORARRAY", "ARABIC", "ARRAYTOTEXT", "BASE", "BETA.DIST", "BETA.INV", "BINOM.DIST",
        "BINOM.DIST.RANGE", "BINOM.INV", "BITAND", "BITLSHIFT", "BITOR", "BITRSHIFT", "BITXOR", "BYCOL", "BYROW",
        "CEILING.MATH", "CEILING.PRECISE", "CHISQ.DIST", "CHISQ.DIST.RT", "CHISQ.INV", "CHISQ.INV.RT", "CHISQ.TEST",
        "CHOOSECOLS", "CHOOSEROWS", "COMBINA", "CONCAT", "CONFIDENCE.NORM", "CONFIDENCE.T", "COT", "COTH",
        "COVARIANCE.P", "COVARIANCE.S", "CSC", "CSCH", "DAYS", "DECIMAL", "DROP", "ENCODEURL", "ERF.PRECISE",
        "ERFC.PRECISE", "EXPAND", "EXPON.DIST", "F.DIST", "F.DIST.RT", "F.INV", "F.INV.RT", "F.TEST", "FILTERXML",
        "FLOOR.MATH", "FLOOR.PRECISE", "FORECAST.ETS", "FORECAST.ETS.CONFINT", "FORECAST.ETS.SEASONALITY",
        "FORECAST.ETS.STAT", "FORECAST.LINEAR", "FORMULATEXT", "GAMMA", "GAMMA.DIST", "GAMMA.INV", "GAMMALN.PRECISE",
        "GAUSS", "GROUPBY", "HSTACK", "HYPGEOM.DIST", "IFNA", "IFS", "IMAGE", "IMCOSH", "IMCOT", "IMCSC", "IMCSCH",
        "IMSEC", "IMSECH", "IMSINH", "IMTAN", "ISFORMULA", "ISOMITTED", "ISOWEEKNUM", "LAMBDA", "LET", "LOGNORM.DIST",
        "LOGNORM.INV", "MAKEARRAY", "MAP", "MAXIFS", "MINIFS", "MODE.MULT", "MODE.SNGL", "MUNIT", "NEGBINOM.DIST",
        "NORM.DIST", "NORM.INV", "NORM.S.DIST", "NORM.S.INV", "NUMBERVALUE", "PDURATION", "PERCENTILE.EXC",
        "PERCENTILE.INC", "PERCENTOF", "PERCENTRANK.EXC", "PERCENTRANK.INC", "PERMUTATIONA", "PHI", "PIVOTBY",
        "POISSON.DIST", "QUARTILE.EXC", "QUARTILE.INC", "RANDARRAY", "RANK.AVG", "RANK.EQ", "REDUCE", "REGEXEXTRACT",
        "REGEXREPLACE", "REGEXTEST", "RRI", "SCAN", "SEC", "SECH", "SEQUENCE", "SHEET", "SHEETS", "SINGLE", "SKEW.P",
        "SORTBY", "STDEV.P", "STDEV.S", "SWITCH", "T.DIST", "T.DIST.2T", "T.DIST.RT", "T.INV", "T.INV.2T", "T.TEST",
        "TAKE", "TEXTAFTER", "TEXTBEFORE", "TEXTJOIN", "TEXTSPLIT", "TOCOL", "TOROW", "TRIMRANGE", "UNICHAR", "UNICODE",
        "UNIQUE", "VALUETOTEXT", "VAR.P", "VAR.S", "VSTACK", "WEBSERVICE", "WEIBULL.DIST", "WRAPCOLS", "WRAPROWS",
        "XLOOKUP", "XMATCH", "XOR", "Z.TEST",
    ]

    /// Formula text as Excel files store it: newer functions get their prefix, and "," separates arguments.
    static func excelBody(_ body: String) -> String {
        guard let tokens = try? FormulaLexer.tokenize(body) else { return body }
        var out = ""
        for (i, t) in tokens.enumerated() {
            if t.kind == .ident, i + 1 < tokens.count, tokens[i + 1].kind == .lparen {
                let name = t.text.uppercased()
                if name == "SORT" || name == "FILTER" {
                    out += "_xlfn._xlws."
                } else if newerFunctions.contains(name) {
                    out += "_xlfn."
                }
            }
            out += t.kind == .comma ? "," : t.text
        }
        return out
    }
}
