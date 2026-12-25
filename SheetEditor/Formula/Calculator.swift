import Foundation

/// Holds a sheet's cell inputs and their computed values.
///
/// Formulas are evaluated in dependency (topological) order, so a cell is always computed after
/// every formula it reads. Formulas that never become ready are part of, or depend on, a cycle
/// and get `#CYCLE!`. Editing one cell only recalculates that cell and its transitive dependents.
/// Evaluation is iterative, so long chains (A2=A1+1, A3=A2+1, ...) can't overflow the stack.
final class Calculator {
    private(set) var inputs: [CellRef: String] = [:]
    private var cached: [CellRef: String] = [:]
    private var formulas: [CellRef: Expr] = [:]
    private var values: [CellRef: FormulaValue] = [:]
    /// Single-cell precedents of each formula.
    private var refsOf: [CellRef: Set<CellRef>] = [:]
    /// Range precedents of each formula.
    private var rangesOf: [CellRef: [CellRange]] = [:]
    /// Reverse index: cell -> formulas that reference it directly.
    private var dependentsOf: [CellRef: Set<CellRef>] = [:]
    /// Range formulas by each column their ranges cover, so finding who reads a cell doesn't scan every
    /// range formula (that made a column of 20k running totals quadratic). Wider ranges go in `wideRangeFormulas`.
    private var rangeFormulasByCol: [Int: Set<CellRef>] = [:]
    private var wideRangeFormulas = Set<CellRef>()
    private static let wideRangeColumns = 64
    private var bounds: CellRange?
    /// Formulas that show the value saved by another app because they can't be calculated here.
    private(set) var savedValueCells = Set<CellRef>()

    /// Running totals down one column from a fixed top row, extended lazily: `sums[k]` is the sum
    /// (added in row order, starting from 0) of the numbers in rows top...top+k. SUM(A$2:A1001),
    /// SUM(A$2:A2001), ... share one run instead of each re-reading the column, which made a column of
    /// running totals quadratic (5M lookups for 100 totals over 100k rows, on load and on every edit of A2).
    /// The run does the same additions in the same order as reading the range, so results are identical.
    private struct ColumnRun {
        var sums: [Double] = []
        var counts: [Int] = []
        /// Offset of the first error cell; the run never extends past it.
        var errorOffset: Int?
        var error: FormulaError = .value
    }
    /// Column -> top row -> run.
    private var runs: [Int: [Int: ColumnRun]] = [:]
    private var runEntries = 0
    /// Ranges shorter than this are just read; no run is kept for them.
    private static let minRunRows = 32
    /// Caps run memory (16 bytes an entry) for sheets with many long ranges starting on different rows.
    private static let maxRunEntries = 2_000_000
    /// A column with more runs than this drops them all on a change instead of trimming each one.
    private static let maxRunsPerColumn = 64

    init(_ inputs: [CellRef: String] = [:], cached: [CellRef: String] = [:]) {
        load(inputs, cached: cached)
    }

    convenience init(sheet: Sheet) {
        var inputs: [CellRef: String] = [:]
        inputs.reserveCapacity(sheet.cells.count)
        var cached: [CellRef: String] = [:]
        for (ref, cell) in sheet.cells where !cell.input.isEmpty {
            inputs[ref] = cell.input
            if let c = cell.cached { cached[ref] = c }
        }
        self.init(inputs, cached: cached)
    }

    func value(at ref: CellRef) -> FormulaValue { values[ref] ?? .empty }

    func isFormula(_ ref: CellRef) -> Bool { formulas[ref] != nil }

    // MARK: Loading and editing

    func load(_ inputs: [CellRef: String], cached: [CellRef: String] = [:]) {
        // Filtering always copied the whole dictionary; only do it when there is something to drop.
        self.inputs = inputs.contains { $0.value.isEmpty } ? inputs.filter { !$0.value.isEmpty } : inputs
        self.cached = cached
        formulas = [:]; values = [:]; refsOf = [:]; rangesOf = [:]; dependentsOf = [:]
        rangeFormulasByCol = [:]; wideRangeFormulas = []
        runs = [:]; runEntries = 0
        savedValueCells = []
        bounds = nil
        values.reserveCapacity(self.inputs.count)
        var top = Int.max, left = Int.max, bottom = Int.min, right = Int.min
        for (ref, input) in self.inputs {
            top = min(top, ref.row); bottom = max(bottom, ref.row)
            left = min(left, ref.col); right = max(right, ref.col)
            if Calculator.isFormula(input) {
                register(ref, input)
            } else {
                values[ref] = Calculator.constant(input)
            }
        }
        if top <= bottom { bounds = CellRange(top: top, left: left, bottom: bottom, right: right) }
        evaluate(Set(formulas.keys))
    }

