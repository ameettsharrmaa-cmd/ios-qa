import Foundation

enum EPBookKind: String, Codable {
    case pdf, epub, text, rtf, pasted, welcome

    var label: String {
        switch self {
        case .pdf: return "PDF"
        case .epub: return "EPUB"
        case .text: return "Text"
        case .rtf: return "RTF"
        case .pasted: return "Pasted"
        case .welcome: return "Welcome"
        }
    }
}

/// One listenable part of a book. The text is a UTF-8 file next to the book, paragraphs separated by "\n",
/// so only the chapter being read is ever in memory. `length` is in UTF-16 units, like NSRange.
struct EPChapter: Codable, Equatable {
    var title: String
    var file: String
    var length: Int
}

struct EPPosition: Codable, Equatable {
    var chapter: Int = 0
    var offset: Int = 0
}

struct EPBookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var position: EPPosition
    var snippet: String
    var createdAt = Date()
}

struct EPBook: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var author: String = ""
    var kind: EPBookKind
    /// Language code such as "en", from the file or detected from its text.
    var language: String?
    var addedAt = Date()
    var lastPlayed: Date?
    var isFavorite = false
    var chapters: [EPChapter] = []
    var position = EPPosition()
    var bookmarks: [EPBookmark] = []
    var hasCover = false
    /// Pages of a PDF that are pictures without text and could be read with text recognition.
    var scanPages = 0

    var progress: Double { ReadingProgress.fraction(chapters, position) }
    var isFinished: Bool { ReadingProgress.isFinished(chapters, position) }
    var isStarted: Bool { position != EPPosition() }
    /// A scan with nothing to listen to until its pages have been recognized.
    var needsScan: Bool { chapters.isEmpty && scanPages > 0 }

    var chapterTitle: String {
        chapters.indices.contains(position.chapter) ? chapters[position.chapter].title : ""
    }

    var statusLabel: String {
        if needsScan { return "Scan" }
        return ReadingProgress.label(chapters, position)
    }
}

/// Where the listener is in a book. Pure, unit-tested.
enum ReadingProgress {
    static func total(_ chapters: [EPChapter]) -> Int {
        chapters.reduce(0) { $0 + max($1.length, 0) }
    }

    static func clamp(_ chapters: [EPChapter], _ position: EPPosition) -> EPPosition {
        guard !chapters.isEmpty else { return EPPosition() }
        let chapter = min(max(position.chapter, 0), chapters.count - 1)
        if chapter != position.chapter {
            return EPPosition(chapter: chapter, offset: position.chapter < 0 ? 0 : chapters[chapter].length)
        }
        return EPPosition(chapter: chapter, offset: min(max(position.offset, 0), chapters[chapter].length))
    }

    static func fraction(_ chapters: [EPChapter], _ position: EPPosition) -> Double {
        let all = total(chapters)
        guard all > 0 else { return 0 }
        let p = clamp(chapters, position)
        let before = total(Array(chapters.prefix(p.chapter)))
        return min(1, Double(before + p.offset) / Double(all))
    }

    static func position(_ chapters: [EPChapter], atFraction fraction: Double) -> EPPosition {
        let all = total(chapters)
        guard all > 0 else { return EPPosition() }
        var rest = Int(Double(all) * min(max(fraction, 0), 1))
        for (i, chapter) in chapters.enumerated() {
            if rest < chapter.length || i == chapters.count - 1 {
                return EPPosition(chapter: i, offset: min(rest, chapter.length))
            }
            rest -= chapter.length
        }
        return EPPosition()
    }

    static func end(_ chapters: [EPChapter]) -> EPPosition {
        guard let last = chapters.last else { return EPPosition() }
        return EPPosition(chapter: chapters.count - 1, offset: last.length)
    }

    static func isFinished(_ chapters: [EPChapter], _ position: EPPosition) -> Bool {
        total(chapters) > 0 && clamp(chapters, position) == end(chapters)
    }

    static func label(_ chapters: [EPChapter], _ position: EPPosition) -> String {
        if isFinished(chapters, position) { return "Finished" }
        if position == EPPosition() { return "New" }
        // Never shows 0% once started, or 100% before the end.
        let percent = Int((fraction(chapters, position) * 100).rounded())
        return "\(min(max(percent, 1), 99))%"
    }
}

enum LibraryLogic {
    static let freeLimit = 3
    static let freeMaxSpeed = 1.5

    enum Filter: String, CaseIterable {
        case all = "All", started = "Started", favorites = "Favorites", finished = "Finished"
    }

    /// The welcome text doesn't use up one of the free places.
    static func countedBooks(_ books: [EPBook]) -> Int { books.filter { $0.kind != .welcome }.count }

    static func canAdd(_ books: [EPBook], isPro: Bool) -> Bool { isPro || countedBooks(books) < freeLimit }

    static func visible(_ books: [EPBook], filter: Filter, query: String) -> [EPBook] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return books.filter { book in
            switch filter {
            case .all: break
            case .started: if !book.isStarted || book.isFinished { return false }
            case .favorites: if !book.isFavorite { return false }
            case .finished: if !book.isFinished { return false }
            }
            return q.isEmpty || book.title.localizedStandardContains(q) || book.author.localizedStandardContains(q)
        }
        .sorted { a, b in (a.lastPlayed ?? a.addedAt) > (b.lastPlayed ?? b.addedAt) }
    }

    static func continueBook(_ books: [EPBook]) -> EPBook? {
        books.filter { $0.lastPlayed != nil && !$0.isFinished && !$0.chapters.isEmpty }
            .max { a, b in (a.lastPlayed ?? .distantPast) < (b.lastPlayed ?? .distantPast) }
    }
}

/// Rough listening times. iPhone voices speak around 15 characters a second at normal speed.
enum ListenTime {
    static let charactersPerSecond = 15.0

    static func seconds(characters: Int, speed: Double) -> Double {
        Double(max(characters, 0)) / (charactersPerSecond * max(speed, 0.1))
    }

    static func label(_ seconds: Double) -> String {
        let minutes = Int((seconds / 60).rounded())
        if minutes < 1 { return "under 1 min" }
        if minutes < 60 { return "about \(minutes) min" }
        let hours = minutes / 60
        let rest = minutes % 60
        return rest == 0 ? "about \(hours) h" : "about \(hours) h \(rest) min"
    }
}
