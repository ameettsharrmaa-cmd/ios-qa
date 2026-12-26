import Foundation

struct XlsxContent: Equatable {
    var sheets: [XlsxSheet]
}

struct XlsxSheet: Equatable {
    var name: String
    var headers: [String]
    var rows: [[String]]
    var columnCount: Int
    var rowCount: Int
}

/// Reads a .xlsx the way the Android app does with Apache POI (`core/util/XlsxParser.kt`):
/// every sheet, the first stored row as headers, the other rows below; only stored cells, in file order
/// (an empty gap between two cells is not filled). A file that cannot be read gives no sheets.
enum XlsxParser {
    static func parse(url: URL) -> XlsxContent {
        guard let data = try? Data(contentsOf: url) else { return XlsxContent(sheets: []) }
        return parse(data: data)
    }

    static func parse(data: Data) -> XlsxContent {
        guard let entries = try? ZipReader.entries(data),
              let workbookData = entries["xl/workbook.xml"],
              let workbook = XMLTree.parse(workbookData),
              let sheetList = workbook.child("sheets") else {
            return XlsxContent(sheets: [])
        }
        let targets = relationTargets(entries["xl/_rels/workbook.xml.rels"], folder: "xl/")
        let shared = sharedStrings(entries["xl/sharedStrings.xml"])
        let styles = StyleTable(entries["xl/styles.xml"])
        let date1904 = isOn(workbook.child("workbookPr")?.attrs["date1904"])
        var sheets: [XlsxSheet] = []
        var index = 0
        for sheetNode in sheetList.all("sheet") {
            index += 1
            let name = sheetNode.attrs["name"] ?? "Sheet\(index)"
            let path = targets[sheetNode.relationId ?? ""] ?? "xl/worksheets/sheet\(index).xml"
            guard let sheetData = entries[path], let root = XMLTree.parse(sheetData) else {
                // POI fails on a broken workbook; the Android app then shows nothing at all.
                return XlsxContent(sheets: [])
            }
            sheets.append(sheet(name: name, root: root, shared: shared, styles: styles, date1904: date1904))
        }
        return XlsxContent(sheets: sheets)
    }

    private static func sheet(name: String, root: XNode, shared: [String], styles: StyleTable, date1904: Bool) -> XlsxSheet {
        var headers: [String] = []
        var rows: [[String]] = []
        var maxColumns = 0
        var rowIndex = 0
        for row in root.child("sheetData")?.all("row") ?? [] {
            var cells: [String] = []
            for cell in row.all("c") {
                cells.append(cellText(cell, shared: shared, styles: styles, date1904: date1904))
            }
            maxColumns = max(maxColumns, cells.count)
            if rowIndex == 0 { headers = cells } else { rows.append(cells) }
            rowIndex += 1
        }
        return XlsxSheet(name: name, headers: headers, rows: rows, columnCount: maxColumns, rowCount: rows.count)
    }

    /// One cell as text, following the `when (cell.cellType)` of the Android parser.
    static func cellText(_ cell: XNode, shared: [String], styles: StyleTable, date1904: Bool) -> String {
        let type = cell.attrs["t"] ?? "n"
        let value = cell.child("v")?.text
        let isFormula = cell.child("f") != nil
        if isFormula {
            switch type {
            case "str", "inlineStr":
                return value ?? ""
            case "s":
                return sharedString(value, shared)
            case "n":
                // A formula with a number: POI refuses to give it as text, the app then prints the number as a Double.
                return JavaNumber.doubleString(Double(value ?? "") ?? 0)
            default:
                return ""
            }
        }
        switch type {
        case "s":
            return sharedString(value, shared)
        case "inlineStr":
            return cell.child("is")?.collectText(of: "t", skipping: "rPh") ?? ""
        case "str":
            return value ?? ""
        case "b":
            return value == "1" ? "true" : "false"
        case "n":
            guard let value, let number = Double(value) else { return "" }
            let styleIndex = Int(cell.attrs["s"] ?? "") ?? 0
            if number >= 0, styles.isDate(styleIndex) {
                return javaDateString(serial: number, date1904: date1904)
            }
            return JavaNumber.cellString(number)
        default:
            return ""
        }
    }