    /// Changes one cell and recalculates what depends on it. Returns every cell whose value was recomputed.
    @discardableResult
    func update(_ ref: CellRef, input: String?, cached cachedValue: String? = nil) -> Set<CellRef> {
        unregister(ref)
        let text = input ?? ""
        if text.isEmpty {
            inputs.removeValue(forKey: ref)
            setValue(nil, at: ref)
        } else {
            inputs[ref] = text
            extendBounds(ref)
            if Calculator.isFormula(text) {
                register(ref, text)
            } else {
                setValue(Calculator.constant(text), at: ref)
            }
        }
        if let cachedValue { cached[ref] = cachedValue } else { cached.removeValue(forKey: ref) }

        var dirty = dependents(of: ref)
        if formulas[ref] != nil { dirty.insert(ref) }
        evaluate(dirty)
        dirty.insert(ref)
        return dirty
    }

    private func register(_ ref: CellRef, _ input: String) {
        let expr: Expr
        do {
            expr = try FormulaParser.parse(String(input.dropFirst()))
        } catch {
            expr = .error(.syntax)
        }
        formulas[ref] = expr
        var refs = Set<CellRef>()
        var ranges: [CellRange] = []
        Calculator.collect(expr, refs: &refs, ranges: &ranges)
        refsOf[ref] = refs
        rangesOf[ref] = ranges
        for r in refs { dependentsOf[r, default: []].insert(ref) }
        for range in ranges {
            if range.colCount > Calculator.wideRangeColumns {
                wideRangeFormulas.insert(ref)
            } else {
                for c in range.left...range.right { rangeFormulasByCol[c, default: []].insert(ref) }
            }
        }
    }

    private func unregister(_ ref: CellRef) {
        if let refs = refsOf[ref] {
            for r in refs { dependentsOf[r]?.remove(ref) }
        }
        for range in rangesOf[ref] ?? [] {
            if range.colCount > Calculator.wideRangeColumns {
                wideRangeFormulas.remove(ref)
            } else {
                for c in range.left...range.right { rangeFormulasByCol[c]?.remove(ref) }
            }
        }
        formulas.removeValue(forKey: ref)
        savedValueCells.remove(ref)
        refsOf.removeValue(forKey: ref)
        rangesOf.removeValue(forKey: ref)
    }

    private func extendBounds(_ ref: CellRef) {
        bounds = bounds.map { $0.union(CellRange(ref)) } ?? CellRange(ref)
    }

    /// Every formula that (transitively) reads `ref`.
    func dependents(of ref: CellRef) -> Set<CellRef> {
        var result = Set<CellRef>()
        var stack = [ref]
        while let cell = stack.popLast() {
            var direct = dependentsOf[cell] ?? []
            for f in rangeFormulasByCol[cell.col] ?? [] where rangesOf[f]?.contains(where: { $0.contains(cell) }) == true {
                direct.insert(f)
            }
            for f in wideRangeFormulas where rangesOf[f]?.contains(where: { $0.contains(cell) }) == true {
                direct.insert(f)
            }
            for f in direct where !result.contains(f) {
                result.insert(f)
                stack.append(f)
            }
        }
        return result
    }

    // MARK: Evaluation

