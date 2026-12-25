import XCTest
@testable import DailyGlow

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "UTC")!
    return c
}()

private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d))!
}

final class StreakTests: XCTestCase {
    func testCurrentStreakCountsBackFromToday() {
        let days: Set = [day(2026, 11, 25), day(2026, 11, 26), day(2026, 11, 27)]
        XCTAssertEqual(Streak.current(days: days, today: day(2026, 11, 27), calendar: cal), 3)
    }

    func testStreakSurvivesUntilTodayIsWritten() {
        let days: Set = [day(2026, 11, 25), day(2026, 11, 26)]
        XCTAssertEqual(Streak.current(days: days, today: day(2026, 11, 27), calendar: cal), 2)
    }

    func testStreakBreaksAfterAMissedDay() {
        let days: Set = [day(2026, 11, 24), day(2026, 11, 25)]
        XCTAssertEqual(Streak.current(days: days, today: day(2026, 11, 27), calendar: cal), 0)
        XCTAssertEqual(Streak.current(days: [], today: day(2026, 11, 27), calendar: cal), 0)
    }

    func testLongest() {
        let days: Set = [day(2026, 11, 1), day(2026, 11, 2), day(2026, 11, 3), day(2026, 11, 10), day(2026, 11, 11)]
        XCTAssertEqual(Streak.longest(days: days, calendar: cal), 3)
        XCTAssertEqual(Streak.longest(days: [], calendar: cal), 0)
    }

    func testMonthBoundary() {
        let days: Set = [day(2026, 10, 31), day(2026, 11, 1)]
        XCTAssertEqual(Streak.current(days: days, today: day(2026, 11, 1), calendar: cal), 2)
    }
}

final class MoodStatsTests: XCTestCase {
    func testLastDaysFillsGapsWithNil() {
        var a = Entry(day: day(2026, 11, 27)); a.mood = .great
        var b = Entry(day: day(2026, 11, 25)); b.mood = .low
        let pts = MoodStats.lastDays(3, entries: [a, b], today: day(2026, 11, 27), calendar: cal)
        XCTAssertEqual(pts.map(\.mood), [2, nil, 5])
        XCTAssertEqual(MoodStats.average(pts), 3.5)
        XCTAssertNil(MoodStats.average([]))
    }
}

final class DailyPickTests: XCTestCase {
    func testSameDaySameItemAndRotates() {
        let a = DailyPick.prompt(for: day(2026, 11, 27), calendar: cal)
        XCTAssertEqual(a, DailyPick.prompt(for: day(2026, 11, 27).addingTimeInterval(3600 * 5), calendar: cal))
        XCTAssertNotEqual(a, DailyPick.prompt(for: day(2026, 11, 28), calendar: cal))
        XCTAssertEqual(DailyPick.index(for: Date(), count: 0), 0)
    }

    func testContentHasNoDuplicates() {
        XCTAssertEqual(Set(Content.prompts).count, Content.prompts.count)
        XCTAssertEqual(Set(Content.affirmations).count, Content.affirmations.count)
        XCTAssertGreaterThanOrEqual(Content.prompts.count, 30)
    }
}

final class ThemesTests: XCTestCase {
    func testTopWordsIgnoreStopWordsAndSingles() {
        let top = Themes.top(from: ["Coffee with Mom", "Morning coffee", "Mom's call", "A walk"], limit: 5)
        XCTAssertEqual(top.map(\.0), ["coffee", "mom"])
        XCTAssertEqual(top.first?.1, 2)
    }
}

final class EntryTests: XCTestCase {
    func testMeaningful() {
        var e = Entry(day: Date())
        XCTAssertFalse(e.isMeaningful)
        e.gratitudes[1] = "  sunshine "
        XCTAssertTrue(e.isMeaningful)
        XCTAssertEqual(e.filledGratitudes, ["sunshine"])
    }
}

