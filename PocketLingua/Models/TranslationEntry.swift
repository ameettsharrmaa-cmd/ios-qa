import Foundation

enum EntryKind: String, Codable {
    case text, voice, photo, conversation, phrase

    var icon: String {
        switch self {
        case .text: return "character.cursor.ibeam"
        case .voice: return "mic.fill"
        case .photo: return "camera.fill"
        case .conversation: return "bubble.left.and.bubble.right.fill"
        case .phrase: return "text.book.closed.fill"
        }
    }

    var label: String {
        switch self {
        case .text: return "Text"
        case .voice: return "Voice"
        case .photo: return "Photo"
        case .conversation: return "Conversation"
        case .phrase: return "Phrase"
        }
    }
}

struct TranslationEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var createdAt = Date()
    var kind: EntryKind
    var sourceID: String
    var targetID: String
    var sourceText: String
    var targetText: String
    var isFavorite = false
}

enum FreePlan {
    static let dailyTranslations = 15
    static let historyLimit = 20
    static let dailyMixes = 10
}

/// "2026-3-9" in the user's calendar day.
enum DayStamp {
    static func string(_ date: Date, _ calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let year = c.year ?? 0
        let month = c.month ?? 0
        let day = c.day ?? 0
        return "\(year)-\(month)-\(day)"
    }
}

/// Counts free uses per calendar day (UserDefaults, reason CA92.1 in PrivacyInfo.xcprivacy).
struct DailyQuota {
    let limit: Int
    private let dayKey: String
    private let countKey: String
    private let defaults: UserDefaults
    private let calendar: Calendar

    init(name: String = "translate", limit: Int = FreePlan.dailyTranslations,
         defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.limit = limit
        dayKey = "quotaDay-" + name
        countKey = "quotaCount-" + name
        self.defaults = defaults
        self.calendar = calendar
    }

    private func dayStamp(_ date: Date) -> String { DayStamp.string(date, calendar) }

    func used(on date: Date = Date()) -> Int {
        guard defaults.string(forKey: dayKey) == dayStamp(date) else { return 0 }
        return defaults.integer(forKey: countKey)
    }

    func remaining(on date: Date = Date()) -> Int { max(0, limit - used(on: date)) }

    func record(on date: Date = Date()) {
        let next = used(on: date) + 1
        defaults.set(dayStamp(date), forKey: dayKey)
        defaults.set(next, forKey: countKey)
    }

    func reset() {
        defaults.removeObject(forKey: dayKey)
        defaults.removeObject(forKey: countKey)
    }
}

/// Speech recognition can restart its text after a pause. This keeps the earlier sentences.
struct TranscriptJoiner {
    private var committed = ""
    private var live = ""

    var text: String {
        if committed.isEmpty { return live }
        return live.isEmpty ? committed : committed + " " + live
    }

    mutating func update(_ newText: String, endsUtterance: Bool) {
        let clean = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        // Some versions send the whole text again instead of only the new part.
        if !committed.isEmpty && clean.hasPrefix(committed) { committed = "" }
        live = clean
        if endsUtterance {
            committed = text
            live = ""
        }
    }
}
