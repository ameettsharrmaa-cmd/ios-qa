import Foundation

/// Free tier: N messages per local calendar day. Pure logic over UserDefaults, tested.
struct DailyLimiter {
    static let freeDailyLimit = 10
    static let countKey = "chatai.daily.count"
    static let dayKey = "chatai.daily.day"

    let defaults: UserDefaults
    let calendar: Calendar
    let limit: Int

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current, limit: Int = DailyLimiter.freeDailyLimit) {
        self.defaults = defaults
        self.calendar = calendar
        self.limit = limit
    }

    private func dayStamp(_ now: Date) -> Double {
        calendar.startOfDay(for: now).timeIntervalSince1970
    }

    func used(now: Date = Date()) -> Int {
        guard defaults.object(forKey: Self.dayKey) != nil else { return 0 }
        guard defaults.double(forKey: Self.dayKey) == dayStamp(now) else { return 0 }
        return defaults.integer(forKey: Self.countKey)
    }

    func remaining(now: Date = Date()) -> Int {
        max(limit - used(now: now), 0)
    }

    func canSend(isPro: Bool, now: Date = Date()) -> Bool {
        isPro || remaining(now: now) > 0
    }

    /// Counts one message for free users. Pro messages are not counted.
    func record(isPro: Bool, now: Date = Date()) {
        guard !isPro else { return }
        let next: Int = used(now: now) + 1
        defaults.set(dayStamp(now), forKey: Self.dayKey)
        defaults.set(next, forKey: Self.countKey)
    }

    func reset() {
        defaults.removeObject(forKey: Self.dayKey)
        defaults.removeObject(forKey: Self.countKey)
    }
}

/// Observable wrapper the UI uses.
@MainActor
final class UsageMeter: ObservableObject {
    @Published private(set) var remaining: Int
    private let limiter: DailyLimiter

    init(limiter: DailyLimiter = DailyLimiter(), arguments: [String] = ProcessInfo.processInfo.arguments) {
        if arguments.contains("-resetData") { limiter.reset() }
        #if DEBUG
        // UI-test switch: start with today's free messages used up.
        if arguments.contains("-exhaustFreeMessages") {
            limiter.reset()
            for _ in 0..<limiter.limit { limiter.record(isPro: false) }
        }
        #endif
        self.limiter = limiter
        remaining = limiter.remaining()
    }

    var limit: Int { limiter.limit }

    func canSend(isPro: Bool) -> Bool {
        refresh()
        return limiter.canSend(isPro: isPro)
    }

    func record(isPro: Bool) {
        limiter.record(isPro: isPro)
        refresh()
    }

    func refresh() {
        remaining = limiter.remaining()
    }
}
