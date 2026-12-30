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

    /// "1 page", "3 pages".
    static func pagesText(_ count: Int) -> String {
        count == 1 ? "1 page" : "\(count) pages"
    }

    /// The date on a document row: "Today, 10:24", "Yesterday", "Dec 25", or "Dec 25, 2025" for another year.
    static func rowDate(millis: Int64, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds: Double = Double(millis) / 1000.0
        let date = Date(timeIntervalSince1970: seconds)
        let formatter = DateFormatter()
        formatter.locale = Locale.current
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let today = calendar.startOfDay(for: now)
        let day = calendar.startOfDay(for: date)
        let apart: Int = calendar.dateComponents([.day], from: day, to: today).day ?? 0
        if apart == 0 {
            formatter.dateFormat = "HH:mm"
            return "Today, " + formatter.string(from: date)
        }
        if apart == 1 { return "Yesterday" }
        let sameYear: Bool = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "MMM d" : "MMM d, yyyy"
        return formatter.string(from: date)
    }

    /// "2 pages · Yesterday": the second line of a document row.
    static func rowMeta(pageCount: Int, createdAt: Int64, now: Date = Date()) -> String {
        pagesText(pageCount) + " · " + rowDate(millis: createdAt, now: now)
    }

    /// "5 files on this iPhone": the line under the Documents title.
    static func filesText(_ count: Int) -> String {
        count == 1 ? "1 file on this iPhone" : "\(count) files on this iPhone"
    }

    /// "2 starred documents": the line under the Favorites title.
    static func starredText(_ count: Int) -> String {
        count == 1 ? "1 starred document" : "\(count) starred documents"
    }

    static func nowMillis() -> Int64 {
        let seconds: Double = Date().timeIntervalSince1970
        return Int64(seconds * 1000.0)
    }
}
