import Foundation

/// Free users can delete a limited number of items per day; Pro is unlimited.
/// Stored in UserDefaults (declared in PrivacyInfo.xcprivacy, reason CA92.1).
struct FreeQuota {
    static let dailyLimit = 15

    private let defaults: UserDefaults
    private let now: () -> Date
    private let calendar: Calendar

    init(defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init, calendar: Calendar = .current) {
        self.defaults = defaults
        self.now = now
        self.calendar = calendar
    }

    private var dayKey: String {
        let c = calendar.dateComponents([.year, .month, .day], from: now())
        return "freeDeletes-\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    var usedToday: Int { defaults.integer(forKey: dayKey) }
    var remainingToday: Int { max(0, Self.dailyLimit - usedToday) }

    /// True if `count` more deletes fit in today's free allowance.
    func allows(_ count: Int) -> Bool { count <= remainingToday }

    func record(_ count: Int) {
        defaults.set(usedToday + count, forKey: dayKey)
    }
}
