import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class DailyGlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = false, locked: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
            + (locked ? ["-lockOn"] : [])
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func tab(_ app: XCUIApplication, _ name: String) {
        let button = app.buttons["tab-\(name)"]
        XCTAssertTrue(button.waitForExistence(timeout: 30), "missing tab \(name)")
        button.tap()
    }

    /// Opens the writing screen from today's card on the home screen.
    private func openWriting(_ app: XCUIApplication) {
        let card = app.buttons["todayEntryButton"]
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        card.tap()
        XCTAssertTrue(app.textFields["gratitude1"].waitForExistence(timeout: 15))
    }

    func testWriteTodayEntryStartsStreak() {
        let app = launch()
        XCTAssertTrue(app.staticTexts["promptText"].waitForExistence(timeout: 30))
        let prompt = app.staticTexts["promptText"].label
        snap(app, "01-today-empty")
        openWriting(app)
        XCTAssertEqual(app.staticTexts["writePrompt"].label, prompt, "Same prompt on both screens")
        XCTAssertFalse(app.buttons["saveEntryButton"].isEnabled, "Nothing to save yet")
        snap(app, "01b-writing")

        app.buttons["mood-Good"].tap()
        XCTAssertTrue(app.buttons["mood-Good"].isSelected)
        let first = app.textFields["gratitude1"]
        first.tap(); first.typeText("Morning coffee in the sun")
        let second = app.textFields["gratitude2"]
        second.tap(); second.typeText("A call with my sister")
        XCTAssertTrue(app.buttons["saveEntryButton"].isEnabled)
        snap(app, "01c-writing-filled")
        app.buttons["saveEntryButton"].tap()
        // The "Saved" label shows for only 2 s, which a slow CI simulator can miss; the streak is the real result.
        let streak = app.descendants(matching: .any)["streakBadge"].firstMatch
        XCTAssertTrue(streak.waitForExistence(timeout: 15))
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "1"), object: streak)
        XCTAssertEqual(XCTWaiter.wait(for: [one], timeout: 5), .completed, "Streak should be 1 after the first entry, got: \(streak.label)")
        XCTAssertTrue(app.buttons["todayEntryButton"].label.contains("Morning coffee in the sun"), "Home shows today's entry")
        snap(app, "02-today-saved")

        tab(app, "Journal")
        XCTAssertTrue(app.buttons["entryRow"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["calendarEntry"].exists, "Today is marked in the calendar")
        snap(app, "03-journal")
        app.buttons["entryRow"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Morning coffee in the sun"].waitForExistence(timeout: 15))
        snap(app, "04-entry-detail")
    }

    func testJournalWithSampleWeek() {
        let app = launch(sample: true)
        XCTAssertTrue(app.buttons["todayEntryButton"].waitForExistence(timeout: 30))
        snap(app, "05a-today-week")
        tab(app, "Journal")
        XCTAssertTrue(app.staticTexts["calendarMonth"].waitForExistence(timeout: 15))
        snap(app, "05-journal-calendar")
        app.swipeUp() // the list is below the calendar
        XCTAssertTrue(app.buttons["entryRow"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertGreaterThanOrEqual(app.buttons.matching(identifier: "entryRow").count, 5)
        snap(app, "05-journal-week")
    }

    func testAffirmations() {
        let app = launch()
        tab(app, "Affirm")
        let shown = app.staticTexts["shownAffirmation"]
        XCTAssertTrue(shown.waitForExistence(timeout: 15))
        let before = shown.label
        app.buttons["nextAffirmationButton"].tap()
        XCTAssertNotEqual(shown.label, before, "Another one should change the affirmation")
        app.buttons["favoriteButton"].tap()
        XCTAssertFalse(app.otherElements["ShareSheet.RemoteContainerView"].waitForExistence(timeout: 2), "Favoriting must not also open the share sheet")
        XCTAssertNotEqual(shown.label, "", "affirmation still shown")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label ==[c] %@", "Favorites")).firstMatch.waitForExistence(timeout: 3), "Favorited affirmation should appear under Favorites")
        snap(app, "06-affirmations")

        // Custom affirmations are Pro.
        let field = app.textFields["customAffirmationField"]
        field.tap(); field.typeText("I finish what I start.")
        app.buttons["addAffirmationButton"].tap()
        XCTAssertTrue(app.staticTexts["Daily Glow Pro"].waitForExistence(timeout: 15))
        snap(app, "07-paywall-custom-affirmation")
    }

    func testInsightsLockedForFree() {
        let app = launch(sample: true)
        tab(app, "Insights")
        XCTAssertTrue(app.buttons["unlockInsightsButton"].waitForExistence(timeout: 15))
        snap(app, "08-insights-locked")
        app.buttons["unlockInsightsButton"].tap()
        XCTAssertTrue(app.staticTexts["Daily Glow Pro"].waitForExistence(timeout: 15))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-dailyglow_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-dailyglow_lifetime"].exists)
        snap(app, "09-paywall")
    }

    func testInsightsForPro() {
        let app = launch(pro: true, sample: true)
        tab(app, "Insights")
        XCTAssertTrue(app.staticTexts["Mood, last 14 days"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["unlockInsightsButton"].exists)
        snap(app, "10-insights-pro")
    }

    func testSettingsLockIsPro() {
        let app = launch()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 30))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.switches["lockToggle"].waitForExistence(timeout: 15))
        snap(app, "11-settings")
        app.switches["lockToggle"].coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertTrue(app.staticTexts["Daily Glow Pro"].waitForExistence(timeout: 15))
    }

    func testPhotoIsProOnFree() {
        let app = launch()
        let locked = app.buttons["addPhotoLocked"]
        openWriting(app)
        app.swipeUp()
        XCTAssertTrue(locked.waitForExistence(timeout: 15))
        snap(app, "12-writing-bottom")
        locked.tap()
        XCTAssertTrue(app.staticTexts["Daily Glow Pro"].waitForExistence(timeout: 15))
    }

    func testLeavingTheWritingScreenKeepsTheText() {
        let app = launch()
        XCTAssertTrue(app.buttons["writeButton"].waitForExistence(timeout: 30))
        app.buttons["writeButton"].tap()
        let first = app.textFields["gratitude1"]
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        first.tap(); first.typeText("Warm soup")
        app.navigationBars.buttons.firstMatch.tap()

        let card = app.buttons["todayEntryButton"]
        XCTAssertTrue(card.waitForExistence(timeout: 15))
        XCTAssertTrue(card.label.contains("Not saved yet"), "Unexpected: \(card.label)")
        XCTAssertTrue(card.label.contains("Warm soup"), "Unexpected: \(card.label)")
        snap(app, "13-today-unsaved")

        tab(app, "Journal")
        XCTAssertTrue(app.staticTexts["Your journal is empty"].waitForExistence(timeout: 15), "Not stored before Save")
        snap(app, "14-journal-empty")
        app.buttons["emptyWriteButton"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertEqual(first.value as? String, "Warm soup")
    }

    func testJournalPhotosFilter() {
        let app = launch(sample: true)
        tab(app, "Journal")
        let photos = app.buttons["filter-Photos"]
        XCTAssertTrue(photos.waitForExistence(timeout: 15))
        photos.tap()
        XCTAssertTrue(app.buttons["photoTile"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["entryRow"].exists)
        app.swipeUp()
        snap(app, "15-journal-photos")
        app.buttons["photoTile"].firstMatch.tap()
        XCTAssertTrue(app.images["entryPhoto"].waitForExistence(timeout: 15))
        snap(app, "16-entry-photo")
    }

    func testAffirmationCardOpensAffirmations() {
        let app = launch()
        let card = app.buttons["affirmationText"]
        XCTAssertTrue(card.waitForExistence(timeout: 30))
        app.swipeUp()
        card.tap()
        XCTAssertTrue(app.staticTexts["shownAffirmation"].waitForExistence(timeout: 15))
    }

    func testLockCoversTheJournal() {
        // A simulator without a passcode can't switch the lock on or open it, so it starts locked and stays.
        let app = launch(pro: true, sample: true, locked: true)
        XCTAssertTrue(app.staticTexts["Daily Glow is locked"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["unlockButton"].exists)
        let card = app.buttons["todayEntryButton"]
        XCTAssertFalse(card.exists && card.isHittable, "The journal is hidden behind the lock")
        snap(app, "17-lock")
    }
}
