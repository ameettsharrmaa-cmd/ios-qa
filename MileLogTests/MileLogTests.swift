import XCTest
@testable import MileLog

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "America/New_York")!
    return c
}()

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
}

final class MileageRatesTests: XCTestCase {
    func testMidYear2026Change() {
        XCTAssertEqual(MileageRates.rate(.business, on: day(2026, 6, 30), calendar: cal), 0.725)
        XCTAssertEqual(MileageRates.rate(.business, on: day(2026, 7, 1), calendar: cal), 0.76)
        XCTAssertEqual(MileageRates.rate(.medical, on: day(2026, 6, 30), calendar: cal), 0.205)
        XCTAssertEqual(MileageRates.rate(.medical, on: day(2026, 12, 31), calendar: cal), 0.235)
        XCTAssertEqual(MileageRates.rate(.charity, on: day(2026, 8, 1), calendar: cal), 0.14)
    }

    func testUnknownYearsReturnNilInsteadOfGuessing() {
        XCTAssertNil(MileageRates.rate(.business, on: day(2024, 12, 31), calendar: cal))
        XCTAssertNil(MileageRates.rate(.business, on: day(2027, 1, 1), calendar: cal))
        XCTAssertEqual(MileageRates.rate(.personal, on: day(2027, 1, 1), calendar: cal), 0)
    }

    func testSummaryUsesEachTripsOwnRate() {
        let trips = [
            Trip(date: day(2026, 6, 1), purpose: .business, miles: 100),
            Trip(date: day(2026, 7, 1), purpose: .business, miles: 50, roundTrip: true),
            Trip(date: day(2026, 7, 2), purpose: .personal, miles: 30),
            Trip(date: day(2025, 7, 2), purpose: .business, miles: 999),
        ]
        let s = YearSummary(trips: trips, year: 2026, calendar: cal)
        XCTAssertEqual(s.value, 72.5 + 76, accuracy: 0.001)
        XCTAssertEqual(s.miles[.business], 200)
        XCTAssertEqual(s.miles[.personal], 30)
        XCTAssertEqual(s.tripsWithoutRate, 0)
        let next = YearSummary(trips: [Trip(date: day(2027, 1, 5), miles: 10)], year: 2027, calendar: cal)
        XCTAssertEqual(next.tripsWithoutRate, 1)
        XCTAssertEqual(next.value, 0)
    }
}

final class MonthTotalsTests: XCTestCase {
    private let trips = [
        Trip(date: day(2026, 6, 30), purpose: .business, miles: 100),
        Trip(date: day(2026, 7, 1), purpose: .business, miles: 50, roundTrip: true),
        Trip(date: day(2026, 7, 20), purpose: .personal, miles: 30),
        Trip(date: day(2025, 7, 2), purpose: .business, miles: 999),
        Trip(date: day(2027, 1, 5), purpose: .business, miles: 10),
    ]

    func testYearHasTwelveMonthsAndMatchesTheSummary() {
        let months = MonthTotals.year(2026, trips: trips, calendar: cal)
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months[5].miles, 100)
        XCTAssertEqual(months[5].value, 72.5, accuracy: 0.001)
        XCTAssertEqual(months[6].miles, 130)
        XCTAssertEqual(months[6].value, 76, accuracy: 0.001)
        XCTAssertEqual(months[6].trips, 2)
        XCTAssertEqual(months[0].miles, 0)
        let total = months.reduce(0.0) { $0 + $1.value }
        XCTAssertEqual(total, YearSummary(trips: trips, year: 2026, calendar: cal).value, accuracy: 0.001)
    }

    func testRecentMonthsCrossTheYearEnd() {
        let months = MonthTotals.recent(6, now: day(2027, 1, 31), trips: trips, calendar: cal)
        XCTAssertEqual(months.map { cal.component(.month, from: $0.start) }, [8, 9, 10, 11, 12, 1])
        XCTAssertEqual(months.last?.miles, 10)
        XCTAssertEqual(months.last?.tripsWithoutRate, 1, "no published rate, so no guessed value")
        XCTAssertEqual(months.last?.value, 0)
        XCTAssertEqual(MonthTotals.month(of: day(2026, 7, 15), trips: trips, calendar: cal).miles, 130)
    }

    func testGroupingIsNewestFirst() {
        let groups = TripMonth.group(trips, calendar: cal)
        XCTAssertEqual(groups.map { cal.component(.year, from: $0.start) }, [2027, 2026, 2026, 2025])
        XCTAssertEqual(groups[1].trips.map(\.miles), [30, 50])
        XCTAssertEqual(groups[1].miles, 130)
    }
}

