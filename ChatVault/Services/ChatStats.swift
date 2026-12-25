import Foundation

struct CVCount: Identifiable, Hashable {
    let name: String
    let count: Int
    var id: String { name }
}

struct CVBucket: Identifiable, Hashable {
    let index: Int
    let label: String
    let count: Int
    var id: Int { index }
}

enum CVActivityUnit: Equatable {
    case day, month, year

    var component: Calendar.Component {
        switch self {
        case .day: return .day
        case .month: return .month
        case .year: return .year
        }
    }
}

struct CVActivityPoint: Identifiable, Hashable {
    let date: Date
    let count: Int
    var id: Date { date }
}

/// Messages over the life of the chat, with quiet periods kept as zeros.
struct CVActivity: Equatable {
    var unit: CVActivityUnit
    var points: [CVActivityPoint]
}

struct CVChatStats: Equatable {
    var totalMessages: Int
    var perPerson: [CVCount]
    /// 24 buckets, hour 0…23.
    var byHour: [Int]
    /// 7 buckets, index 0 = Sunday (Calendar weekday 1).
    var byWeekday: [Int]
    var topWords: [CVCount]
    var topEmojis: [CVCount]
    var firstDate: Date?
    var lastDate: Date?
    var mediaCount: Int
    var activeDays: Int
    var busiestDay: Date?
    var busiestDayCount: Int
    var activity: CVActivity

    var busiestHour: Int? {
        guard let m = byHour.max(), m > 0 else { return nil }
        return byHour.firstIndex(of: m)
    }

    var busiestWeekday: Int? {
        guard let m = byWeekday.max(), m > 0 else { return nil }
        return byWeekday.firstIndex(of: m)
    }
}

/// Pure statistics over a chat's messages. System messages are not counted.
enum ChatStatsEngine {

    static let stopWords: Set<String> = [
        "the", "and", "for", "are", "but", "not", "you", "all", "any", "can", "had", "her", "was", "one", "our",
        "out", "has", "him", "his", "how", "its", "may", "new", "now", "old", "see", "two", "who", "did", "get",
        "got", "let", "say", "she", "too", "use", "yes", "yeah", "yep", "nope", "okay", "that", "this", "with",
        "have", "from", "they", "will", "would", "there", "their", "what", "about", "which", "when", "make",
        "like", "just", "know", "take", "into", "your", "some", "could", "them", "than", "then", "look", "only",
        "come", "over", "also", "back", "after", "well", "even", "want", "because", "these", "give", "most",
        "were", "been", "being", "does", "doing", "here", "where", "why", "very", "much", "more", "such", "should",
        "shall", "might", "must", "each", "other", "those", "through", "while", "before", "again", "off",
        "own", "same", "both", "few", "nor", "once", "until", "upon", "ours", "yours", "mine", "myself",
        "yourself", "himself", "herself", "itself", "themselves", "i'm", "it's", "don't", "can't", "won't",
        "didn't", "isn't", "aren't", "wasn't", "i'll", "i've", "i'd", "you're", "you'll", "you've", "that's",
        "there's", "what's", "let's", "he's", "she's", "we're", "they're", "doesn't", "haven't", "wouldn't",
        "couldn't", "shouldn't", "gonna", "wanna", "really", "still", "think", "going", "good", "sure",
        "omitted", "image", "media", "attached", "https", "http", "www", "com", "message", "deleted", "edited",
    ]

    static func compute(_ messages: [CVMessage], calendar: Calendar = .current,
                        wordLimit: Int = 20, emojiLimit: Int = 12) -> CVChatStats {
        var perPerson: [String: Int] = [:]
        var byHour = Array(repeating: 0, count: 24)
        var byWeekday = Array(repeating: 0, count: 7)
        var words: [String: Int] = [:]
        var emojis: [String: Int] = [:]
        var days: [Date: Int] = [:]
        var media = 0
        var total = 0
        var first: Date?
        var last: Date?

        for m in messages {
            guard let sender = m.sender else { continue }
            total += 1
            perPerson[sender, default: 0] += 1
            let hour = calendar.component(.hour, from: m.date)
            if hour >= 0 && hour < 24 { byHour[hour] += 1 }
            let weekday = calendar.component(.weekday, from: m.date)
            if weekday >= 1 && weekday <= 7 { byWeekday[weekday - 1] += 1 }
            let day = calendar.startOfDay(for: m.date)
            days[day, default: 0] += 1
            if first == nil || m.date < (first ?? m.date) { first = m.date }
            if last == nil || m.date > (last ?? m.date) { last = m.date }
            if m.attachment != nil { media += 1 }

            for word in tokens(m.text) { words[word, default: 0] += 1 }
            for e in emojiList(in: m.text) { emojis[e, default: 0] += 1 }
        }

        var busiest: Date?
        var busiestCount = 0
        for (day, count) in days {
            if count > busiestCount || (count == busiestCount && busiest.map({ day < $0 }) == true) {
                busiest = day
                busiestCount = count
            }
        }

        return CVChatStats(totalMessages: total,
                           perPerson: ranked(perPerson, limit: Int.max),
                           byHour: byHour,
                           byWeekday: byWeekday,
                           topWords: ranked(words, limit: wordLimit),
                           topEmojis: ranked(emojis, limit: emojiLimit),
                           firstDate: first,
                           lastDate: last,
                           mediaCount: media,
                           activeDays: days.count,
                           busiestDay: busiest,
                           busiestDayCount: busiestCount,
                           activity: activity(days: days, calendar: calendar))
    }

