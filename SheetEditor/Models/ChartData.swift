import Foundation

struct ChartPoint: Identifiable, Hashable {
    let id: Int
    let category: String
    let categoryIndex: Int
    let series: String
    let seriesIndex: Int
    let value: Double
}

/// Turns a selected range into chart series.
///
/// - A first column holding text becomes the category labels.
/// - A first row with text over the value columns becomes the series names.
/// - A single data row with several value columns charts one value per column.
struct ChartData: Equatable {
    let points: [ChartPoint]
    let seriesNames: [String]
    let categories: [String]

    var isMultiSeries: Bool { seriesNames.count > 1 }

    /// Points of the first series, for pie charts. Negative values are left out.
    var pieSlices: [ChartPoint] { points.filter { $0.seriesIndex == 0 && $0.value > 0 } }

    static func make(range: CellRange, value: (CellRef) -> FormulaValue, text: (CellRef) -> String) -> ChartData? {
        func isText(_ r: Int, _ c: Int) -> Bool {
            if case .text(let s) = value(CellRef(row: r, col: c)) { return !s.isEmpty }
            return false
        }
        func number(_ r: Int, _ c: Int) -> Double? { value(CellRef(row: r, col: c)).number }

        let rows = Array(range.top...range.bottom)
        let hasLabelColumn = range.colCount >= 2 && rows.contains { isText($0, range.left) }
        let valueCols = hasLabelColumn ? Array((range.left + 1)...range.right) : Array(range.left...range.right)
        let hasHeader = rows.count >= 2
            && valueCols.allSatisfy { number(range.top, $0) == nil }
            && valueCols.contains { isText(range.top, $0) }
        let dataRows = hasHeader ? Array(rows.dropFirst()) : rows
        guard !dataRows.isEmpty, !valueCols.isEmpty else { return nil }

        func columnName(_ c: Int) -> String {
            hasHeader && isText(range.top, c) ? text(CellRef(row: range.top, col: c)) : "Column \(CellRef.columnName(c))"
        }

        var points: [ChartPoint] = []
        var seriesNames: [String] = []
        var categories: [String] = []

        if dataRows.count == 1 && valueCols.count > 1 {
            // One row of numbers: each column is a category.
            let r = dataRows[0]
            let name = hasLabelColumn ? text(CellRef(row: r, col: range.left)) : "Values"
            seriesNames = [name]
            for (i, c) in valueCols.enumerated() {
                let cat = columnName(c)
                categories.append(cat)
                if let v = number(r, c) {
                    points.append(ChartPoint(id: points.count, category: cat, categoryIndex: i, series: name, seriesIndex: 0, value: v))
                }
            }
        } else {
            categories = dataRows.map { hasLabelColumn ? text(CellRef(row: $0, col: range.left)) : String($0 + 1) }
            for c in valueCols {
                let name = columnName(c)
                var any = false
                for (i, r) in dataRows.enumerated() {
                    guard let v = number(r, c) else { continue }
                    any = true
                    points.append(ChartPoint(id: points.count, category: categories[i], categoryIndex: i,
                                             series: name, seriesIndex: seriesNames.count, value: v))
                }
                if any { seriesNames.append(name) }
            }
        }
        guard !points.isEmpty else { return nil }
        return ChartData(points: points, seriesNames: seriesNames, categories: categories)
    }
}
