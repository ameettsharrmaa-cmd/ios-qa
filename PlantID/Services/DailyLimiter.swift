import Foundation

/// Counts free identifications per calendar day (UserDefaults; reason CA92.1 in PrivacyInfo).
@MainActor
final class DailyLimiter: ObservableObject {
    @Published private(set) var usedToday = 0

    let limit: Int
    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    private static let dayKey = "limiter.day"
    private static let countKey = "limiter.count"

    init(limit: Int = Config.freeIdentificationsPerDay,
         defaults: UserDefaults = .standard,
         calendar: Calendar = .current,
         now: @escaping () -> Date = { Date() }) {
        self.limit = limit
        self.defaults = defaults
        self.calendar = calendar
        self.now = now
        if LaunchArgs.resetData && defaults === UserDefaults.standard {
            defaults.removeObject(forKey: Self.dayKey)
            defaults.removeObject(forKey: Self.countKey)
        }
        refresh()
    }

    /// Stable key for the current local day, e.g. "2026-12-18".
    nonisolated static func dayStamp(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        let y: Int = c.year ?? 0
        let m: Int = c.month ?? 0
        let d: Int = c.day ?? 0
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    var remaining: Int { max(limit - usedToday, 0) }

    func canIdentify(isPro: Bool) -> Bool { isPro || usedToday < limit }

    /// Re-reads the counter; a new day starts at zero.
    func refresh() {
        let today = Self.dayStamp(now(), calendar: calendar)
        if defaults.string(forKey: Self.dayKey) == today {
            usedToday = defaults.integer(forKey: Self.countKey)
        } else {
            usedToday = 0
        }
    }

    /// Call after a successful identification. Pro users are not counted.
    func recordUse(isPro: Bool) {
        guard !isPro else { return }
        refresh()
        let today = Self.dayStamp(now(), calendar: calendar)
        usedToday += 1
        defaults.set(today, forKey: Self.dayKey)
        defaults.set(usedToday, forKey: Self.countKey)
    }
}
