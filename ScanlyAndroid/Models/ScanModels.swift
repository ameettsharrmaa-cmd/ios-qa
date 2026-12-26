import Foundation

/// A row of the `docs` table.
struct ScanDoc: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var name: String
    var createdAt: Int64
    var favorite: Bool = false

    enum CodingKeys: String, CodingKey {
        case id
        case name
        case createdAt = "created_at"
        case favorite
    }
}

/// A row of the `pages` table. `filePath` is relative to the app's Documents folder.
struct ScanPage: Codable, Equatable, Identifiable {
    var id: Int64 = 0
    var docId: Int64
    var filePath: String
    var position: Int
    var updatedAt: Int64

    enum CodingKeys: String, CodingKey {
        case id
        case docId = "doc_id"
        case filePath = "file_path"
        case position
        case updatedAt = "updated_at"
    }
}

/// Doc row plus derived values for the library grid.
struct DocWithMeta: Equatable, Identifiable {
    let doc: ScanDoc
    let pageCount: Int
    let previewPath: String?

    var id: Int64 { doc.id }
}

enum ScanFormat {
    /// "Scan Jul 5, 14:30": the name of a new document.
    static func newDocName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMM d, HH:mm"
        return "Scan " + formatter.string(from: date)
    }

    /// "Jul 5, 2026": the date on a document card.
    static func cardDate(millis: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.dateFormat = "MMM d, yyyy"
        let seconds: Double = Double(millis) / 1000.0
        return formatter.string(from: Date(timeIntervalSince1970: seconds))
    }

    static func nowMillis() -> Int64 {
        let seconds: Double = Date().timeIntervalSince1970
        return Int64(seconds * 1000.0)
    }
}