final class CSVExportTests: XCTestCase {
    func testRowsAreSortedAndEscaped() {
        let csv = CSVExport.make([
            Trip(date: day(2026, 7, 2), from: "Office, \"HQ\"", to: "=SUM(A1)", miles: 10, notes: "x"),
            Trip(date: day(2026, 1, 2), purpose: .medical, from: "Home", to: "Clinic", miles: 5, roundTrip: true),
        ], calendar: cal)
        let rows = csv.components(separatedBy: "\r\n")
        XCTAssertEqual(rows[0], "Date,Purpose,From,To,Round trip,Miles,Rate,Value,Notes")
        XCTAssertEqual(rows[1], "2026-01-02,Medical,\"Home\",\"Clinic\",Yes,10.00,0.205,2.05,\"\"")
        XCTAssertEqual(rows[2], "2026-07-02,Business,\"Office, \"\"HQ\"\"\",\"'=SUM(A1)\",No,10.00,0.760,7.60,\"x\"")
    }

    func testNoRateLeavesCellsEmpty() {
        let csv = CSVExport.make([Trip(date: day(2027, 2, 1), miles: 3)], calendar: cal)
        XCTAssertTrue(csv.contains("No,3.00,,,"), csv)
    }
}

final class DistanceMeterTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func p(_ lat: Double, _ seconds: Double, accuracy: Double = 5) -> DistanceMeter.Point {
        DistanceMeter.Point(lat: lat, lon: -97, accuracy: accuracy, time: t0.addingTimeInterval(seconds))
    }

    func testStraightDrive() {
        var m = DistanceMeter()
        // 0.001° latitude is about 111.2 m; one step every 5 s is ~50 mph.
        for i in 0...100 { m.add(p(30 + Double(i) * 0.001, Double(i) * 5)) }
        XCTAssertEqual(m.miles, 6.909, accuracy: 0.01)
    }

    func testParkedJitterAddsNothing() {
        var m = DistanceMeter()
        for i in 0..<200 { m.add(p(30 + (i % 2 == 0 ? 0 : 0.00005), Double(i))) }
        XCTAssertEqual(m.miles, 0)
    }

    func testSlowTrafficStillAddsUp() {
        var m = DistanceMeter()
        // ~5.6 m per step: each is under the 15 m gate, but together they are ~556 m.
        for i in 0...100 { m.add(p(30 + Double(i) * 0.00005, Double(i) * 3)) }
        XCTAssertGreaterThan(m.meters, 530)
    }

    func testGlitchesAndBadAccuracyAreIgnored() {
        var m = DistanceMeter()
        m.add(p(30, 0))
        m.add(p(31, 1))                    // 111 km in a second
        m.add(p(30.5, 2, accuracy: 500))   // unusable accuracy
        m.add(p(30.001, 5))
        XCTAssertEqual(m.meters, 111.2, accuracy: 1)
    }
}

@MainActor
final class TripStoreTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("trips-\(UUID().uuidString).json")
    }

    func testSaveEditDeletePersist() {
        let url = tempURL()
        let store = TripStore(fileURL: url)
        var t = Trip(miles: 5)
        store.save(t)
        t.miles = 7
        store.save(t)
        XCTAssertEqual(TripStore(fileURL: url).trips.map(\.miles), [7])
        store.delete(t)
        XCTAssertTrue(TripStore(fileURL: url).trips.isEmpty)
        XCTAssertFalse(store.saveFailed)
    }

    func testFreeMonthlyLimit() {
        let store = TripStore(fileURL: tempURL())
        for _ in 0..<TripStore.freeTripsPerMonth { store.save(Trip(miles: 1)) }
        XCTAssertFalse(store.canAdd(isPro: false))
        XCTAssertTrue(store.canAdd(isPro: true))
    }

    func testFreeLimitCountsTheMonthOfTheTrip() {
        let store = TripStore(fileURL: tempURL())
        let august = Calendar.here.date(from: DateComponents(year: 2026, month: 8, day: 15, hour: 12))!
        let september = Calendar.here.date(from: DateComponents(year: 2026, month: 9, day: 15, hour: 12))!
        for _ in 0..<TripStore.freeTripsPerMonth { store.save(Trip(date: august, miles: 1)) }
        XCTAssertFalse(store.canAdd(isPro: false, on: august))
        XCTAssertTrue(store.canAdd(isPro: false, on: september))
        XCTAssertTrue(store.canAdd(isPro: true, on: august))
    }

    func testFailedSaveIsReportedAndChangesNothing() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString)")
        let store = TripStore(fileURL: folder.appendingPathComponent("trips.json"))
        XCTAssertFalse(store.save(Trip(miles: 5)))
        XCTAssertTrue(store.saveFailed)
        XCTAssertTrue(store.trips.isEmpty)
    }

    func testTripsOfTheFirstVersionKeepTheirDay() throws {
        let url = tempURL()
        let date = Date(timeIntervalSinceReferenceDate: 804_600_000)
        let old = """
        [{"id":"\(UUID().uuidString)","date":804600000,"purpose":"medical","from":"A","to":"B","miles":5,
        "roundTrip":true,"notes":"n","tracked":false}]
        """
        try Data(old.utf8).write(to: url)
        let trip = try XCTUnwrap(TripStore(fileURL: url).trips.first)
        XCTAssertEqual(trip.date, date)
        XCTAssertEqual(trip.totalMiles, 10)
        XCTAssertEqual(trip.dayKey, DayKey.make(date, calendar: .here))
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("dayKey"), "The day is stored at once")
    }

    func testUnreadableFileIsBackedUp() throws {
        let url = tempURL()
        try Data("not json".utf8).write(to: url)
        let store = TripStore(fileURL: url)
        store.save(Trip(miles: 1))
        XCTAssertEqual(try String(contentsOf: url.appendingPathExtension("unreadable-8"), encoding: .utf8), "not json")
    }

    func testTripsThatCannotBeOpenedAreNotReplaced() throws {
        let url = tempURL()
        TripStore(fileURL: url).save(Trip(miles: 1))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let store = TripStore(fileURL: url)
        XCTAssertFalse(store.save(Trip(miles: 2)), "Told that it wasn't saved")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        XCTAssertTrue(store.save(Trip(miles: 3)))
        XCTAssertEqual(Set(store.trips.map(\.miles)), [1, 3])
        XCTAssertEqual(TripStore(fileURL: url).trips.count, 2)
    }
}

