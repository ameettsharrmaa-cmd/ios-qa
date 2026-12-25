import XCTest

/// Walks every screen on the simulator with screenshots.
final class EarPagesUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : []) + extra
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func card(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'bookCard' AND label CONTAINS %@", title)).firstMatch
    }

    /// Scrolls until the element can be tapped (the bottom bar floats over the page).
    private func reveal(_ app: XCUIApplication, _ target: XCUIElement) {
        _ = target.waitForExistence(timeout: 10)
        var tries = 0
        while !(target.exists && target.isHittable && target.frame.midY < app.frame.height * 0.72) && tries < 5 {
            app.swipeUp(velocity: .slow)
            tries += 1
        }
        XCTAssertTrue(target.exists, "Missing \(target)")
    }

    private func expectPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["EarPages Pro"].waitForExistence(timeout: 5), "Paywall did not appear")
    }

    private func openPlayer(_ app: XCUIApplication) {
        let panel = app.buttons["continuePanel"]
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        panel.tap()
        XCTAssertTrue(app.buttons["playPause"].waitForExistence(timeout: 5))
    }

    private func waitForLabel(_ target: XCUIElement, _ format: String, _ value: String) {
        expectation(for: NSPredicate(format: format, value), evaluatedWith: target)
        waitForExpectations(timeout: 8)
    }

    // MARK: - Library

    func testFirstRunAndEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(card(app, "Welcome to EarPages").waitForExistence(timeout: 10))
        snap(app, "01-first-run")

        let menu = app.buttons["bookMenu"].firstMatch
        reveal(app, menu)
        menu.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 5))
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete “Welcome'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snap(app, "02-delete-confirm")
        confirm.tap()
        XCTAssertTrue(app.staticTexts["Your shelf is empty"].waitForExistence(timeout: 5))
        snap(app, "03-empty")
    }

    func testLibrarySearchFiltersAndFavorites() {
        let app = launch()
        XCTAssertTrue(app.buttons["continuePanel"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["continuePanel"].label.contains("The Lamp at Tern Point"))
        snap(app, "04-library")

        app.buttons["filter-Finished"].tap()
        XCTAssertTrue(card(app, "Notes on Listening").waitForExistence(timeout: 5))
        XCTAssertFalse(card(app, "Tern Point").exists)
        app.buttons["filter-Favorites"].tap()
        XCTAssertTrue(card(app, "Tern Point").waitForExistence(timeout: 5))
        XCTAssertFalse(card(app, "Notes on Listening").exists)
        app.buttons["filter-All"].tap()

        let search = app.textFields["librarySearch"]
        search.tap()
        search.typeText("walk")
        XCTAssertTrue(card(app, "A Short Walk").waitForExistence(timeout: 5))
        XCTAssertFalse(card(app, "Tern Point").exists)
        snap(app, "05-search")
        app.buttons["clearSearch"].tap()
        XCTAssertTrue(card(app, "Tern Point").waitForExistence(timeout: 5))
    }

    func testAddSheetAndFreeLimit() {
        let app = launch()
        XCTAssertTrue(app.buttons["addButton"].waitForExistence(timeout: 10))
        app.buttons["addButton"].tap()
        XCTAssertTrue(app.buttons["add-paste"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["add-epub"].exists)
        snap(app, "06-add")
        app.buttons["add-paste"].tap()
        expectPaywall(app) // three samples fill the free library
        for id in ["earpages_pro_weekly", "earpages_pro_monthly", "earpages_pro_yearly", "earpages_lifetime"] {
            XCTAssertTrue(app.buttons["plan-\(id)"].exists, "missing \(id)")
        }
        XCTAssertTrue(app.buttons["paywallRestore"].exists)
        snap(app, "07-paywall")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["continuePanel"].waitForExistence(timeout: 5))
    }

    func testPasteTextBecomesABook() {
        let app = launch(sample: false)
        XCTAssertTrue(app.buttons["import-paste"].waitForExistence(timeout: 10))
        app.buttons["import-paste"].tap()
        let title = app.textFields["pasteTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["pasteSave"].isEnabled)
        title.tap()
        title.typeText("Garden notes")
        let text = app.textViews["pasteText"]
        text.tap()
        text.typeText("Water the beans. Sing to the roses.")
        snap(app, "08-paste")
        app.buttons["pasteSave"].tap()
        XCTAssertTrue(element(app, "toast").waitForExistence(timeout: 8))
        XCTAssertTrue(card(app, "Garden notes").waitForExistence(timeout: 5))
        snap(app, "09-pasted")
    }

    // MARK: - Player

    func testPlayerTransportChaptersAndMiniPlayer() {
        let app = launch()
        openPlayer(app)
        XCTAssertEqual(app.staticTexts["playerChapter"].label, "Chapter Two")
        snap(app, "10-player")

        app.buttons["playPause"].tap()
        waitForLabel(app.buttons["playPause"], "label == %@", "Pause")
        app.buttons["nextSentence"].tap()
        app.buttons["playPause"].tap()
        waitForLabel(app.buttons["playPause"], "label == %@", "Play")

        app.buttons["chaptersButton"].tap()
        let third = app.buttons.matching(NSPredicate(format: "identifier == 'chapterRow' AND label CONTAINS 'Chapter Three'")).firstMatch
        XCTAssertTrue(third.waitForExistence(timeout: 5))
        snap(app, "11-chapters")
        third.tap()
        waitForLabel(app.staticTexts["playerChapter"], "label == %@", "Chapter Three")

        app.buttons["playerClose"].tap()
        XCTAssertTrue(app.buttons["miniPlayer"].waitForExistence(timeout: 5))
        snap(app, "12-mini-player")
        app.buttons["miniClose"].tap()
        XCTAssertFalse(app.buttons["miniPlayer"].waitForExistence(timeout: 2))
    }

    func testReadAlongAndBookmarks() {
        let app = launch()
        openPlayer(app)
        app.buttons["readAlongButton"].tap()
        let page = element(app, "readAlongText")
        XCTAssertTrue(page.waitForExistence(timeout: 5))
        app.buttons["textLarger"].tap()
        app.buttons["nextSentence"].tap()
        sleep(1)
        snap(app, "13-read-along")
        page.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.12)).tap()
        app.swipeUp()
        XCTAssertTrue(app.buttons["followButton"].waitForExistence(timeout: 5))
        app.buttons["followButton"].tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["bookmarkButton"].waitForExistence(timeout: 5))
        app.buttons["chaptersButton"].tap()
        let first = app.buttons.matching(NSPredicate(format: "identifier == 'chapterRow' AND label CONTAINS 'Chapter One'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        waitForLabel(app.staticTexts["playerChapter"], "label == %@", "Chapter One")
        waitForLabel(app.buttons["bookmarkButton"], "label == %@", "Add bookmark")
        app.buttons["bookmarkButton"].tap()
        waitForLabel(app.buttons["bookmarkButton"], "label == %@", "Remove bookmark")
        app.buttons["playerClose"].tap()

        app.buttons["tab-Bookmarks"].tap()
        XCTAssertTrue(app.staticTexts["3 bookmarks"].waitForExistence(timeout: 5))
        snap(app, "14-bookmarks")
        app.buttons["bookmarkDelete"].firstMatch.tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete bookmark' AND identifier != 'bookmarkDelete'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.staticTexts["2 bookmarks"].waitForExistence(timeout: 5))
    }

    func testSpeedAndSleepAreLimitedOnFree() {
        let app = launch()
        openPlayer(app)
        app.buttons["speedButton"].tap()
        XCTAssertTrue(app.buttons["speed-1.25×"].waitForExistence(timeout: 5))
        app.buttons["speed-1.25×"].tap()
        waitForLabel(element(app, "speedValue"), "label == %@", "Speed 1.25×")
        snap(app, "15-speed")
        app.buttons["speed-1.75×"].tap()
        expectPaywall(app)
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["speedDone"].waitForExistence(timeout: 5))
        app.buttons["speedDone"].tap()

        XCTAssertTrue(app.buttons["sleepButton"].waitForExistence(timeout: 5))
        app.buttons["sleepButton"].tap()
        XCTAssertTrue(app.buttons["sleep-15"].waitForExistence(timeout: 5))
        app.buttons["sleep-15"].tap()
        expectPaywall(app)
    }

    func testSleepTimerForPro() {
        let app = launch(pro: true)
        openPlayer(app)
        app.buttons["sleepButton"].tap()
        XCTAssertTrue(app.buttons["sleep-15"].waitForExistence(timeout: 5))
        app.buttons["sleep-15"].tap()
        XCTAssertTrue(app.buttons["sleepButton"].waitForExistence(timeout: 5))
        app.buttons["sleepButton"].tap()
        XCTAssertTrue(app.buttons["sleepOff"].waitForExistence(timeout: 5))
        snap(app, "16-sleep")
        app.buttons["sleepOff"].tap()
        XCTAssertFalse(app.buttons["sleepOff"].waitForExistence(timeout: 2))
    }

    // MARK: - Voices, settings, scans

    func testVoicesAndSettings() {
        let app = launch()
        XCTAssertTrue(app.buttons["tab-Voices"].waitForExistence(timeout: 10))
        app.buttons["tab-Voices"].tap()
        let voice = app.buttons["voiceRow"].firstMatch
        XCTAssertTrue(voice.waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["voicePreview"].firstMatch.exists)
        snap(app, "17-voices")
        reveal(app, voice)
        voice.tap()
        XCTAssertFalse(app.buttons["voiceAutomatic"].isSelected)

        app.buttons["tab-Settings"].tap()
        XCTAssertTrue(app.buttons["settingsPro"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["settingsSpeed"].exists)
        snap(app, "18-settings")
        reveal(app, app.buttons["settingsRestore"])
        snap(app, "19-settings-about")
    }

    func testScanNeedsProAndThenReadsThePage() {
        let free = launch(extra: ["-sampleScan"])
        let locked = card(free, "Harbor Notice")
        reveal(free, locked)
        locked.tap()
        XCTAssertTrue(free.buttons["scanStart"].waitForExistence(timeout: 5))
        snap(free, "20-scan-offer")
        free.buttons["scanStart"].tap()
        expectPaywall(free)
        free.terminate()

        let app = launch(pro: true, extra: ["-sampleScan"])
        let scan = card(app, "Harbor Notice")
        reveal(app, scan)
        scan.tap()
        XCTAssertTrue(app.buttons["scanStart"].waitForExistence(timeout: 5))
        app.buttons["scanStart"].tap()
        XCTAssertTrue(app.staticTexts["playerTitle"].waitForExistence(timeout: 90), "The recognized page opens in the player")
        XCTAssertEqual(app.staticTexts["playerTitle"].label, "Harbor Notice")
        snap(app, "21-scan-done")
    }
}
