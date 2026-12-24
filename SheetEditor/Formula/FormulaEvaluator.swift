import Foundation

/// Evaluates a parsed formula against cell values supplied by `lookup`.
struct FormulaEvaluator {
    /// Functions available on the free tier.
    static let basicFunctions: Set<String> = ["SUM", "AVERAGE", "MIN", "MAX", "COUNT"]
    /// Functions that need Pro to enter (files that already contain them still calculate).
    static let proFunctions: Set<String> = ["IF", "ROUND", "CONCAT", "CONCATENATE"]
    static var allFunctions: Set<String> { basicFunctions.union(proFunctions) }

    let lookup: (CellRef) -> FormulaValue
    /// Cells outside this rectangle are known to be empty, so big ranges like A1:A100000 stay fast.
    var bounds: CellRange?
    /// Optional cache for SUM/AVERAGE over one column: (column, top row, bottom row) -> sum and count of
    /// the numbers there, added in row order from 0; throws the first error in the span. Nil means
    /// "not cached", and the cells are read one by one.
    var columnTotal: ((_ col: Int, _ top: Int, _ bottom: Int) throws -> (sum: Double, count: Int)?)?

    func evaluate(_ e: Expr) -> FormulaValue {
        do {
            return try value(e)
        } catch let err as FormulaError {
            return .error(err)
        } catch {
            return .error(.value)
        }
    }

    // MARK: Core

    /// Never returns `.error`: errors are thrown so they propagate through every operator.
    private func value(_ e: Expr) throws -> FormulaValue {
        switch e {
        case .number(let n): return .number(n)
        case .text(let s): return .text(s)
        case .bool(let b): return .bool(b)
        case .error(let err): throw err
        case .ref(let r): return try cellValue(r)
        case .range: throw FormulaError.value
        case .unary(let op, let x):
            switch op {
            case "-":
                let n = try FormulaEvaluator.toNumber(try value(x))
                return .number(-n)
            case "%":
                let n = try FormulaEvaluator.toNumber(try value(x))
                return .number(n / 100)
            default: return try value(x)
            }
        case .binary(let op, let a, let b):
            return try binary(op, try value(a), try value(b))
        case .call(let name, let args):
            return try call(name, args)
        }
    }

    private func cellValue(_ r: CellRef) throws -> FormulaValue {
        let v = lookup(r)
        if case .error(let err) = v { throw err }
        return v
    }

    private func binary(_ op: String, _ a: FormulaValue, _ b: FormulaValue) throws -> FormulaValue {
        switch op {
        case "&":
            return .text(try FormulaEvaluator.toText(a) + FormulaEvaluator.toText(b))
        case "=", "<>", "<", "<=", ">", ">=":
            let c = FormulaEvaluator.compare(a, b)
            switch op {
            case "=": return .bool(c == 0)
            case "<>": return .bool(c != 0)
            case "<": return .bool(c < 0)
            case "<=": return .bool(c <= 0)
            case ">": return .bool(c > 0)
            default: return .bool(c >= 0)
            }
        default:
            let x = try FormulaEvaluator.toNumber(a)
            let y = try FormulaEvaluator.toNumber(b)
            let r: Double
            switch op {
            case "+": r = x + y
            case "-": r = x - y
            case "*": r = x * y
            case "/":
                guard y != 0 else { throw FormulaError.div0 }
                r = x / y
            case "^":
                if x == 0 && y < 0 { throw FormulaError.div0 }
                r = pow(x, y)
            default: throw FormulaError.value
            }
            guard r.isFinite else { throw FormulaError.num }
            return .number(r)
        }
    }

    // MARK: Functions

