import Foundation

/// Free plan: a fixed number of conversions per calendar day, counted in UserDefaults.
/// Pro users are never limited. Pure logic with injectable storage, calendar and clock — tested.
final class UsageLimiter: ObservableObject {
    static let freeDailyLimit = 3
    static let dayKey = "usage.day"
    static let countKey = "usage.count"

    @Published private(set) var usedToday = 0
    let limit: Int

    private let defaults: UserDefaults
    private let calendar: Calendar
    private let now: () -> Date

    init(defaults: UserDefaults = .standard,
         calendar: Calendar = .current,
         limit: Int = UsageLimiter.freeDailyLimit,
         now: @escaping () -> Date = { Date() },
         arguments: [String] = ProcessInfo.processInfo.arguments) {
        self.defaults = defaults
        self.calendar = calendar
        self.limit = limit
        self.now = now
        if arguments.contains("-resetData") { reset() }
        #if DEBUG
        // UI-test switch: start with today's allowance used up.
        if arguments.contains("-exhaustFreeLimit") {
            defaults.set(dayStamp(), forKey: Self.dayKey)
            defaults.set(limit, forKey: Self.countKey)
        }
        #endif
        refresh()
    }

    /// "yyyy-MM-dd" of the given moment in the limiter's calendar.
    static func dayStamp(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func dayStamp() -> String { Self.dayStamp(now(), calendar: calendar) }

    /// Conversions recorded today (0 when the stored day is not today).
    private func storedCount() -> Int {
        guard defaults.string(forKey: Self.dayKey) == dayStamp() else { return 0 }
        return max(0, defaults.integer(forKey: Self.countKey))
    }

    /// Re-reads storage; call when the app returns to the foreground so a new day resets the counter.
    func refresh() {
        let count = storedCount()
        if usedToday != count { usedToday = count }
    }

    /// Remaining free conversions today, or nil when unlimited (Pro).
    func remaining(isPro: Bool) -> Int? {
        if isPro { return nil }
        return max(0, limit - storedCount())
    }

    func canConvert(isPro: Bool, count: Int = 1) -> Bool {
        guard let left = remaining(isPro: isPro) else { return true }
        return left >= max(1, count)
    }

    /// Records finished conversions. No-op for Pro.
    func record(isPro: Bool, count: Int = 1) {
        guard !isPro, count > 0 else { return }
        let total = storedCount() + count
        defaults.set(dayStamp(), forKey: Self.dayKey)
        defaults.set(total, forKey: Self.countKey)
        usedToday = total
    }

    func reset() {
        defaults.removeObject(forKey: Self.dayKey)
        defaults.removeObject(forKey: Self.countKey)
        usedToday = 0
    }
}