    private func evaluate(_ dirty: Set<CellRef>) {
        guard !dirty.isEmpty else { return }
        var indegree: [CellRef: Int] = [:]
        var waiting: [CellRef: [CellRef]] = [:]
        let dirtyList = Array(dirty)
        // Dirty rows per column, sorted, so a range finds the dirty cells inside it by binary search.
        // Walking the range (or every dirty cell) per formula was quadratic for 20k range formulas.
        var dirtyRows: [Int: [Int]] = [:]
        for r in dirtyList { dirtyRows[r.col, default: []].append(r.row) }
        for col in Array(dirtyRows.keys) { dirtyRows[col]?.sort() }

        for f in dirtyList {
            var deps = Set<CellRef>()
            for r in refsOf[f] ?? [] where dirty.contains(r) { deps.insert(r) }
            for range in rangesOf[f] ?? [] {
                if range.colCount <= dirtyRows.count {
                    for col in range.left...range.right {
                        if let rows = dirtyRows[col] { Calculator.addDirty(rows, col: col, in: range, to: &deps) }
                    }
                } else {
                    for (col, rows) in dirtyRows where col >= range.left && col <= range.right {
                        Calculator.addDirty(rows, col: col, in: range, to: &deps)
                    }
                }
            }
            indegree[f] = deps.count
            for d in deps { waiting[d, default: []].append(f) }
        }

        // Row-major order keeps results deterministic.
        var queue = dirtyList.filter { indegree[$0] == 0 }.sorted()
        var head = 0
        while head < queue.count {
            let cell = queue[head]
            head += 1
            setValue(compute(cell), at: cell)
            for next in waiting[cell] ?? [] {
                let left = (indegree[next] ?? 1) - 1
                indegree[next] = left
                if left == 0 { queue.append(next) }
            }
        }
        for f in dirtyList where (indegree[f] ?? 0) > 0 {
            setValue(.error(.cycle), at: f)
        }
    }

    private func compute(_ ref: CellRef) -> FormulaValue {
        guard let expr = formulas[ref] else { return values[ref] ?? .empty }
        let evaluator = FormulaEvaluator(lookup: { [unowned self] r in self.values[r] ?? .empty },
                                         bounds: bounds ?? CellRange(ref),
                                         columnTotal: { [unowned self] col, top, bottom in
                                             try self.columnTotal(col: col, top: top, bottom: bottom)
                                         })
        var v = evaluator.evaluate(expr)
        if case .empty = v { v = .number(0) }
        // A function or syntax this engine doesn't know (e.g. VLOOKUP, Sheet2!A1 from an Excel file):
        // show the value the other app saved.
        if case .error(let err) = v, err == .name || err == .syntax, let saved = cached[ref] {
            v = Calculator.constant(saved)
            savedValueCells.insert(ref)
        } else {
            savedValueCells.remove(ref)
        }
        return v
    }

    // MARK: Values and column runs

    /// Every change to `values` after loading goes through here, so column runs never keep stale sums.
    private func setValue(_ value: FormulaValue?, at ref: CellRef) {
        if let value { values[ref] = value } else { values.removeValue(forKey: ref) }
        guard var colRuns = runs.removeValue(forKey: ref.col) else { return }
        if colRuns.count > Calculator.maxRunsPerColumn {
            for run in colRuns.values { runEntries -= run.sums.count }
            return
        }
        for top in Array(colRuns.keys) where top <= ref.row {
            // Moved out of the dictionary so trimming doesn't copy the arrays.
            guard var run = colRuns.removeValue(forKey: top) else { continue }
            let k = ref.row - top
            if k < run.sums.count {
                runEntries -= run.sums.count - k
                run.sums.removeSubrange(k...)
                run.counts.removeSubrange(k...)
            }
            if let e = run.errorOffset, e >= k { run.errorOffset = nil }
            if !run.sums.isEmpty || run.errorOffset != nil { colRuns[top] = run }
        }
        if !colRuns.isEmpty { runs[ref.col] = colRuns }
    }

    /// Sum and count of the numbers in rows top...bottom of `col`, from a cached run. Throws the first
    /// error in that span, as reading the range would. Nil when the span is too short to be worth caching
    /// or the cache is full; the evaluator then reads the cells itself.
    private func columnTotal(col: Int, top: Int, bottom: Int) throws -> (sum: Double, count: Int)? {
        let need = bottom - top + 1
        guard need >= Calculator.minRunRows else { return nil }
        var run = runs[col]?.removeValue(forKey: top) ?? ColumnRun()
        defer {
            if !run.sums.isEmpty || run.errorOffset != nil { runs[col, default: [:]][top] = run }
        }
        if run.sums.count < need, run.errorOffset == nil {
            guard runEntries + (need - run.sums.count) <= Calculator.maxRunEntries else { return nil }
            var sum = run.sums.last ?? 0
            var count = run.counts.last ?? 0
            run.sums.reserveCapacity(need)
            run.counts.reserveCapacity(need)
            let before = run.sums.count
            var row = top + before
            while row <= bottom {
                let v = values[CellRef(row: row, col: col)] ?? .empty
                if case .error(let err) = v {
                    run.errorOffset = row - top
                    run.error = err
                    break
                }
                if case .number(let n) = v {
                    sum += n
                    count += 1
                }
                run.sums.append(sum)
                run.counts.append(count)
                row += 1
            }
            runEntries += run.sums.count - before
        }
        if let e = run.errorOffset, e < need { throw run.error }
        return (run.sums[need - 1], run.counts[need - 1])
    }

