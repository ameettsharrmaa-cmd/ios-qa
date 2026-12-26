import Foundation

/// Formats the app can handle. Drives icon, colour and reader selection.
enum DocFormat: String, CaseIterable {
    case pdf = "PDF"
    case docx = "DOCX"
    case xlsx = "XLSX"
    case pptx = "PPTX"
    case txt = "TXT"
    case unknown = "UNKNOWN"

    var extensions: [String] {
        switch self {
        case .pdf: return ["pdf"]
        case .docx: return ["docx", "doc"]
        case .xlsx: return ["xlsx", "xls"]
        case .pptx: return ["pptx", "ppt"]
        case .txt: return ["txt", "log", "csv", "md"]
        case .unknown: return []
        }
    }

    var mime: [String] {
        switch self {
        case .pdf: return ["application/pdf"]
        case .docx: return ["application/vnd.openxmlformats-officedocument.wordprocessingml.document", "application/msword"]
        case .xlsx: return ["application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", "application/vnd.ms-excel"]
        case .pptx: return ["application/vnd.openxmlformats-officedocument.presentationml.presentation", "application/vnd.ms-powerpoint"]
        case .txt: return ["text/plain", "text/csv"]
        case .unknown: return []
        }
    }

    static func fromName(_ name: String) -> DocFormat {
        let ext = (name as NSString).pathExtension.lowercased()
        if ext.isEmpty { return .unknown }
        return DocFormat.allCases.first { $0.extensions.contains(ext) } ?? .unknown
    }

    static func fromMime(_ mime: String?) -> DocFormat {
        guard let mime else { return .unknown }
        return DocFormat.allCases.first { $0.mime.contains(mime) } ?? .unknown
    }

    /// The office formats that have an editor.
    var isEditable: Bool { self == .docx || self == .xlsx || self == .pptx }
}

/// Reflowable content for text formats (DOCX, TXT).
struct DocumentContent: Equatable {
    let blocks: [DocBlock]
}

enum DocBlock: Equatable {
    /// A paragraph or heading. `level` 0 = body, 1...4 = headings.
    case paragraph(text: String, level: Int, bold: Bool, italic: Bool)
    case listItem(text: String, ordered: Bool)
    case table(rows: [[String]])
}

/// One cell: `value` is the displayed text; `formula` is set for formula cells.
struct SheetCell: Equatable {
    let value: String
    let formula: String?

    init(_ value: String, formula: String? = nil) {
        self.value = value
        self.formula = formula
    }
}

struct SheetContent: Equatable {
    let name: String
    /// Row-major; rows may be ragged (shorter where trailing cells are blank).
    let rows: [[SheetCell]]
    let maxCols: Int
    /// True if the sheet was larger than the viewer cap and was cut.
    let truncated: Bool
}

struct WorkbookContent: Equatable {
    let sheets: [SheetContent]
}

struct SlideContent: Equatable {
    let index: Int
    let title: String
    let body: [String]
}

struct SlidesContent: Equatable {
    let slides: [SlideContent]
}

/// Metadata about the file that is open.
struct OpenedDoc: Equatable {
    let url: URL
    let displayName: String
    let format: DocFormat
    let pageCount: Int
}

/// One entry in the recent-files history. `path` is relative to the app's Documents folder.
struct RecentFile: Identifiable, Equatable {
    let path: String
    let name: String
    let format: DocFormat
    let lastOpened: Int64

    var id: String { path }
    var url: URL { AppPaths.url(forRelative: path) }
}

/// A document found in the app's folders.
struct DeviceFile: Identifiable, Equatable {
    let url: URL
    let name: String
    let format: DocFormat
    let size: Int64
    let modified: Int64

    var id: String { url.path }
}

/// One page that contains the query, with a context snippet and match count.
struct SearchHit: Identifiable, Equatable {
    let page: Int
    let snippet: String
    let count: Int

    var id: Int { page }
}

enum Clock {
    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}