/// A trip belongs to the day where it was driven, wherever the iPhone is later.
final class TravelTests: XCTestCase {
    private let losAngeles: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    private func lateEvening(_ y: Int, _ m: Int, _ d: Int) -> Trip {
        var t = Trip(miles: 100)
        t.setDay(losAngeles.date(from: DateComponents(year: y, month: m, day: d, hour: 22))!, calendar: losAngeles)
        return t
    }

    func testRateStaysWithTheDayOfTheTrip() throws {
        let trip = lateEvening(2026, 6, 30) // already 1 July in New York
        XCTAssertEqual(cal.component(.month, from: trip.date), 7)
        XCTAssertEqual(try XCTUnwrap(MileageRates.value(of: trip, calendar: losAngeles)), 72.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(MileageRates.value(of: trip, calendar: cal)), 72.5, accuracy: 0.001)
        XCTAssertEqual(MonthTotals.month(of: day(2026, 6, 15), trips: [trip], calendar: cal).miles, 100)
        XCTAssertEqual(MonthTotals.month(of: day(2026, 7, 15), trips: [trip], calendar: cal).miles, 0)
        XCTAssertTrue(CSVExport.make([trip], calendar: cal).contains("2026-06-30,Business"))
    }

    func testTaxYearStaysWithTheDayOfTheTrip() {
        let trip = lateEvening(2026, 12, 31)
        XCTAssertEqual(trip.year(cal), 2026)
        let summary = YearSummary(trips: [trip], year: 2026, calendar: cal)
        XCTAssertEqual(summary.value, 76, accuracy: 0.001)
        XCTAssertEqual(summary.tripsWithoutRate, 0)
        XCTAssertEqual(TripMonth.group([trip], calendar: cal).map { cal.component(.month, from: $0.start) }, [12])
    }

    func testChoosingAnotherDateMovesTheTrip() {
        var trip = lateEvening(2026, 6, 30)
        trip.setDay(day(2026, 7, 2), calendar: cal)
        XCTAssertEqual(trip.dayKey, "2026-07-02")
        XCTAssertEqual(MileageRates.value(of: trip, calendar: losAngeles) ?? 0, 76, accuracy: 0.001)
    }

    func testDraftOfTheFirstVersionStillLoads() throws {
        let draft = try JSONDecoder().decode(DriveTracker.Draft.self, from: Data("{\"start\":804600000,\"miles\":3.5}".utf8))
        XCTAssertEqual(draft.miles, 3.5)
        XCTAssertNil(draft.dayKey)
    }
}

final class MilesInputTests: XCTestCase {
    func testParsesTypedMiles() {
        XCTAssertEqual(TripForm.parse("25"), 25)
        XCTAssertEqual(TripForm.parse(" 12.5 "), 12.5, accuracy: 0.001)
        XCTAssertEqual(TripForm.parse(""), 0)
        XCTAssertEqual(TripForm.parse("abc"), 0)
        XCTAssertEqual(TripForm.parse("-4"), 0)
        XCTAssertEqual(TripForm.parse("99999"), 10_000)
    }
}