    // MARK: Helpers

    /// Adds the cells of `col` whose row (from the sorted `rows`) lies inside `range`.
    private static func addDirty(_ rows: [Int], col: Int, in range: CellRange, to deps: inout Set<CellRef>) {
        var lo = 0, hi = rows.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[mid] < range.top { lo = mid + 1 } else { hi = mid }
        }
        while lo < rows.count, rows[lo] <= range.bottom {
            deps.insert(CellRef(row: rows[lo], col: col))
            lo += 1
        }
    }

    /// Same as `input.count > 1` without counting every character of long text.
    static func isFormula(_ input: String) -> Bool { input.hasPrefix("=") && !input.dropFirst().isEmpty }

    /// Space, tab, newline and other control bytes, or any non-ASCII byte (it may belong to a Unicode space).
    private static func isSpaceOrNonASCII(_ b: UInt8) -> Bool { b <= 32 || b >= 128 }

    static func collect(_ e: Expr, refs: inout Set<CellRef>, ranges: inout [CellRange]) {
        switch e {
        case .ref(let r): refs.insert(r)
        case .range(let r):
            if r.isSingleCell { refs.insert(r.start) } else { ranges.append(r) }
        case .unary(_, let x): collect(x, refs: &refs, ranges: &ranges)
        case .binary(_, let a, let b):
            collect(a, refs: &refs, ranges: &ranges)
            collect(b, refs: &refs, ranges: &ranges)
        case .call(_, let args):
            for a in args { collect(a, refs: &refs, ranges: &ranges) }
        case .number, .text, .bool, .error:
            break
        }
    }

    /// Value of a non-formula input. A leading apostrophe forces text.
    static func constant(_ input: String) -> FormulaValue {
        if input.isEmpty { return .empty }
        if input.hasPrefix("'") { return .text(String(input.dropFirst())) }
        if let n = parseNumber(input) { return .number(n) }
        // Ordinary text: TRUE, FALSE and the error codes are at most 8 UTF-8 bytes even when typed with
        // a letter like "ı" that uppercases to ASCII, so longer text with no space at either end can't be
        // one of them. Skipping the trim + uppercase here is most of the cost of loading 840k cells.
        let utf8 = input.utf8
        if utf8.count > 8, let first = utf8.first, let last = utf8.last,
           !isSpaceOrNonASCII(first), !isSpaceOrNonASCII(last) {
            return .text(input)
        }
        let upper = input.trimmingCharacters(in: .whitespaces).uppercased()
        if upper == "TRUE" { return .bool(true) }
        if upper == "FALSE" { return .bool(false) }
        if let err = FormulaError.allCases.first(where: { $0.rawValue == upper }) { return .error(err) }
        return .text(input)
    }

    /// Plain decimal numbers only ("12", "-3.5", "1e6"). Rejects "inf", "nan" and hex floats.
    static func parseNumber(_ raw: String) -> Double? {
        // Fast path on the UTF-8 bytes, with no Foundation trimming or CharacterSet lookups, unless the
        // text starts or ends with a space (or a non-ASCII byte, which might be a Unicode space).
        let utf8 = raw.utf8
        guard let first = utf8.first, let last = utf8.last else { return nil }
        if !isSpaceOrNonASCII(first) && !isSpaceOrNonASCII(last) {
            var digit = false
            for b in utf8 {
                switch b {
                case 48...57: digit = true
                case 46, 69, 101, 43, 45: break // . E e + -
                default: return nil
                }
            }
            guard digit, let n = Double(raw), n.isFinite else { return nil }
            return n
        }
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, s.unicodeScalars.allSatisfy({ "0123456789.eE+-".unicodeScalars.contains($0) }),
              s.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }),
              let n = Double(s), n.isFinite else { return nil }
        return n
    }
}