    private func call(_ name: String, _ args: [Expr]) throws -> FormulaValue {
        switch name {
        case "SUM":
            return .number(try sumAndCount(args).sum)
        case "AVERAGE":
            let total = try sumAndCount(args)
            guard total.count > 0 else { throw FormulaError.div0 }
            return .number(total.sum / Double(total.count))
        case "MIN":
            return .number(try numbers(args).min() ?? 0)
        case "MAX":
            return .number(try numbers(args).max() ?? 0)
        case "COUNT":
            return .number(Double(try count(args)))
        case "IF":
            guard args.count == 2 || args.count == 3 else { throw FormulaError.value }
            let cond = try FormulaEvaluator.toBool(try value(args[0]))
            if cond { return try value(args[1]) }
            if args.count == 3 { return try value(args[2]) }
            return .bool(false)
        case "ROUND":
            guard args.count == 1 || args.count == 2 else { throw FormulaError.value }
            let x = try FormulaEvaluator.toNumber(try value(args[0]))
            var digits = 0
            if args.count == 2 {
                let d = try FormulaEvaluator.toNumber(try value(args[1]))
                digits = Int(max(-15, min(15, d)))
            }
            return .number(FormulaEvaluator.round(x, digits))
        case "CONCAT", "CONCATENATE":
            var s = ""
            for v in try flatten(args) { s += try FormulaEvaluator.toText(v) }
            return .text(s)
        default:
            throw FormulaError.name
        }
    }

    private func clipped(_ range: CellRange) -> CellRange? {
        guard let bounds else { return range }
        return range.intersection(bounds)
    }

    /// Cells referenced by a range, clipped to the used area.
    private func rangeValues(_ range: CellRange) throws -> [FormulaValue] {
        guard let clip = clipped(range) else { return [] }
        var out: [FormulaValue] = []
        for r in clip.top...clip.bottom {
            for c in clip.left...clip.right {
                let v = lookup(CellRef(row: r, col: c))
                if case .error(let err) = v { throw err }
                out.append(v)
            }
        }
        return out
    }

    /// Numbers for SUM/AVERAGE/MIN/MAX. In ranges, text and booleans are skipped (as in Excel);
    /// values typed directly into the call are converted.
    private func numbers(_ args: [Expr]) throws -> [Double] {
        var out: [Double] = []
        for a in args {
            switch a {
            case .range(let r):
                for v in try rangeValues(r) { if case .number(let n) = v { out.append(n) } }
            case .ref(let r):
                if case .number(let n) = try cellValue(r) { out.append(n) }
            default:
                out.append(try FormulaEvaluator.toNumber(try value(a)))
            }
        }
        return out
    }

    /// `numbers(args).reduce(0, +)` and its count, without building arrays of every value in the ranges.
    /// The additions happen in the same order, so the result is identical.
    private func sumAndCount(_ args: [Expr]) throws -> (sum: Double, count: Int) {
        var sum = 0.0
        var count = 0
        for a in args {
            switch a {
            case .range(let r):
                guard let clip = clipped(r) else { continue }
                // A cached column total starts from 0, so it can stand in for the additions only
                // while nothing has been added yet.
                if clip.colCount == 1, sum == 0, let columnTotal,
                   let total = try columnTotal(clip.left, clip.top, clip.bottom) {
                    sum = total.sum
                    count += total.count
                    continue
                }
                // Errors win over numbers wherever they are in the range (as reading the whole range did).
                var rangeSum = sum, rangeCount = 0
                for row in clip.top...clip.bottom {
                    for col in clip.left...clip.right {
                        let v = lookup(CellRef(row: row, col: col))
                        if case .error(let err) = v { throw err }
                        if case .number(let n) = v { rangeSum += n; rangeCount += 1 }
                    }
                }
                sum = rangeSum
                count += rangeCount
            case .ref(let r):
                if case .number(let n) = try cellValue(r) { sum += n; count += 1 }
            default:
                sum += try FormulaEvaluator.toNumber(try value(a))
                count += 1
            }
        }
        return (sum, count)
    }

