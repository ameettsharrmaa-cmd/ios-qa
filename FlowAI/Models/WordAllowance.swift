import Foundation
import Combine

/// Free plan: 2,000 polished words per calendar week. Pure value type, tested.
struct WordAllowance: Codable, Equatable {
    static let weeklyLimit = 2000

    var weekStart: Date
    var used: Int

    init(weekStart: Date, used: Int = 0) {
        self.weekStart = weekStart
        self.used = used
    }

    static func weekStart(for date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    /// Starts a fresh count when `now` falls in a different week.
    mutating func rollIfNeeded(now: Date, calendar: Calendar) {
        let start = Self.weekStart(for: now, calendar: calendar)
        if start != weekStart {
            weekStart = start
            used = 0
        }
    }

    mutating func record(_ words: Int, now: Date, calendar: Calendar) {
        rollIfNeeded(now: now, calendar: calendar)
        used += max(0, words)
    }

    func usedWords(now: Date, calendar: Calendar) -> Int {
        var copy = self
        copy.rollIfNeeded(now: now, calendar: calendar)
        return copy.used
    }

    func remaining(now: Date, calendar: Calendar) -> Int {
        max(0, Self.weeklyLimit - usedWords(now: now, calendar: calendar))
    }

    func isExhausted(now: Date, calendar: Calendar) -> Bool {
        usedWords(now: now, calendar: calendar) >= Self.weeklyLimit
    }

    func resetDate(now: Date, calendar: Calendar) -> Date {
        let start = Self.weekStart(for: now, calendar: calendar)
        return calendar.date(byAdding: .day, value: 7, to: start) ?? start
    }

    /// Words in a piece of text: runs separated by whitespace that contain a letter or digit.
    static func countWords(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace })
            .filter { part in part.contains(where: { $0.isLetter || $0.isNumber }) }
            .count
    }
}

@MainActor
final class UsageStore: ObservableObject {
    @Published private(set) var allowance: WordAllowance
    static let key = "flow.weeklyUsage"
    private let defaults: UserDefaults
    private let calendar = Calendar.current

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        allowance = Self.load(defaults) ?? WordAllowance(weekStart: WordAllowance.weekStart(for: Date(), calendar: Calendar.current))
        allowance.rollIfNeeded(now: Date(), calendar: calendar)
    }

    var used: Int { allowance.usedWords(now: Date(), calendar: calendar) }
    var remaining: Int { allowance.remaining(now: Date(), calendar: calendar) }
    var isExhausted: Bool { allowance.isExhausted(now: Date(), calendar: calendar) }
    var resetDate: Date { allowance.resetDate(now: Date(), calendar: calendar) }
    var fraction: Double { min(1, Double(used) / Double(WordAllowance.weeklyLimit)) }

    func record(_ words: Int) {
        allowance.record(words, now: Date(), calendar: calendar)
        Self.save(allowance, defaults)
    }

    nonisolated static func load(_ defaults: UserDefaults) -> WordAllowance? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(WordAllowance.self, from: data)
    }

    nonisolated static func save(_ a: WordAllowance, _ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(a) { defaults.set(data, forKey: key) }
    }

    /// QA helper for `-limitReached`.
    nonisolated static func seedUsed(_ words: Int, defaults: UserDefaults = .standard) {
        let a = WordAllowance(weekStart: WordAllowance.weekStart(for: Date(), calendar: Calendar.current), used: words)
        save(a, defaults)
    }
}
