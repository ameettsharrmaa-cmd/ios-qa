import Foundation

/// Where the reader is in a document: a page for PDFs, a paragraph for reader mode.
struct ReadingPosition: Codable, Hashable {
    var index: Int
    var total: Int

    var progress: Double { total > 0 ? min(1, Double(index + 1) / Double(total)) : 0 }
}

struct Bookmark: Identifiable, Codable, Hashable {
    var id: UUID
    var label: String
    var position: ReadingPosition
    var created: Date

    init(id: UUID = UUID(), label: String, position: ReadingPosition, created: Date = Date()) {
        self.id = id
        self.label = label
        self.position = position
        self.created = created
    }
}

struct Folder: Identifiable, Codable, Hashable {
    var id: UUID
    var name: String
    var created: Date

    init(id: UUID = UUID(), name: String, created: Date = Date()) {
        self.id = id
        self.name = name
        self.created = created
    }
}

/// Colour labels, like Finder tags.
enum TagColor: String, Codable, CaseIterable, Identifiable {
    case red, orange, yellow, green, blue, purple, gray

    var id: String { rawValue }
    var name: String { rawValue.capitalized }
    var sortIndex: Int { TagColor.allCases.firstIndex(of: self) ?? 0 }
}

struct DocItem: Identifiable, Codable, Hashable {
    var id: UUID
    /// Path relative to the library's Files folder: "<uuid>/<original name>".
    var fileName: String
    var title: String
    var kind: DocKind
    var size: Int64
    var added: Date
    var lastOpened: Date?
    var isFavorite: Bool
    var folderID: UUID?
    var tags: [TagColor]
    var bookmarks: [Bookmark]
    var position: ReadingPosition?

    init(id: UUID = UUID(), fileName: String, title: String, kind: DocKind, size: Int64 = 0,
         added: Date = Date(), lastOpened: Date? = nil, isFavorite: Bool = false, folderID: UUID? = nil,
         tags: [TagColor] = [], bookmarks: [Bookmark] = [], position: ReadingPosition? = nil) {
        self.id = id
        self.fileName = fileName
        self.title = title
        self.kind = kind
        self.size = size
        self.added = added
        self.lastOpened = lastOpened
        self.isFavorite = isFavorite
        self.folderID = folderID
        self.tags = tags
        self.bookmarks = bookmarks
        self.position = position
    }

    var fileExtension: String { (fileName as NSString).pathExtension.lowercased() }
}

enum LibraryScope: String, CaseIterable, Identifiable {
    case all, recent, favorites
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .recent: return "Recent"
        case .favorites: return "Favorites"
        }
    }
}

enum SortOrder: String, CaseIterable, Identifiable {
    case recent, name, added, size, kind
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: return "Recently Read"
        case .name: return "Name"
        case .added: return "Date Added"
        case .size: return "Size"
        case .kind: return "Type"
        }
    }
    var symbol: String {
        switch self {
        case .recent: return "clock"
        case .name: return "textformat"
        case .added: return "calendar"
        case .size: return "internaldrive"
        case .kind: return "doc.on.doc"
        }
    }
}

/// The file-type tiles on the home screen.
enum FileGroup: String, CaseIterable, Identifiable {
    case pdf, doc, sheet, slides, text, web, image

    var id: String { rawValue }

    /// Short label on the tile.
    var title: String {
        switch self {
        case .pdf: return "PDF"
        case .doc: return "DOC"
        case .sheet: return "XLS"
        case .slides: return "PPT"
        case .text: return "TXT"
        case .web: return "WEB"
        case .image: return "IMG"
        }
    }

    /// Spoken by VoiceOver and used as the list title.
    var name: String {
        switch self {
        case .pdf: return "PDFs"
        case .doc: return "Documents"
        case .sheet: return "Spreadsheets"
        case .slides: return "Presentations"
        case .text: return "Text files"
        case .web: return "Web pages"
        case .image: return "Images"
        }
    }

    var kinds: [DocKind] {
        switch self {
        case .pdf: return [.pdf]
        case .doc: return [.word, .pages]
        case .sheet: return [.spreadsheet, .numbers, .csv]
        case .slides: return [.presentation, .keynote]
        case .text: return [.text, .markdown, .rtf]
        case .web: return [.html]
        case .image: return [.image]
        }
    }

    /// These four always have a tile; the others only when the library has such files.
    var alwaysShown: Bool {
        switch self {
        case .pdf, .doc, .sheet, .slides: return true
        case .text, .web, .image: return false
        }
    }
}

struct FileGroupCount: Identifiable, Equatable {
    let group: FileGroup
    let count: Int
    var id: String { group.rawValue }
}

