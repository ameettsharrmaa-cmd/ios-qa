import Foundation

/// Values of a few cells of a big sheet without calculating all of it: only the cells they read,
/// directly or through other formulas, are loaded into the calculator.
enum PartialCalculator {
    /// Looking up more cells than this costs about as much as the full calculation, so that is done instead.
    static let maxLookups = 300_000

    static func calculator(for wanted: [CellRef], in sheet: Sheet) -> Calculator {
        guard let needed = precedents(of: wanted, in: sheet) else { return Calculator(sheet: sheet) }
        var inputs: [CellRef: String] = [:]
        var saved: [CellRef: String] = [:]
        for ref in needed {
            guard let cell = sheet.cells[ref] else { continue }
            inputs[ref] = cell.input
            if let value = cell.cached { saved[ref] = value }
        }
        return Calculator(inputs, cached: saved)
    }

    /// `wanted` plus every non-empty cell its formulas depend on. Nil when that takes too many lookups.
    static func precedents(of wanted: [CellRef], in sheet: Sheet) -> Set<CellRef>? {
        var found = Set<CellRef>()
        var seenRanges = Set<CellRange>()
        var stack = wanted
        var lookups = 0
        while let ref = stack.popLast() {
            guard !found.contains(ref), let cell = sheet.cells[ref], !cell.input.isEmpty else { continue }
            found.insert(ref)
            guard Calculator.isFormula(cell.input),
                  let expr = try? FormulaParser.parse(String(cell.input.dropFirst())) else { continue }
            var refs = Set<CellRef>()
            var ranges: [CellRange] = []
            Calculator.collect(expr, refs: &refs, ranges: &ranges)
            stack.append(contentsOf: refs)
            for range in ranges where !seenRanges.contains(range) {
                seenRanges.insert(range)
                // Whole-column ranges cover far more addresses than there are cells.
                let scanAll = range.cellCount > sheet.cells.count
                lookups += scanAll ? sheet.cells.count : range.cellCount
                if lookups > maxLookups { return nil }
                if scanAll {
                    for key in sheet.cells.keys where range.contains(key) { stack.append(key) }
                } else {
                    for row in range.top...range.bottom {
                        for col in range.left...range.right { stack.append(CellRef(row: row, col: col)) }
                    }
                }
            }
        }
        return found
    }
}