@MainActor
final class JournalStoreTests: XCTestCase {
    func testSaveUpsertsByDayAndPersists() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("glow-\(UUID().uuidString)")
        let store = JournalStore(directory: dir, calendar: cal)
        var e = store.draft(for: day(2026, 11, 27))
        XCTAssertFalse(e.prompt.isEmpty)
        e.gratitudes[0] = "Tea"
        store.save(e)
        e.gratitudes[1] = "Rain"
        store.save(e)
        XCTAssertEqual(store.entries.count, 1, "Same day should update, not duplicate")

        var other = store.draft(for: day(2026, 11, 26))
        other.note = "Quiet day"
        store.save(other)

        store.addAffirmation("I am calm.")
        store.toggleFavorite("I am calm.")

        let reloaded = JournalStore(directory: dir, calendar: cal)
        XCTAssertEqual(reloaded.entries.count, 2)
        XCTAssertEqual(reloaded.entry(on: day(2026, 11, 27))?.filledGratitudes, ["Tea", "Rain"])
        XCTAssertEqual(reloaded.currentStreak(today: day(2026, 11, 27)), 2)
        XCTAssertEqual(reloaded.customAffirmations, ["I am calm."])
        XCTAssertTrue(reloaded.favoriteAffirmations.contains("I am calm."))

        reloaded.removeAffirmation("I am calm.")
        XCTAssertTrue(reloaded.customAffirmations.isEmpty)
        XCTAssertFalse(reloaded.favoriteAffirmations.contains("I am calm."))
    }
}

final class MonthGridTests: XCTestCase {
    private func calendar(firstWeekday: Int) -> Calendar {
        var c = cal
        c.firstWeekday = firstWeekday
        return c
    }

    func testWeeksArePaddedToSevenDays() {
        // 1 November 2026 is a Sunday.
        let sunday = MonthGrid.weeks(containing: day(2026, 11, 15), calendar: calendar(firstWeekday: 1))
        XCTAssertEqual(sunday.count, 5)
        XCTAssertEqual(sunday.first?.first ?? nil, day(2026, 11, 1))
        XCTAssertEqual(sunday.flatMap { $0 }.compactMap { $0 }.count, 30)
        XCTAssertTrue(sunday.allSatisfy { $0.count == 7 })

        let monday = MonthGrid.weeks(containing: day(2026, 11, 15), calendar: calendar(firstWeekday: 2))
        XCTAssertEqual(monday.count, 6)
        XCTAssertEqual(monday[0].compactMap { $0 }, [day(2026, 11, 1)])
    }

    func testWeekdaySymbolsFollowTheFirstWeekday() {
        let sunday = MonthGrid.weekdaySymbols(calendar: calendar(firstWeekday: 1))
        let monday = MonthGrid.weekdaySymbols(calendar: calendar(firstWeekday: 2))
        XCTAssertEqual(monday, Array(sunday[1...]) + [sunday[0]])
    }

    func testLastSevenDaysEndToday() {
        let days = MonthGrid.lastSevenDays(today: day(2026, 11, 3).addingTimeInterval(3600), calendar: cal)
        XCTAssertEqual(days.count, 7)
        XCTAssertEqual(days.first, day(2026, 10, 28))
        XCTAssertEqual(days.last, day(2026, 11, 3))
    }
}

