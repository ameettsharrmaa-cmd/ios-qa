import Foundation

/// The file kinds of the Android app (`FileType`). The raw value is the name shown on screen.
enum DocFileType: String, Codable, CaseIterable {
    case docx = "DOCX"
    case doc = "DOC"
    case xlsx = "XLSX"
    case xls = "XLS"
    case pptx = "PPTX"
    case ppt = "PPT"
    case pdf = "PDF"
    case txt = "TXT"
    case unknown = "UNKNOWN"

    var name: String { rawValue }

    /// The kind follows the end of the file name, as in the Android `detectType`.
    static func detect(_ fileName: String) -> DocFileType {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".pdf") { return .pdf }
        if lower.hasSuffix(".docx") { return .docx }
        if lower.hasSuffix(".doc") { return .doc }
        if lower.hasSuffix(".xlsx") { return .xlsx }
        if lower.hasSuffix(".xls") { return .xls }
        if lower.hasSuffix(".pptx") { return .pptx }
        if lower.hasSuffix(".ppt") { return .ppt }
        if lower.hasSuffix(".txt") { return .txt }
        return .unknown
    }
}

extension DocItem {
    /// The kind as shown on screen. Photos have no kind of their own in the stored list.
    var kindName: String {
        fileType == .unknown && PictureLoader.isPicture(fileName) ? "IMG" : fileType.name
    }
}

/// One row of the Android Room table `documents`.
struct DocItem: Codable, Equatable, Identifiable {
    var id: String
    var fileName: String
    var fileType: DocFileType
    /// Bytes.
    var size: Int64
    /// Milliseconds since 1970.
    var lastModified: Int64
    /// Path inside the app's Documents folder, for example `documents/report.docx`.
    var filePath: String
    var cloudId: String?
    var isStarred: Bool = false
    var isSynced: Bool = false
}

struct DocFileMetadata: Equatable {
    let fileName: String
    let fileSize: Int64
    let mimeType: String
    let lastModified: Int64
    var isReadable: Bool = true
}

enum SortOption: String, CaseIterable {
    case recent = "RECENT"
    case name = "NAME"
    case size = "SIZE"

    var name: String { rawValue }
}

enum FileListUiState: Equatable {
    case loading
    case success([DocItem])
    case error(String)
}
