import XCTest

/// End-to-end QA on the simulator with screenshots. `-mockSpeech` feeds a canned transcript and
/// `-mockAI` uses the deterministic cleaner, so results are predictable.
final class FlowAIUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = false, onboarded: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-mockAI", "-mockSpeech"]
        if onboarded { app.launchArguments.append("-skipOnboarding") }
        if pro { app.launchArguments.append("-forcePro") }
        if sample { app.launchArguments.append("-sampleData") }
        app.launchArguments += extra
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

    private func resultText(_ app: XCUIApplication) -> String {
        let e = element(app, "resultText")
        XCTAssertTrue(e.waitForExistence(timeout: 15), "No result text")
        return e.label
    }

    /// Records the canned transcript and stops.
    private func dictate(_ app: XCUIApplication, snapName: String? = nil) {
        let mic = app.buttons["micButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 10))
        mic.tap()
        XCTAssertTrue(element(app, "liveText").waitForExistence(timeout: 5), "Listening card did not appear")
        sleep(2)
        if let snapName { snap(app, snapName) }
        mic.tap()
    }

    private func paywallShown(_ app: XCUIApplication) -> Bool {
        app.staticTexts["SayNeat Pro"].waitForExistence(timeout: 6)
    }

    func testOnboardingFlow() {
        let app = launch(onboarded: false)
        let next = app.buttons["onboardingNext"]
        XCTAssertTrue(next.waitForExistence(timeout: 10))
        snap(app, "01-onboarding-1")
        next.tap()
        XCTAssertTrue(next.waitForExistence(timeout: 3))
        next.tap()
        let allow = app.buttons["onboardingPermissions"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        snap(app, "02-onboarding-3")
        allow.tap()
        XCTAssertTrue(app.staticTexts["You're all set."].waitForExistence(timeout: 5))
        app.buttons["onboardingDone"].tap()
        XCTAssertTrue(app.buttons["micButton"].waitForExistence(timeout: 5))
        snap(app, "03-home-empty")
    }

    func testDictateAndPolishClean() {
        let app = launch()
        XCTAssertTrue(element(app, "usageMeter").waitForExistence(timeout: 10))
        dictate(app, snapName: "04-listening")
        let text = resultText(app)
        let toast = element(app, "toast")
        XCTAssertTrue(toast.waitForExistence(timeout: 5))
        XCTAssertEqual(toast.label, "Copied to clipboard")
        XCTAssertTrue(text.contains("Let's meet at 6 on Thursday."), text)
        XCTAssertTrue(text.contains("1. Book the room"), text)
        XCTAssertFalse(text.lowercased().contains("um "), text)
        XCTAssertFalse(text.contains("no wait"), text)
        snap(app, "05-result-clean")
    }

    func testProStyleOpensPaywallOnFree() {
        let app = launch()
        dictate(app)
        _ = resultText(app)
        app.buttons["style-formal"].tap()
        XCTAssertTrue(paywallShown(app))
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["style-email"].waitForExistence(timeout: 5))
    }

    func testCrownPaywallPlans() {
        let app = launch()
        let crown = app.buttons["crownButton"]
        XCTAssertTrue(crown.waitForExistence(timeout: 10))
        crown.tap()
        XCTAssertTrue(paywallShown(app))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-flowai_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-flowai_lifetime"].exists)
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "06-paywall")
    }

    func testProRestyleAndEdit() {
        let app = launch(pro: true)
        dictate(app)
        _ = resultText(app)
        app.buttons["style-bullets"].tap()
        let bullets = NSPredicate(format: "label CONTAINS '• Book the room'")
        XCTAssertTrue(app.staticTexts.matching(bullets).firstMatch.waitForExistence(timeout: 10), resultText(app))
        snap(app, "07-result-bullets")

        app.buttons["style-formal"].tap()
        let formal = NSPredicate(format: "label CONTAINS 'Let us meet'")
        XCTAssertTrue(app.staticTexts.matching(formal).firstMatch.waitForExistence(timeout: 10), resultText(app))

        app.buttons["editButton"].tap()
        let editor = element(app, "editText")
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        sleep(1)
        editor.typeText(" See you there.")
        snap(app, "08-edit")
        app.buttons["saveEdit"].tap()
        XCTAssertTrue(resultText(app).contains("See you there"))
    }

    func testWeeklyLimitShowsPaywallAndRawText() {
        let app = launch(extra: ["-limitReached"])
        dictate(app)
        XCTAssertTrue(paywallShown(app), "Paywall should appear at the weekly limit")
        snap(app, "09-limit-paywall")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(element(app, "limitBanner").waitForExistence(timeout: 5))
        XCTAssertTrue(resultText(app).hasPrefix("um so I wanted"))
    }

    func testHistoryBrowseAndDelete() {
        let app = launch(sample: true)
        app.buttons["historyButton"].tap()
        let rows = app.buttons.matching(identifier: "historyRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(rows.count, 4)
        snap(app, "10-history")
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(element(app, "entryText").waitForExistence(timeout: 5))
        snap(app, "11-entry")
        app.buttons["deleteEntryButton"].tap()
        let confirm = app.buttons["Delete Dictation"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(identifier: "historyRow").count, 3)
    }

    func testDictionaryLockedOnFree() {
        let app = launch()
        app.buttons["settingsButton"].tap()
        let row = app.buttons["dictionaryRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        snap(app, "12-settings")
        row.tap()
        XCTAssertTrue(paywallShown(app))
    }

    func testDictionaryAddForPro() {
        let app = launch(pro: true)
        app.buttons["settingsButton"].tap()
        let row = app.buttons["dictionaryRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        let add = app.buttons["addTermButton"]
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let term = element(app, "termField")
        XCTAssertTrue(term.waitForExistence(timeout: 5))
        term.tap()
        term.typeText("Anaya")
        let sounds = element(app, "soundsLikeField")
        sounds.tap()
        sounds.typeText("a naya")
        app.buttons["saveTermButton"].tap()
        XCTAssertTrue(element(app, "termRow").waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Anaya"].exists)
        snap(app, "13-dictionary")
    }

    func testKeyboardSetup() {
        let app = launch()
        app.buttons["settingsButton"].tap()
        let row = app.buttons["keyboardSetupRow"]
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
        XCTAssertTrue(element(app, "keyboardTip").waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["openSettingsButton"].exists)
        snap(app, "14-keyboard-setup")
    }

    func testPolishTypedText() {
        let app = launch()
        let open = app.buttons["polishTextButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        let input = element(app, "polishInput")
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("um can you send me the report by friday no wait thursday")
        snap(app, "15-polish-text")
        app.buttons["polishButton"].tap()
        // Lowercased: the simulator keyboard may auto-capitalise day names.
        let text = resultText(app).lowercased()
        XCTAssertTrue(text.hasSuffix("by thursday."), text)
        XCTAssertFalse(text.contains("friday"), text)
    }

    func testHomeShowsExampleThenLastDictation() {
        let app = launch()
        XCTAssertTrue(element(app, "neatExample").waitForExistence(timeout: 10))
        for style in ["clean", "formal", "casual", "email", "bullets", "message"] {
            XCTAssertTrue(app.buttons["style-\(style)"].exists, "missing \(style) tile")
        }
        app.swipeUp()
        snap(app, "16-home-example")
        app.terminate()

        let filled = launch(sample: true)
        let last = filled.buttons["lastEntry"]
        XCTAssertTrue(last.waitForExistence(timeout: 10))
        snap(filled, "17-home-last")
        last.tap()
        XCTAssertTrue(element(filled, "entryText").waitForExistence(timeout: 5))
    }

    func testStyleTileChangesExampleForPro() {
        let app = launch(pro: true)
        let tile = app.buttons["style-bullets"]
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        tile.tap()
        let bullets = NSPredicate(format: "label CONTAINS '• Bring the slides'")
        XCTAssertTrue(app.staticTexts.matching(bullets).firstMatch.waitForExistence(timeout: 5))
    }

    func testKeyboardGuidePictures() {
        let app = launch()
        let open = app.buttons["homeKeyboardButton"]
        XCTAssertTrue(open.waitForExistence(timeout: 10))
        open.tap()
        XCTAssertTrue(element(app, "keyboardTip").waitForExistence(timeout: 5))
        app.swipeUp()
        snap(app, "18-keyboard-guide-steps")
        app.swipeUp()
        snap(app, "19-keyboard-guide-end")
        XCTAssertTrue(element(app, "keyboardTryField").exists)
    }

    func testEmptyHistoryAndDictionary() {
        let app = launch(pro: true)
        let history = app.buttons["historyButton"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        XCTAssertTrue(app.staticTexts["No dictations yet"].waitForExistence(timeout: 5))
        snap(app, "20-history-empty")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 5))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(app.buttons["dictionaryRow"].waitForExistence(timeout: 5))
        snap(app, "21-settings-pro")
        app.buttons["dictionaryRow"].tap()
        XCTAssertTrue(app.staticTexts["No words yet"].waitForExistence(timeout: 5))
        snap(app, "22-dictionary-empty")
    }
}