    /// Groups day counts by day, month or year, depending on how long the chat ran.
    static func activity(days: [Date: Int], calendar: Calendar = .current) -> CVActivity {
        guard let first = days.keys.min(), let last = days.keys.max() else { return CVActivity(unit: .day, points: []) }
        let span: Int = calendar.dateComponents([.day], from: first, to: last).day ?? 0
        let unit: CVActivityUnit = span <= 45 ? .day : (span <= 4_400 ? .month : .year)
        func start(_ date: Date) -> Date { calendar.dateInterval(of: unit.component, for: date)?.start ?? date }

        var totals: [Date: Int] = [:]
        for (day, count) in days { totals[start(day), default: 0] += count }

        var points: [CVActivityPoint] = []
        var cursor = start(first)
        let end = start(last)
        while cursor <= end && points.count < 400 {
            points.append(CVActivityPoint(date: cursor, count: totals[cursor] ?? 0))
            guard let next = calendar.date(byAdding: unit.component, value: 1, to: cursor) else { break }
            let following = start(next)
            if following <= cursor { break }
            cursor = following
        }
        return CVActivity(unit: unit, points: points)
    }

    /// Sorted by count (high first), then name, so results are stable.
    static func ranked(_ counts: [String: Int], limit: Int) -> [CVCount] {
        let sorted = counts.map { CVCount(name: $0.key, count: $0.value) }.sorted { lhs, rhs in
            if lhs.count != rhs.count { return lhs.count > rhs.count }
            return lhs.name < rhs.name
        }
        return Array(sorted.prefix(limit))
    }

    /// Lower-cased words of 3+ letters, without links, numbers and stop words.
    static func tokens(_ text: String) -> [String] {
        var out: [String] = []
        for chunk in text.split(whereSeparator: { $0.isWhitespace }) {
            let lower = chunk.lowercased()
            if lower.contains("://") || lower.hasPrefix("www.") || lower.hasPrefix("<attached") { continue }
            let pieces = lower.split(whereSeparator: { !($0.isLetter || $0 == "'" || $0 == "\u{2019}") })
            for piece in pieces {
                let word = piece.replacingOccurrences(of: "\u{2019}", with: "'")
                    .trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                if word.count < 3 || stopWords.contains(word) { continue }
                out.append(word)
            }
        }
        return out
    }

    static func isEmoji(_ c: Character) -> Bool {
        let scalars = c.unicodeScalars
        guard let firstScalar = scalars.first else { return false }
        if firstScalar.properties.isEmojiPresentation { return true }
        // Text-default symbols (❤, ☺, digits for keycaps) count only with a variation selector or ZWJ sequence.
        return firstScalar.properties.isEmoji && scalars.count > 1
    }

    static func emojiList(in text: String) -> [String] {
        text.filter(isEmoji).map { String($0) }
    }

    static func weekdayLabel(_ index: Int, calendar: Calendar = .current) -> String {
        let symbols = calendar.shortWeekdaySymbols
        guard index >= 0 && index < symbols.count else { return "" }
        return symbols[index]
    }

    static func hourLabel(_ hour: Int) -> String {
        if hour == 0 { return "12a" }
        if hour < 12 { return "\(hour)a" }
        if hour == 12 { return "12p" }
        return "\(hour - 12)p"
    }
}

/// Search inside one chat and across chats. Case- and diacritic-insensitive.
enum ChatSearch {
    static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    static func normalizedQuery(_ q: String) -> String {
        q.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func matches(_ message: CVMessage, query: String) -> Bool {
        let q = normalizedQuery(query)
        guard !q.isEmpty else { return false }
        if message.text.range(of: q, options: options) != nil { return true }
        if let name = message.attachment?.fileName, name.range(of: q, options: options) != nil { return true }
        return false
    }

    /// Ids of matching messages, in chat order.
    static func matchIDs(in messages: [CVMessage], query: String) -> [Int] {
        let q = normalizedQuery(query)
        guard !q.isEmpty else { return [] }
        return messages.filter { matches($0, query: q) }.map(\.id)
    }

    /// Every occurrence of the query in the text.
    static func ranges(of query: String, in text: String) -> [Range<String.Index>] {
        let q = normalizedQuery(query)
        guard !q.isEmpty else { return [] }
        var result: [Range<String.Index>] = []
        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let r = text.range(of: q, options: options, range: searchStart..<text.endIndex) {
            result.append(r)
            searchStart = r.upperBound > r.lowerBound ? r.upperBound : text.index(after: r.lowerBound)
        }
        return result
    }

    /// Splits text into (segment, isMatch) runs for highlighting.
    static func segments(of text: String, query: String) -> [(text: String, isMatch: Bool)] {
        let found = ranges(of: query, in: text)
        guard !found.isEmpty else { return [(text, false)] }
        var out: [(text: String, isMatch: Bool)] = []
        var cursor = text.startIndex
        for r in found {
            if cursor < r.lowerBound { out.append((String(text[cursor..<r.lowerBound]), false)) }
            out.append((String(text[r]), true))
            cursor = r.upperBound
        }
        if cursor < text.endIndex { out.append((String(text[cursor...]), false)) }
        return out
    }

    static func hits(in chats: [(meta: CVChatMeta, messages: [CVMessage])], query: String, limit: Int = 60) -> [CVSearchHit] {
        let q = normalizedQuery(query)
        guard q.count >= 2 else { return [] }
        var out: [CVSearchHit] = []
        for chat in chats {
            for m in chat.messages where matches(m, query: q) {
                out.append(CVSearchHit(chatID: chat.meta.id, chatTitle: chat.meta.title, message: m))
                if out.count >= limit { return out }
            }
        }
        return out
    }
}
