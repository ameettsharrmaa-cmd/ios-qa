import CoreGraphics
import Foundation

/// A cell as Excel shows it.
struct GridCell: Equatable {
    var text: String
    var isNumber = false
}

/// One sheet with every cell in its own column and row, for the grid on screen.
/// (`XlsxSheet` keeps the rules of the Android reader for text and conversions: it leaves empty cells out.)
struct SheetGrid: Equatable {
    struct Row: Equatable {
        /// The row number of the sheet, counted from 1.
        var number: Int
        /// Column index -> cell. Empty cells are not listed.
        var cells: [Int: GridCell]
    }

    var name: String
    var rows: [Row]
    var columns: Int
    /// Width of every column at 100%.
    var widths: [CGFloat]
    /// True when the sheet has more rows or columns than are shown.
    var isCut = false
}

enum SheetGridReader {
    static let maxRows = 5000
    static let maxColumns = 100
    /// A longer run of empty rows is left out; the row numbers show the jump.
    static let maxGap = 200

    static func read(url: URL) -> [SheetGrid] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return read(data: data)
    }

    /// The visible sheets. A file that cannot be read gives none.
    static func read(data: Data) -> [SheetGrid] {
        if XlsReader.isOldOffice(data) { return XlsReader.read(data) }
        guard let entries = try? ZipReader.entries(data),
              let workbookData = entries["xl/workbook.xml"],
              let workbook = XMLTree.parse(workbookData),
              let sheetList = workbook.child("sheets") else { return [] }
        let targets = XlsxParser.relationTargets(entries["xl/_rels/workbook.xml.rels"], folder: "xl/")
        let shared: [String] = XlsxParser.sharedStrings(entries["xl/sharedStrings.xml"])
        let formats = Formats(entries["xl/styles.xml"])
        let flag: String = workbook.child("workbookPr")?.attrs["date1904"]?.lowercased() ?? ""
        let date1904: Bool = flag == "1" || flag == "true"
        var out: [SheetGrid] = []
        var index = 0
        for node in sheetList.all("sheet") {
            index += 1
            let state: String = node.attrs["state"] ?? "visible"
            if state != "visible" { continue }
            let path: String = targets[node.relationId ?? ""] ?? "xl/worksheets/sheet\(index).xml"
            // A chart sheet has no cells.
            guard let sheetData = entries[path], let root = XMLTree.parse(sheetData), root.name == "worksheet" else { continue }
            out.append(sheet(root, name: node.attrs["name"] ?? "Sheet\(index)", shared: shared, formats: formats, date1904: date1904))
        }
        return out
    }

    private static func sheet(_ root: XNode, name: String, shared: [String], formats: Formats, date1904: Bool) -> SheetGrid {
        var filled: [SheetGrid.Row] = []
        var isCut = false
        var nextNumber = 1
        for row in root.child("sheetData")?.all("row") ?? [] {
            let number: Int = Int(row.attrs["r"] ?? "") ?? nextNumber
            var cells: [Int: GridCell] = [:]
            var nextColumn = 0
            for node in row.all("c") {
                let column: Int = columnIndex(node.attrs["r"]) ?? nextColumn
                nextColumn = column + 1
                let made: GridCell = cell(node, shared: shared, formats: formats, date1904: date1904)
                if made.text.isEmpty { continue }
                if column >= maxColumns { isCut = true; continue }
                cells[column] = made
            }
            // Rows that only carry a style are empty rows.
            if cells.isEmpty { nextNumber = max(nextNumber, number); continue }
            filled.append(SheetGrid.Row(number: number, cells: cells))
            nextNumber = number + 1
            if filled.count > maxRows { break }
        }
        return grid(name: name, filled: filled, isCut: isCut)
    }

    /// The grid from the rows that hold something, in their order: adds the empty rows between them and the widths.
    static func grid(name: String, filled: [SheetGrid.Row], isCut wasCut: Bool) -> SheetGrid {
        var rows: [SheetGrid.Row] = []
        var columns = 0
        var longest: [Int: Int] = [:]
        var isCut: Bool = wasCut
        for row in filled {
            if rows.count >= maxRows { isCut = true; break }
            let last: Int = rows.last?.number ?? 0
            let gap: Int = row.number - last - 1
            if gap > 0 && gap <= maxGap && rows.count + gap < maxRows {
                for empty in (last + 1)..<row.number { rows.append(SheetGrid.Row(number: empty, cells: [:])) }
            }
            rows.append(row)
            columns = max(columns, (row.cells.keys.max() ?? -1) + 1)
            for (column, cell) in row.cells {
                let lineLength: Int = cell.text.components(separatedBy: "\n").map { $0.count }.max() ?? 0
                longest[column] = max(longest[column] ?? 0, lineLength)
            }
        }
        var widths: [CGFloat] = []
        for column in 0..<columns {
            let wanted: CGFloat = CGFloat(longest[column] ?? 0) * 7.5 + 18
            widths.append(min(max(wanted, 60), 240))
        }
        return SheetGrid(name: name, rows: rows, columns: columns, widths: widths, isCut: isCut)
    }

    private static func cell(_ node: XNode, shared: [String], formats: Formats, date1904: Bool) -> GridCell {
        let raw: String = (node.child("v")?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        switch node.attrs["t"] ?? "n" {
        case "s":
            guard let index = Int(raw), index >= 0, index < shared.count else { return GridCell(text: "") }
            return GridCell(text: shared[index])
        case "inlineStr":
            return GridCell(text: node.child("is")?.collectText(of: "t", skipping: "rPh") ?? "")
        case "str":
            return GridCell(text: node.child("v")?.text ?? "")
        case "b":
            if raw.isEmpty { return GridCell(text: "") }
            return GridCell(text: raw == "1" ? "TRUE" : "FALSE")
        case "e", "d":
            return GridCell(text: raw)
        default:
            guard let number = Double(raw) else { return GridCell(text: raw) }
            let format = formats.format(Int(node.attrs["s"] ?? "") ?? 0)
            var shown: Double = number
            // The other calendar of old Mac files starts 1462 days later.
            if date1904, CellNumberFormat.isDate(format.code ?? CellNumberFormat.builtIn[format.id] ?? "General") { shown += 1462 }
            return GridCell(text: CellNumberFormat.format(shown, formatID: format.id, code: format.code), isNumber: true)
        }
    }

    /// "BC12" -> 54; nil without a column letter.
    static func columnIndex(_ reference: String?) -> Int? {
        var column = 0
        for scalar in (reference ?? "").uppercased().unicodeScalars {
            guard scalar.value >= 65, scalar.value <= 90, column < 100_000 else { break }
            column = column * 26 + Int(scalar.value) - 64
        }
        return column == 0 ? nil : column - 1
    }

    /// 0 -> A, 25 -> Z, 26 -> AA.
    static func columnName(_ index: Int) -> String {
        var rest = index
        var name = ""
        while rest >= 0 {
            name = String(UnicodeScalar(UInt8(65 + rest % 26))) + name
            rest = rest / 26 - 1
        }
        return name
    }

    /// The number format of every cell style.
    private struct Formats {
        private var list: [(id: Int, code: String?)] = []

        init(_ data: Data?) {
            guard let data, let root = XMLTree.parse(data) else { return }
            var custom: [Int: String] = [:]
            for format in root.child("numFmts")?.all("numFmt") ?? [] {
                if let id = Int(format.attrs["numFmtId"] ?? ""), let code = format.attrs["formatCode"] { custom[id] = code }
            }
            for style in root.child("cellXfs")?.all("xf") ?? [] {
                let id: Int = Int(style.attrs["numFmtId"] ?? "") ?? 0
                list.append((id: id, code: custom[id]))
            }
        }

        func format(_ index: Int) -> (id: Int, code: String?) {
            index >= 0 && index < list.count ? list[index] : (id: 0, code: nil)
        }
    }
}
