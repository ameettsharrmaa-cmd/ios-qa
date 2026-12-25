import Foundation

/// One cell of a thumbnail grid, as displayed.
struct PreviewCell: Codable, Hashable {
    enum Side: String, Codable { case left, center, right }

    var text = ""
    var bold = false
    /// "RRGGBB" hex the user chose, nil = default.
    var textColor: String?
    var fillColor: String?
    var side: Side = .left
    var isError = false
}

/// The top-left corner of a sheet, small enough to keep in memory and on disk for every spreadsheet.
struct GridPreview: Codable, Hashable {
    static let rowCount = 8
    static let columnCount = 5
    private static let maxTextLength = 28

    var rows: [[PreviewCell]]
    var widths: [Double]

    static var corner: CellRange { CellRange(top: 0, left: 0, bottom: rowCount - 1, right: columnCount - 1) }

    static let blank = GridPreview(rows: Array(repeating: Array(repeating: PreviewCell(), count: columnCount), count: rowCount),
                                   widths: Array(repeating: Sheet.defaultColWidth, count: columnCount))

    static func make(sheet: Sheet, value: (CellRef) -> FormulaValue) -> GridPreview {
        var rows: [[PreviewCell]] = []
        for r in 0..<rowCount {
            var line: [PreviewCell] = []
            for c in 0..<columnCount {
                let ref = CellRef(row: r, col: c)
                line.append(cell(sheet.cells[ref], value: value(ref)))
            }
            rows.append(line)
        }
        return GridPreview(rows: rows, widths: (0..<columnCount).map { sheet.width(of: $0) })
    }

    /// Calculates only what the corner shows.
    static func make(sheet: Sheet) -> GridPreview {
        let refs = corner.cells
        guard refs.contains(where: { sheet.cells[$0]?.isFormula == true }) else {
            return make(sheet: sheet) { Calculator.constant(sheet.input($0)) }
        }
        let calc = PartialCalculator.calculator(for: refs, in: sheet)
        return make(sheet: sheet) { calc.value(at: $0) }
    }

    private static func cell(_ cell: Cell?, value: FormulaValue) -> PreviewCell {
        guard let cell else { return PreviewCell() }
        var out = PreviewCell()
        out.text = String(CellFormatter.display(value, style: cell.style).prefix(maxTextLength))
        out.bold = cell.style.bold
        out.textColor = cell.style.textColor
        out.fillColor = cell.style.fillColor
        if case .error = value { out.isError = true }
        switch cell.style.alignment {
        case .left: out.side = .left
        case .center: out.side = .center
        case .right: out.side = .right
        case .auto:
            switch value {
            case .number: out.side = .right
            case .bool, .error: out.side = .center
            case .text, .empty: out.side = .left
            }
        }
        return out
    }
}

/// The first column of plain numbers near the top of a sheet, for thumbnail charts.
struct ChartPreview: Codable, Hashable {
    /// Column header, or "Column B".
    var title: String
    var labels: [String]
    var values: [Double]
    /// Labels, header and number columns: what the chart screen opens with.
    var range: CellRange

    private static let maxRow = 40
    private static let maxCol = 8
    private static let maxBars = 12

    private struct Run {
        var col: Int
        var top: Int
        var values: [Double]
        var bottom: Int { top + values.count - 1 }
    }

    /// Nil when no column has at least three numbers in a row that are worth drawing.
    static func make(sheet: Sheet) -> ChartPreview? {
        var best: Run?
        // Column A usually holds labels or row numbers, so it is only used when nothing else fits.
        for col in Array(1..<maxCol) + [0] {
            if col == 0, best != nil { break }
            guard let run = longestRun(sheet, col: col) else { continue }
            if let b = best, !isBetter(run, than: b, sheet) { continue }
            best = run
        }
        guard let run = best else { return nil }

        let labelCol = stride(from: run.col - 1, through: 0, by: -1).first { text(sheet, run.top, $0) != nil }
        let header = run.top > 0 ? text(sheet, run.top - 1, run.col) : nil
        let labels: [String] = (0..<run.values.count).map { i in
            labelCol.flatMap { text(sheet, run.top + i, $0) } ?? "\(run.top + i + 1)"
        }
        // Neighbouring number columns over the same rows belong to the same chart.
        var right = run.col
        while right + 1 < maxCol, coversSameRows(sheet, run, col: right + 1) { right += 1 }

        return ChartPreview(title: header ?? "Column \(CellRef.columnName(run.col))",
                            labels: labels, values: run.values,
                            range: CellRange(top: header == nil ? run.top : run.top - 1, left: labelCol ?? run.col,
                                             bottom: run.bottom, right: right))
    }

    private static func isBetter(_ a: Run, than b: Run, _ sheet: Sheet) -> Bool {
        if a.values.count != b.values.count { return a.values.count > b.values.count }
        return format(sheet, a) == .currency && format(sheet, b) != .currency
    }

    private static func format(_ sheet: Sheet, _ run: Run) -> NumberFormat {
        sheet.style(CellRef(row: run.top, col: run.col)).format
    }

    /// Longest stretch of typed, non-negative numbers that share one number format. Formulas end it,
    /// so totals under the numbers are left out.
    private static func longestRun(_ sheet: Sheet, col: Int) -> Run? {
        var best: Run?
        var current: Run?
        func close() {
            if let c = current, c.values.count > (best?.values.count ?? 0) { best = c }
            current = nil
        }
        for row in 0..<maxRow {
            guard let n = number(sheet, row, col) else { close(); continue }
            if let c = current, format(sheet, c) != sheet.style(CellRef(row: row, col: col)).format { close() }
            if current == nil { current = Run(col: col, top: row, values: []) }
            current?.values.append(n)
            if (current?.values.count ?? 0) == maxBars { close() }
        }
        close()
        // Two or fewer different values (done / not done flags) make an empty-looking chart.
        guard let run = best, run.values.count >= 3, Set(run.values).count >= 3 else { return nil }
        return run
    }

    private static func coversSameRows(_ sheet: Sheet, _ run: Run, col: Int) -> Bool {
        let same = (run.top...run.bottom).allSatisfy { row in
            number(sheet, row, col) != nil && sheet.style(CellRef(row: row, col: col)).format == format(sheet, run)
        }
        return same
    }

    private static func number(_ sheet: Sheet, _ row: Int, _ col: Int) -> Double? {
        guard let cell = sheet.cells[CellRef(row: row, col: col)], !cell.isFormula, ![.date, .time, .dateTime].contains(cell.style.format),
              let n = Calculator.constant(cell.input).number, n >= 0 else { return nil }
        return n
    }

    private static func text(_ sheet: Sheet, _ row: Int, _ col: Int) -> String? {
        guard let cell = sheet.cells[CellRef(row: row, col: col)], !cell.isFormula,
              case .text(let s) = Calculator.constant(cell.input), !s.isEmpty else { return nil }
        return String(s.prefix(24))
    }
}
