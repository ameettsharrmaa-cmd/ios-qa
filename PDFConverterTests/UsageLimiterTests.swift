import XCTest
@testable import PDFConverter

final class UsageLimiterTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!
    private var calendar: Calendar!
    private var clock = Date()

    override func setUp() {
        super.setUp()
        suite = "usage-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        // 2026-03-10 09:00 New York
        clock = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 9))!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func makeLimiter(limit: Int = 3) -> UsageLimiter {
        UsageLimiter(defaults: defaults, calendar: calendar, limit: limit, now: { [unowned self] in self.clock }, arguments: [])
    }

    func testFreshInstallHasFullAllowance() {
        let l = makeLimiter()
        XCTAssertEqual(l.remaining(isPro: false), 3)
        XCTAssertEqual(l.usedToday, 0)
        XCTAssertTrue(l.canConvert(isPro: false))
        XCTAssertEqual(UsageLimiter.freeDailyLimit, 3)
    }

    func testThreeConversionsThenBlocked() {
        let l = makeLimiter()
        for expected in [2, 1, 0] {
            XCTAssertTrue(l.canConvert(isPro: false))
            l.record(isPro: false)
            XCTAssertEqual(l.remaining(isPro: false), expected)
        }
        XCTAssertEqual(l.usedToday, 3)
        XCTAssertFalse(l.canConvert(isPro: false))
        // Recording past the limit never makes "remaining" negative.
        l.record(isPro: false)
        XCTAssertEqual(l.remaining(isPro: false), 0)
    }

    func testProIsUnlimitedAndNotCounted() {
        let l = makeLimiter()
        for _ in 0..<10 { l.record(isPro: true) }
        XCTAssertNil(l.remaining(isPro: true))
        XCTAssertTrue(l.canConvert(isPro: true, count: 50))
        XCTAssertEqual(l.remaining(isPro: false), 3, "Pro conversions must not use the free allowance")
    }

    func testBatchNeedsEnoughAllowance() {
        let l = makeLimiter()
        l.record(isPro: false, count: 2)
        XCTAssertTrue(l.canConvert(isPro: false, count: 1))
        XCTAssertFalse(l.canConvert(isPro: false, count: 2))
        XCTAssertTrue(l.canConvert(isPro: false, count: 0), "count is treated as at least 1")
    }

    func testResetsOnNextCalendarDay() {
        let l = makeLimiter()
        l.record(isPro: false, count: 3)
        XCTAssertFalse(l.canConvert(isPro: false))

        clock = calendar.date(from: DateComponents(year: 2026, month: 3, day: 10, hour: 23, minute: 59))!
        XCTAssertFalse(l.canConvert(isPro: false), "still the same day")

        clock = calendar.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 0, minute: 1))!
        XCTAssertEqual(l.remaining(isPro: false), 3)
        l.refresh()
        XCTAssertEqual(l.usedToday, 0)
        l.record(isPro: false)
        XCTAssertEqual(l.remaining(isPro: false), 2)
    }

    func testDayBoundaryFollowsTheCalendarTimeZone() {
        let l = makeLimiter()
        l.record(isPro: false, count: 3)
        // 03:30 UTC on the 11th is still 23:30 on the 10th in New York (EDT).
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        clock = utc.date(from: DateComponents(year: 2026, month: 3, day: 11, hour: 3, minute: 30))!
        XCTAssertEqual(l.remaining(isPro: false), 0)
    }

    func testPersistsAcrossInstances() {
        makeLimiter().record(isPro: false, count: 2)
        let again = makeLimiter()
        XCTAssertEqual(again.usedToday, 2)
        XCTAssertEqual(again.remaining(isPro: false), 1)
    }

    func testResetAndResetDataArgument() {
        let l = makeLimiter()
        l.record(isPro: false, count: 3)
        l.reset()
        XCTAssertEqual(l.remaining(isPro: false), 3)

        l.record(isPro: false, count: 3)
        let wiped = UsageLimiter(defaults: defaults, calendar: calendar, now: { [unowned self] in self.clock }, arguments: ["-resetData"])
        XCTAssertEqual(wiped.remaining(isPro: false), 3)
    }

    func testCorruptStoredValuesAreSafe() {
        defaults.set(UsageLimiter.dayStamp(clock, calendar: calendar), forKey: UsageLimiter.dayKey)
        defaults.set(-5, forKey: UsageLimiter.countKey)
        XCTAssertEqual(makeLimiter().remaining(isPro: false), 3)

        defaults.set("not-a-date", forKey: UsageLimiter.dayKey)
        defaults.set(99, forKey: UsageLimiter.countKey)
        XCTAssertEqual(makeLimiter().remaining(isPro: false), 3, "a stale day means a fresh allowance")
    }

    func testDayStampFormat() {
        XCTAssertEqual(UsageLimiter.dayStamp(clock, calendar: calendar), "2026-03-10")
    }
}
