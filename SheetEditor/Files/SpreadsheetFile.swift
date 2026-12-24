import Foundation
import UniformTypeIdentifiers

/// Detects and opens the file formats the app accepts.
enum SpreadsheetFile {
    enum Kind: Equatable {
        case xlsx
        /// Legacy binary Excel (BIFF): shown read-only with Quick Look.
        case xls
        case csv
    }

    enum OpenError: Error, LocalizedError {
        case unknownFormat
        case unreadableText
        case passwordProtected

        var errorDescription: String? {
            switch self {
            case .unknownFormat: return "This file type isn't supported. Open .xlsx, .xls or .csv files."
            case .unreadableText: return "The text in this CSV file couldn't be read."
            case .passwordProtected:
                return "This file is protected with a password. Remove the password in Excel, then open the file again."
            }
        }
    }

    static var importTypes: [UTType] {
        var types: [UTType] = [.commaSeparatedText, .tabSeparatedText, .spreadsheet]
        for id in ["org.openxmlformats.spreadsheetml.sheet", "com.microsoft.excel.xls"] {
            if let t = UTType(id) { types.append(t) }
        }
        if let t = UTType(filenameExtension: "xlsx"), !types.contains(t) { types.append(t) }
        return types
    }

    /// Sniffs the content first (ZIP or OLE2 signature) and falls back to the extension.
    static func kind(of data: Data, fileExtension: String) -> Kind? {
        let head = [UInt8](data.prefix(8))
        if head.starts(with: [0x50, 0x4B, 0x03, 0x04]) { return .xlsx }
        if head.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) { return .xls }
        switch fileExtension.lowercased() {
        case "csv", "tsv", "txt": return .csv
        case "xls": return .xls
        default: return nil
        }
    }

    /// Excel wraps workbooks saved with a password in the container of the old .xls format.
    static func isPasswordProtected(_ data: Data) -> Bool {
        guard let mark = "EncryptedPackage".data(using: .utf16LittleEndian) else { return false }
        return data.range(of: mark) != nil
    }

    static func decodeText(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(3))
        if bytes.starts(with: [0xFF, 0xFE]) || bytes.starts(with: [0xFE, 0xFF]) {
            return String(data: data, encoding: .utf16)
        }
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .windowsCP1252)
            ?? String(data: data, encoding: .isoLatin1)
    }

    /// Opens .xlsx or .csv data as an editable workbook.
    static func workbook(from data: Data, kind: Kind, name: String) throws -> Workbook {
        var leftOut = Set<LeftOut>()
        return try workbook(from: data, kind: kind, name: name, leftOut: &leftOut)
    }

    /// `leftOut` gets what the file holds that this app doesn't keep.
    static func workbook(from data: Data, kind: Kind, name: String, leftOut: inout Set<LeftOut>) throws -> Workbook {
        switch kind {
        case .xlsx:
            return try XLSXReader.read(data, name: name, leftOut: &leftOut)
        case .csv:
            guard let text = decodeText(data) else { throw OpenError.unreadableText }
            let rows = CSV.parse(text, keepBlankLines: true)
            if rows.count > Sheet.maxRowCount { leftOut.insert(.rows) }
            if rows.contains(where: { $0.count > Sheet.maxColCount }) { leftOut.insert(.columns) }
            return Workbook(name: name, sheets: [CSV.sheet(from: rows, name: "Sheet1")])
        case .xls:
            throw OpenError.unknownFormat
        }
    }
}
