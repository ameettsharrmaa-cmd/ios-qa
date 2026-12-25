import XCTest

/// Walks every screen in the simulator. Translation and speech use fixed answers there (`-mockTranslation`),
/// because Apple's Translation framework doesn't run in the simulator.
final class PocketLinguaUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws { continueAfterFailure = false }

    private func launch(pro: Bool = false, sample: Bool = false, extra: [String] = []) {
        app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-mockTranslation"]
            + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : []) + extra
        app.launch()
        XCTAssertTrue(el("mixSpeakButton").waitForExistence(timeout: 40))
    }

    private func snap(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func el(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    /// Scrolls until the element can be tapped.
    private func tap(_ id: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = el(id)
        _ = element.waitForExistence(timeout: 20)
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeDown() }
        XCTAssertTrue(element.exists && element.isHittable, "\(id) can't be tapped", file: file, line: line)
        element.tap()
    }

    private func seen(_ id: String, _ timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(id).waitForExistence(timeout: timeout), "\(id) is missing", file: file, line: line)
    }

    private func type(_ text: String, into id: String) {
        seen(id)
        el(id).tap()
        el(id).typeText(text)
        if app.buttons["keyboardDone"].waitForExistence(timeout: 20) { app.buttons["keyboardDone"].tap() }
    }

    private func pickLanguage(_ button: String, _ id: String) {
        tap(button)
        tap("lang-\(id)")
        XCTAssertTrue(el("lang-\(id)").waitForNonExistence(timeout: 20))
    }

    func testMixInSpanishThenPunjabi() {
        launch(pro: true)
        snap("01-home")
        tap("mixTypeButton")
        type("I want to drink water with my friend", into: "mixField")
        tap("mixButton")
        seen("chip-water")
        XCTAssertEqual(el("chip-water").label, "agua")
        XCTAssertEqual(el("chip-friend").label, "amigo")
        XCTAssertFalse(el("chip-drink").exists)
        snap("02-mixed-spanish")

        tap("chip-water")
        seen("wordText")
        XCTAssertEqual(el("wordText").label, "el agua")
        tap("knowButton")
        snap("03-word")
        tap("closeWord")

        pickLanguage("learnLanguage", "pa")
        tap("mixButton")
        seen("chip-water")
        XCTAssertEqual(el("chip-water").label, "ਪਾਣੀ")
        tap("level-1")
        seen("chip-drink")
        XCTAssertEqual(el("chip-drink").label, "ਪੀਣਾ")
        snap("04-mixed-punjabi")
        tap("chip-water")
        seen("wordRoman")
        XCTAssertEqual(el("wordRoman").label, "paani")
        tap("closeWord")
        tap("sayItButton")
        seen("noCheck") // no Punjabi recognition: no score is offered
        XCTAssertFalse(el("say-water").exists)
        snap("05-say-it-punjabi")
    }

    func testSpeakMixAndCheckWord() {
        launch()
        tap("micButton")
        seen("heardText")
        snap("06-listening")
        tap("mixMic")
        seen("chip-water")
        tap("sayItButton")
        seen("say-water")
        tap("say-water")
        tap("say-water")
        seen("sayFeedback")
        snap("07-say-it")
        tap("sayItDone")
        // Free: one learning language, no "Most".
        tap("level-2")
        seen("plan-pocketlingua_pro_yearly")
        for id in ["pro_weekly", "pro_monthly", "lifetime"] { XCTAssertTrue(el("plan-pocketlingua_\(id)").exists) }
        snap("08-paywall")
        tap("paywallClose")
        tap("learnLanguage")
        tap("lang-fr")
        seen("paywallCTA")
    }

    func testLearnAndReview() {
        launch(sample: true)
        tap("tab-Learn")
        seen("statStreak")
        seen("word-house")
        snap("10-learn")
        tap("reviewButton")
        seen("reviewQuestion")
        snap("11-review")
        for _ in 0..<4 {
            app.buttons.matching(identifier: "reviewOption").firstMatch.tap()
            tap("reviewNext")
        }
        seen("reviewDone")
        snap("12-review-done")
        tap("reviewDone")
        seen("statStreak")
    }

    func testTextTranslation() {
        launch()
        tap("tile-text")
        type("Good morning", into: "sourceField")
        tap("translateButton")
        seen("resultText")
        XCTAssertEqual(el("resultText").label, "Buenos días")
        tap("copyButton")
        seen("toast", 4)
        tap("favoriteButton")
        snap("13-text")
        pickLanguage("targetLanguage", "th")
        seen("errorText") // unsupported pair is said plainly
        snap("14-unsupported")
    }

    func testVoiceTranslation() {
        launch()
        tap("tile-voice")
        tap("recordButton")
        seen("heardText")
        tap("recordButton")
        seen("resultText")
        XCTAssertEqual(el("resultText").label, "¿Dónde está la estación de tren?")
        snap("15-voice")
    }

    func testConversationForPro() {
        launch(pro: true)
        tap("tile-conversation")
        seen("mic-a")
        tap("mic-a")
        tap("mic-a")
        seen("bubbleTranslation")
        tap("mic-b")
        tap("mic-b")
        let bubbles = app.staticTexts.matching(identifier: "bubbleTranslation")
        XCTAssertTrue(bubbles.element(boundBy: 1).waitForExistence(timeout: 20))
        XCTAssertEqual(bubbles.element(boundBy: 1).label, "The station is close by.")
        snap("16-conversation")
    }

    func testCameraForPro() {
        launch(pro: true, extra: ["-samplePhoto"])
        tap("tile-camera")
        XCTAssertTrue(app.staticTexts["PAN FRESCO"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["FRESH BREAD"].exists)
        snap("17-camera")
    }

    func testPhrasebook() {
        launch()
        tap("tab-Learn")
        tap("phrasebookRow")
        tap("topic-around")
        app.buttons.matching(identifier: "phraseRow").firstMatch.tap()
        seen("phraseTranslation")
        XCTAssertEqual(el("phraseTranslation").label, "¿Dónde está la estación de tren?")
        tap("favoritePhrase")
        snap("18-phrasebook")
    }

    func testPacksAndSettings() {
        launch()
        tap("tab-Settings")
        snap("19-settings")
        tap("packsRow")
        seen("packCount")
        XCTAssertEqual(el("packCount").label, "2 of 8 ready offline")
        tap("get-de")
        seen("ready-de")
        snap("20-packs")
    }

    func testHistoryFavoritesAndDelete() {
        launch(sample: true)
        tap("tab-History")
        let rows = app.buttons.matching(identifier: "entryRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 20))
        XCTAssertEqual(rows.count, 3)
        snap("21-history")
        rows.firstMatch.tap()
        seen("originalText")
        snap("22-entry")
        tap("deleteEntry")
        app.alerts.buttons["Delete"].tap()
        XCTAssertTrue(el("originalText").waitForNonExistence(timeout: 20))
        XCTAssertEqual(rows.count, 2)
        tap("filterFavorites")
        XCTAssertTrue(app.staticTexts["No favorites yet"].waitForExistence(timeout: 20))
    }

    func testNothingToSwapAndDailyLimit() {
        launch(extra: ["-quotaUsedUp"])
        tap("mixTypeButton")
        type("Nothing matches at all", into: "mixField")
        tap("mixButton")
        seen("nothingToSwap")
        snap("09-nothing-to-swap")
        app.navigationBars.buttons.firstMatch.tap()
        tap("tile-text")
        type("Good morning", into: "sourceField")
        tap("translateButton")
        seen("paywallCTA")
        XCTAssertFalse(el("resultText").exists)
    }
}