@MainActor
final class TodayDraftTests: XCTestCase {
    private func makeStore() -> JournalStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("glow-\(UUID().uuidString)")
        return JournalStore(directory: dir, calendar: cal)
    }

    func testUnsavedTextSurvivesRefreshAndSaves() {
        let store = makeStore()
        let draft = TodayDraft()
        draft.refresh(from: store, now: day(2026, 11, 27))
        XCTAssertFalse(draft.hasUnsavedChanges)
        XCTAssertFalse(draft.canSave)

        draft.entry.gratitudes[0] = "Tea"
        XCTAssertTrue(draft.hasUnsavedChanges)
        draft.refresh(from: store, now: day(2026, 11, 28))
        XCTAssertEqual(draft.entry.filledGratitudes, ["Tea"], "Unsaved text is never replaced")
        XCTAssertTrue(store.entries.isEmpty, "Nothing is stored before Save")

        draft.save(to: store, now: day(2026, 11, 27))
        XCTAssertFalse(draft.hasUnsavedChanges)
        XCTAssertTrue(draft.justSaved)
        XCTAssertEqual(store.entry(on: day(2026, 11, 27))?.filledGratitudes, ["Tea"])
    }

    func testNewDayAndDeletedEntryStartFresh() {
        let store = makeStore()
        let draft = TodayDraft()
        draft.refresh(from: store, now: day(2026, 11, 27))
        draft.entry.note = "Quiet day"
        draft.save(to: store, now: day(2026, 11, 27))

        draft.refresh(from: store, now: day(2026, 11, 28))
        XCTAssertEqual(draft.entry.day, day(2026, 11, 28))
        XCTAssertFalse(draft.entry.isMeaningful)

        draft.refresh(from: store, now: day(2026, 11, 27))
        XCTAssertEqual(draft.entry.note, "Quiet day")
        store.delete(store.entries[0])
        draft.refresh(from: store, now: day(2026, 11, 27))
        XCTAssertEqual(draft.entry.note, "")
    }
}

/// Saved days stay the same calendar day wherever the user travels.
@MainActor
final class TravelTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ hour: Int, _ c: Calendar) -> Date {
        c.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private func newDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("glow-\(UUID().uuidString)")
    }

    func testDaysAndStreakSurviveATimeZoneChange() {
        let newYork = calendar("America/New_York")
        for zone in ["America/Los_Angeles", "Europe/London", "Asia/Tokyo"] {
            let there = calendar(zone)
            let dir = newDirectory()
            let store = JournalStore(directory: dir, calendar: newYork)
            for d in [4, 5] {
                var e = store.draft(for: at(2027, 1, d, 20, newYork))
                e.note = "Day \(d)"
                XCTAssertTrue(store.save(e))
            }
            // Once with the app still open, once after a restart.
            store.wake(calendar: there)
            for s in [store, JournalStore(directory: dir, calendar: there)] {
                XCTAssertEqual(s.entry(on: at(2027, 1, 5, 9, there))?.note, "Day 5", zone)
                XCTAssertEqual(s.currentStreak(today: at(2027, 1, 6, 9, there)), 2, zone)
            }
            // Editing the same day changes that entry and adds no second one.
            var again = store.draft(for: at(2027, 1, 5, 23, there))
            again.note = "Edited"
            store.save(again)
            XCTAssertEqual(store.entries.count, 2, zone)
        }
    }

    func testOldJournalKeepsTheDayItShowsAndThenStays() throws {
        let losAngeles = calendar("America/Los_Angeles")
        let dir = newDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        // Written at midnight in New York by the first version, without a day key: shows 4 January in Los Angeles.
        let seconds = at(2027, 1, 5, 0, calendar("America/New_York")).timeIntervalSinceReferenceDate
        let old = """
        {"entries":[{"id":"\(UUID().uuidString)","day":\(seconds),"prompt":"P","gratitudes":["Tea","",""],"note":"","updatedAt":\(seconds)}],
        "customAffirmations":["Calm"],"favoriteAffirmations":[]}
        """
        try Data(old.utf8).write(to: dir.appendingPathComponent("journal.json"))
        let store = JournalStore(directory: dir, calendar: losAngeles)
        XCTAssertNil(store.problem)
        XCTAssertEqual(store.customAffirmations, ["Calm"])
        XCTAssertEqual(store.entries.first?.dayKey, "2027-01-04")

        let tokyo = calendar("Asia/Tokyo")
        let later = JournalStore(directory: dir, calendar: tokyo)
        XCTAssertEqual(later.entry(on: at(2027, 1, 4, 12, tokyo))?.filledGratitudes, ["Tea"])
    }

    func testUnsavedTextStaysOnItsDayAfterATimeZoneChange() {
        let newYork = calendar("America/New_York")
        let losAngeles = calendar("America/Los_Angeles")
        let store = JournalStore(directory: newDirectory(), calendar: newYork)
        let draft = TodayDraft()
        draft.refresh(from: store, now: at(2027, 1, 5, 20, newYork))
        draft.entry.note = "On the plane"
        store.wake(calendar: losAngeles)
        XCTAssertFalse(draft.refresh(from: store, now: at(2027, 1, 5, 22, losAngeles)))
        XCTAssertTrue(draft.save(to: store, now: at(2027, 1, 5, 22, losAngeles)))
        XCTAssertEqual(store.entry(on: at(2027, 1, 5, 12, losAngeles))?.note, "On the plane")
    }
}