    private static func sharedString(_ value: String?, _ shared: [String]) -> String {
        guard let value, let index = Int(value), index >= 0, index < shared.count else { return "" }
        return shared[index]
    }

    private static func isOn(_ value: String?) -> Bool {
        guard let value = value?.lowercased() else { return false }
        return value == "1" || value == "true" || value == "on"
    }

    // MARK: Parts of the package

    /// Relationship id -> path inside the zip.
    static func relationTargets(_ data: Data?, folder: String) -> [String: String] {
        guard let data, let root = XMLTree.parse(data) else { return [:] }
        var out: [String: String] = [:]
        for relation in root.all("Relationship") {
            guard let id = relation.attrs["Id"], let target = relation.attrs["Target"] else { continue }
            if target.hasPrefix("/") {
                out[id] = String(target.dropFirst())
            } else {
                out[id] = folder + target
            }
        }
        return out
    }

    private static func sharedStrings(_ data: Data?) -> [String] {
        guard let data, let root = XMLTree.parse(data) else { return [] }
        return root.all("si").map { $0.collectText(of: "t", skipping: "rPh") }
    }

    /// Which cell styles show a number as a date (POI `DateUtil.isCellDateFormatted`).
    struct StyleTable {
        private var formatIds: [Int] = []
        private var customFormats: [Int: String] = [:]

        init(_ data: Data?) {
            guard let data, let root = XMLTree.parse(data) else { return }
            for format in root.child("numFmts")?.all("numFmt") ?? [] {
                if let id = Int(format.attrs["numFmtId"] ?? ""), let code = format.attrs["formatCode"] {
                    customFormats[id] = code
                }
            }
            for style in root.child("cellXfs")?.all("xf") ?? [] {
                formatIds.append(Int(style.attrs["numFmtId"] ?? "") ?? 0)
            }
        }

        func isDate(_ styleIndex: Int) -> Bool {
            guard styleIndex >= 0, styleIndex < formatIds.count else { return false }
            let id = formatIds[styleIndex]
            if (id >= 14 && id <= 22) || (id >= 45 && id <= 47) { return true }
            guard let code = customFormats[id] else { return false }
            return StyleTable.isDateFormat(code)
        }

        /// A format is a date when, outside quotes and brackets, it has day, month, year, hour or second letters.
        static func isDateFormat(_ code: String) -> Bool {
            if code.lowercased() == "general" { return false }
            var inQuotes = false
            var inBrackets = false
            var escaped = false
            for character in code.lowercased() {
                if escaped { escaped = false; continue }
                if character == "\\" { escaped = true; continue }
                if character == "\"" { inQuotes.toggle(); continue }
                if inQuotes { continue }
                if character == "[" { inBrackets = true; continue }
                if character == "]" { inBrackets = false; continue }
                if inBrackets { continue }
                if character == "d" || character == "m" || character == "y" || character == "h" || character == "s" {
                    return true
                }
            }
            return false
        }
    }

    // MARK: Dates

    /// An Excel day number as Java's `Date.toString()` prints it, for example "Sat Mar 14 00:00:00 GMT 2026".
    static func javaDateString(serial: Double, date1904: Bool, timeZone: TimeZone = .current) -> String {
        let wholeDays = Int(serial.rounded(.down))
        let fraction: Double = serial - Double(wholeDays)
        let seconds = Int((fraction * 86_400).rounded())
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var parts = DateComponents()
        if date1904 {
            parts.year = 1904
            parts.day = wholeDays + 1
        } else {
            parts.year = 1900
            // Excel counts 29 February 1900, a day that never was.
            parts.day = wholeDays < 61 ? wholeDays : wholeDays - 1
        }
        parts.month = 1
        parts.hour = 0
        parts.minute = 0
        parts.second = seconds
        guard let date = calendar.date(from: parts) else { return "" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE MMM dd HH:mm:ss zzz yyyy"
        return formatter.string(from: date)
    }
}