/// One bookmark together with the document it belongs to.
struct BookmarkEntry: Identifiable, Equatable {
    let item: DocItem
    let mark: Bookmark
    var id: UUID { mark.id }
}

struct LibraryQuery {
    var scope: LibraryScope
    var folderID: UUID?
    var tag: TagColor?
    var search: String
    var sort: SortOrder
    var group: FileGroup?

    init(scope: LibraryScope = .all, folderID: UUID? = nil, tag: TagColor? = nil, search: String = "", sort: SortOrder = .recent,
         group: FileGroup? = nil) {
        self.scope = scope
        self.folderID = folderID
        self.tag = tag
        self.search = search
        self.sort = sort
        self.group = group
    }
}

struct KindUsage: Identifiable, Equatable {
    let kind: DocKind
    let count: Int
    let bytes: Int64
    var id: String { kind.rawValue }
}

/// Pure library logic (filtering, sorting, limits). Unit-tested.
enum LibraryLogic {
    static let freeLimit = 10
    static let recentLimit = 20

    static func canAdd(currentCount: Int, adding: Int = 1, isPro: Bool) -> Bool {
        isPro || currentCount + adding <= freeLimit
    }

    static func matches(_ item: DocItem, search: String) -> Bool {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return item.title.localizedCaseInsensitiveContains(q)
            || item.kind.label.localizedCaseInsensitiveContains(q)
            || item.fileExtension == q.lowercased()
            || item.tags.contains { $0.name.localizedCaseInsensitiveContains(q) }
    }

    static func sorted(_ items: [DocItem], by order: SortOrder) -> [DocItem] {
        items.sorted { a, b in
            switch order {
            case .recent:
                // Files you've read come first (newest read on top), then never-opened files by date added.
                // Using `added` as a stand-in for unread files put a just-imported file above what you read today.
                switch (a.lastOpened, b.lastOpened) {
                case let (x?, y?): if x != y { return x > y }
                case (.some, nil): return true
                case (nil, .some): return false
                case (nil, nil): if a.added != b.added { return a.added > b.added }
                }
            case .name:
                break
            case .added:
                if a.added != b.added { return a.added > b.added }
            case .size:
                if a.size != b.size { return a.size > b.size }
            case .kind:
                if a.kind != b.kind { return a.kind.label < b.kind.label }
            }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }

    static func apply(_ query: LibraryQuery, to items: [DocItem]) -> [DocItem] {
        var result = items
        if let folder = query.folderID { result = result.filter { $0.folderID == folder } }
        if let tag = query.tag { result = result.filter { $0.tags.contains(tag) } }
        if let group = query.group { result = result.filter { group.kinds.contains($0.kind) } }
        switch query.scope {
        case .all: break
        case .favorites: result = result.filter { $0.isFavorite }
        case .recent: result = result.filter { $0.lastOpened != nil }
        }
        result = result.filter { matches($0, search: query.search) }
        if query.scope == .recent {
            return Array(sorted(result, by: .recent).prefix(recentLimit))
        }
        return sorted(result, by: query.sort)
    }

    /// The most recently opened document, shown as the "Continue reading" card.
    static func continueReading(_ items: [DocItem]) -> DocItem? {
        items.filter { $0.lastOpened != nil }.max { ($0.lastOpened ?? .distantPast) < ($1.lastOpened ?? .distantPast) }
    }

    /// The type tiles to show, each with its real file count.
    static func groupCounts(_ items: [DocItem]) -> [FileGroupCount] {
        FileGroup.allCases
            .map { group in
                FileGroupCount(group: group, count: items.filter { group.kinds.contains($0.kind) }.count)
            }
            .filter { $0.group.alwaysShown || $0.count > 0 }
    }

    /// Bookmarks from every document, newest first.
    static func allBookmarks(_ items: [DocItem]) -> [BookmarkEntry] {
        items.flatMap { item in item.bookmarks.map { BookmarkEntry(item: item, mark: $0) } }
            .sorted { a, b in
                a.mark.created != b.mark.created ? a.mark.created > b.mark.created : a.mark.position.index < b.mark.position.index
            }
    }

    static func breakdown(_ items: [DocItem]) -> [KindUsage] {
        var counts: [DocKind: (Int, Int64)] = [:]
        for item in items {
            let current = counts[item.kind] ?? (0, 0)
            counts[item.kind] = (current.0 + 1, current.1 + item.size)
        }
        return counts.map { KindUsage(kind: $0.key, count: $0.value.0, bytes: $0.value.1) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.kind.label < $1.kind.label }
    }
}