/// Nothing the user wrote may disappear silently.
@MainActor
final class JournalSafetyTests: XCTestCase {
    private func newDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("glow-\(UUID().uuidString)")
    }

    func testAFailedSaveKeepsTheTextAndTellsTheUser() throws {
        let dir = newDirectory()
        let store = JournalStore(directory: dir, calendar: cal)
        let draft = TodayDraft()
        draft.refresh(from: store, now: day(2026, 11, 27))
        draft.entry.note = "Important"
        try FileManager.default.removeItem(at: dir) // every write fails now
        XCTAssertFalse(draft.save(to: store, now: day(2026, 11, 27)))
        XCTAssertNotNil(store.problem)
        XCTAssertTrue(store.entries.isEmpty)
        XCTAssertFalse(draft.justSaved)
        XCTAssertTrue(draft.hasUnsavedChanges)
        XCTAssertEqual(draft.entry.note, "Important")
    }

    func testADamagedJournalIsCopiedBeforeItIsReplaced() throws {
        let dir = newDirectory()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data("damaged".utf8).write(to: dir.appendingPathComponent("journal.json"))
        let store = JournalStore(directory: dir, calendar: cal)
        XCTAssertNotNil(store.problem)
        var e = store.draft(for: day(2026, 11, 27))
        e.note = "New"
        XCTAssertTrue(store.save(e))
        let copy = dir.appendingPathComponent("journal.json.unreadable")
        XCTAssertEqual(try String(contentsOf: copy, encoding: .utf8), "damaged")
    }

    func testAJournalThatCannotBeReadIsNeverOverwritten() throws {
        let dir = newDirectory()
        // A folder in its place exists but can't be read as a file.
        let file = dir.appendingPathComponent("journal.json")
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        let store = JournalStore(directory: dir, calendar: cal)
        XCTAssertNotNil(store.problem)
        XCTAssertFalse(store.addAffirmation("Calm"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testUnsavedTextSurvivesAClosedApp() {
        let dir = newDirectory()
        let store = JournalStore(directory: dir, calendar: cal)
        let draft = TodayDraft()
        draft.refresh(from: store, now: day(2026, 11, 27))
        draft.entry.gratitudes[0] = "Half a thought"
        draft.keep(in: store)

        let reopened = JournalStore(directory: dir, calendar: cal)
        let restored = TodayDraft()
        restored.restore(from: reopened)
        restored.refresh(from: reopened, now: day(2026, 11, 27))
        XCTAssertEqual(restored.entry.filledGratitudes, ["Half a thought"])
        XCTAssertTrue(restored.hasUnsavedChanges)
        restored.save(to: reopened, now: day(2026, 11, 27))
        XCTAssertNil(reopened.keptDraft())
    }

    func testAPageLeftUnsavedGoesToItsOwnDay() {
        let store = JournalStore(directory: newDirectory(), calendar: cal)
        let draft = TodayDraft()
        draft.refresh(from: store, now: day(2026, 11, 27))
        draft.entry.photoFile = "photo-x.jpg"
        XCTAssertTrue(draft.canSave, "A photo alone is an entry")
        XCTAssertFalse(draft.refresh(from: store, now: day(2026, 11, 28).addingTimeInterval(3600)), "Still writing after midnight")
        XCTAssertTrue(draft.refresh(from: store, now: day(2026, 11, 28).addingTimeInterval(9 * 3600)))
        XCTAssertEqual(store.entry(on: day(2026, 11, 27))?.photoFile, "photo-x.jpg")
        XCTAssertEqual(draft.entry.day, day(2026, 11, 28))
        XCTAssertNil(draft.entry.photoFile)
    }
}