    /// COUNT counts numeric values and ignores everything else. It fails only when an argument can't be calculated
    /// here (another sheet, an unknown function): ignoring that would show a wrong count.
    private func count(_ args: [Expr]) throws -> Int {
        var n = 0
        for a in args {
            switch a {
            case .range(let r):
                guard let clip = clipped(r) else { continue }
                for ref in clip.cells { if case .number = lookup(ref) { n += 1 } }
            case .ref(let r):
                if case .number = lookup(r) { n += 1 }
            default:
                do {
                    let v = try value(a)
                    _ = try FormulaEvaluator.toNumber(v)
                    if case .text(let s) = v, s.isEmpty { continue }
                    n += 1
                } catch FormulaError.name {
                    throw FormulaError.name
                } catch {}
            }
        }
        return n
    }

    private func flatten(_ args: [Expr]) throws -> [FormulaValue] {
        var out: [FormulaValue] = []
        for a in args {
            if case .range(let r) = a { out += try rangeValues(r) } else { out.append(try value(a)) }
        }
        return out
    }

    // MARK: Coercion (shared with the rest of the app)

    static func toNumber(_ v: FormulaValue) throws -> Double {
        switch v {
        case .empty: return 0
        case .number(let n): return n
        case .bool(let b): return b ? 1 : 0
        case .text(let s):
            if let n = Calculator.parseNumber(s) { return n }
            throw FormulaError.value
        case .error(let e): throw e
        }
    }

    static func toText(_ v: FormulaValue) throws -> String {
        switch v {
        case .empty: return ""
        case .number(let n): return CellFormatter.general(n)
        case .bool(let b): return b ? "TRUE" : "FALSE"
        case .text(let s): return s
        case .error(let e): throw e
        }
    }

    static func toBool(_ v: FormulaValue) throws -> Bool {
        switch v {
        case .empty: return false
        case .number(let n): return n != 0
        case .bool(let b): return b
        case .text(let s):
            switch s.uppercased() {
            case "TRUE": return true
            case "FALSE": return false
            default: throw FormulaError.value
            }
        case .error(let e): throw e
        }
    }

    /// -1, 0 or 1. Empty compares as 0 / "" / FALSE depending on the other side.
    /// Mixed types order like Excel: numbers < text < booleans.
    static func compare(_ a: FormulaValue, _ b: FormulaValue) -> Int {
        func normalized(_ v: FormulaValue, other: FormulaValue) -> FormulaValue {
            guard case .empty = v else { return v }
            switch other {
            case .text: return .text("")
            case .bool: return .bool(false)
            default: return .number(0)
            }
        }
        let x = normalized(a, other: b), y = normalized(b, other: a)
        func rank(_ v: FormulaValue) -> Int {
            switch v {
            case .number, .empty: return 0
            case .text: return 1
            case .bool: return 2
            case .error: return 3
            }
        }
        switch (x, y) {
        case (.number(let p), .number(let q)): return p == q ? 0 : (p < q ? -1 : 1)
        case (.text(let p), .text(let q)):
            let r = p.caseInsensitiveCompare(q)
            return r == .orderedSame ? 0 : (r == .orderedAscending ? -1 : 1)
        case (.bool(let p), .bool(let q)): return p == q ? 0 : (!p ? -1 : 1)
        default:
            let rx = rank(x), ry = rank(y)
            return rx == ry ? 0 : (rx < ry ? -1 : 1)
        }
    }

    /// Excel-style rounding: half away from zero, done in decimal so 2.675 rounds to 2.68.
    static func round(_ x: Double, _ digits: Int) -> Double {
        let d = max(-15, min(15, digits))
        if d < 0 {
            let factor = pow(10, Double(-d))
            return (x / factor).rounded(.toNearestOrAwayFromZero) * factor
        }
        guard var input = Decimal(string: String(x), locale: Locale(identifier: "en_US_POSIX")) else {
            let factor = pow(10, Double(d))
            return (x * factor).rounded(.toNearestOrAwayFromZero) / factor
        }
        var result = Decimal()
        NSDecimalRound(&result, &input, d, .plain)
        // Going through text gives the nearest Double (NSDecimalNumber.doubleValue can be off by an ulp).
        return Double(result.description) ?? NSDecimalNumber(decimal: result).doubleValue
    }
}
