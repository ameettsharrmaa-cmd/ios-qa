import XCTest

/// End-to-end QA on the simulator with screenshots. The CI simulator has no on-device model,
/// so every launch uses `-mockAI` (a deterministic stand-in engine).
final class ChatAIUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-mockAI", "-resetData", "-mockPlans"] + extra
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

    /// Swipes the main scroll view until the element can be tapped.
    private func reveal(_ el: XCUIElement, in app: XCUIApplication) {
        var tries = 0
        while !(el.exists && el.isHittable) && tries < 8 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(el.isHittable, "Could not scroll to \(el)")
    }

    /// The home buttons are part of the scrolling header, so go back up to them.
    private func scrollToTop(_ app: XCUIApplication, until el: XCUIElement) {
        var tries = 0
        while !(el.exists && el.isHittable) && tries < 8 {
            app.swipeDown()
            tries += 1
        }
        XCTAssertTrue(el.isHittable, "Could not scroll back to \(el)")
    }

    private func openNewChat(_ app: XCUIApplication) -> XCUIElement {
        let newChat = app.buttons["newChatButton"]
        XCTAssertTrue(newChat.waitForExistence(timeout: 10))
        newChat.tap()
        let field = element(app, "composerField")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        return field
    }

    private func sendAndWait(_ app: XCUIApplication, _ text: String? = nil) {
        if let text {
            let field = element(app, "composerField")
            field.tap()
            field.typeText(text)
        }
        let send = app.buttons["sendButton"]
        XCTAssertTrue(send.waitForExistence(timeout: 5))
        send.tap()
        XCTAssertTrue(finishedReply(app).waitForExistence(timeout: 20), "Reply did not finish")
        XCTAssertTrue(app.buttons["copyButton"].firstMatch.waitForExistence(timeout: 5))
    }

    /// The mock reply ends with this question, so it only matches once streaming is done.
    private func finishedReply(_ app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "identifier == 'assistantBubble' AND label CONTAINS 'go deeper'")).firstMatch
    }

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'threadRow' AND label CONTAINS %@", title)).firstMatch
    }

    private func paywallShown(_ app: XCUIApplication) -> Bool {
        app.staticTexts["Chat AI Pro"].waitForExistence(timeout: 6)
    }

    private func closePaywall(_ app: XCUIApplication) {
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["paywallClose"].waitForNonExistence(timeout: 5))
    }

    func testHomeScreen() {
        let app = launch()
        XCTAssertTrue(app.buttons["newChatButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "usagePill").label.contains("10 of 10"))
        XCTAssertTrue(app.buttons["assistant-email"].exists)
        XCTAssertTrue(app.buttons["askFileButton"].exists)
        snap(app, "01-home")
        app.swipeUp()
        snap(app, "02-home-assistants")
    }

    func testChatStreamsCopyAndRegenerate() {
        let app = launch()
        _ = openNewChat(app)
        XCTAssertTrue(element(app, "disclaimer").exists, "AI can make mistakes footer")
        snap(app, "03-chat-empty")
        sendAndWait(app, "Plan a 3-day trip to Lisbon")
        let bubble = app.staticTexts["assistantBubble"].firstMatch
        XCTAssertTrue(bubble.label.contains("Lisbon"), "Reply: \(bubble.label)")
        XCTAssertTrue(app.staticTexts["userBubble"].firstMatch.exists)
        XCTAssertTrue(element(app, "remainingHint").label.contains("9"))
        snap(app, "04-chat-reply")

        app.buttons["copyButton"].firstMatch.tap()
        XCTAssertTrue(element(app, "toast").waitForExistence(timeout: 5))

        app.buttons["regenerateButton"].tap()
        XCTAssertTrue(app.buttons["stopButton"].waitForNonExistence(timeout: 20))
        XCTAssertTrue(finishedReply(app).waitForExistence(timeout: 20))
        XCTAssertEqual(app.staticTexts.matching(identifier: "assistantBubble").count, 1)
    }

    func testAskFromHomeSendsTheQuestion() {
        let app = launch()
        let ask = element(app, "askField")
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.tap()
        ask.typeText("Ideas for a rainy day")
        snap(app, "19-home-typing")
        app.buttons["newChatButton"].tap()
        XCTAssertTrue(finishedReply(app).waitForExistence(timeout: 20), "Reply did not finish")
        XCTAssertTrue(app.buttons["copyButton"].firstMatch.waitForExistence(timeout: 5)) // counted when the reply is complete
        XCTAssertEqual(app.staticTexts.matching(identifier: "userBubble").count, 1, "Sent exactly once")
        XCTAssertTrue(app.staticTexts["userBubble"].firstMatch.label.contains("rainy day"))
        XCTAssertTrue(element(app, "remainingHint").label.contains("9"))
        snap(app, "20-asked-from-home")

        // Back home: the field is empty again and the chat is saved.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["newChatButton"].waitForExistence(timeout: 5))
        XCTAssertFalse((element(app, "askField").value as? String ?? "").contains("rainy"))
        XCTAssertTrue(element(app, "usagePill").label.contains("9 of 10"))
        reveal(app.buttons["recentRow"].firstMatch, in: app)
        snap(app, "21-home-recent")
    }

    func testAskFromHomeAtTheLimitKeepsTheQuestion() {
        let app = launch(["-exhaustFreeMessages"])
        let ask = element(app, "askField")
        XCTAssertTrue(ask.waitForExistence(timeout: 10))
        ask.tap()
        ask.typeText("One more question")
        app.buttons["newChatButton"].tap()
        XCTAssertTrue(paywallShown(app))
        XCTAssertTrue(element(app, "paywallReason").label.contains("free messages"))
        closePaywall(app)
        XCTAssertTrue((element(app, "askField").value as? String ?? "").contains("One more question"))
    }

    func testAllAssistantsScreen() {
        let app = launch()
        let all = app.buttons["allAssistantsButton"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        reveal(all, in: app)
        all.tap()
        XCTAssertTrue(app.navigationBars["Assistants"].waitForExistence(timeout: 5))
        snap(app, "22-assistants")
        let study = app.buttons["assistant-study"]
        reveal(study, in: app)
        study.tap()
        XCTAssertTrue(paywallShown(app), "Study Helper is Pro")
        closePaywall(app)
        let email = app.buttons["assistant-email"].firstMatch
        scrollToTop(app, until: email)
        email.tap()
        let field = element(app, "composerField")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue((field.value as? String ?? "").contains("email"))
    }

    func testStopStreaming() {
        let app = launch(["-mockSlow"])
        let field = openNewChat(app)
        field.tap()
        field.typeText("Tell me a long story")
        app.buttons["sendButton"].tap()
        let stop = app.buttons["stopButton"]
        XCTAssertTrue(stop.waitForExistence(timeout: 5))
        snap(app, "05-streaming")
        stop.tap()
        XCTAssertTrue(app.buttons["sendButton"].waitForExistence(timeout: 5))
    }

    func testFreeAssistantPrefillsStarterPrompt() {
        let app = launch()
        let card = app.buttons["assistant-email"]
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        card.tap()
        let field = element(app, "composerField")
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertTrue((field.value as? String ?? "").contains("email"), "Starter prompt missing")
        snap(app, "06-email-assistant")
        sendAndWait(app)
        snap(app, "07-email-reply")
    }

    func testProAssistantAndCrownShowPaywall() {
        let app = launch()
        XCTAssertTrue(app.buttons["newChatButton"].waitForExistence(timeout: 10))
        let translate = app.buttons["assistant-translate"]
        reveal(translate, in: app)
        translate.tap()
        XCTAssertTrue(paywallShown(app))
        XCTAssertTrue(element(app, "paywallReason").exists)
        for id in ["chatai_pro_weekly", "chatai_pro_monthly", "chatai_pro_yearly", "chatai_lifetime"] {
            XCTAssertTrue(app.buttons["plan-\(id)"].exists, "missing \(id)")
        }
        snap(app, "08-paywall-assistant")
        closePaywall(app)

        let crown = app.buttons["proButton"].firstMatch
        scrollToTop(app, until: crown)
        crown.tap()
        XCTAssertTrue(paywallShown(app))
        XCTAssertFalse(element(app, "paywallReason").exists)
        snap(app, "09-paywall-crown")
    }

    func testDailyLimitShowsPaywall() {
        let app = launch(["-exhaustFreeMessages"])
        XCTAssertTrue(app.buttons["newChatButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "usagePill").label.contains("0 of 10"))
        let field = openNewChat(app)
        field.tap()
        field.typeText("One more question")
        app.buttons["sendButton"].tap()
        XCTAssertTrue(paywallShown(app))
        XCTAssertTrue(element(app, "paywallReason").label.contains("free messages"))
        snap(app, "10-paywall-limit")
    }

    func testAttachAndVoiceAreProOnFree() {
        let app = launch()
        _ = openNewChat(app)
        app.buttons["attachMenu"].tap()
        XCTAssertTrue(paywallShown(app))
        closePaywall(app)
        app.buttons["micButton"].tap()
        XCTAssertTrue(paywallShown(app))
    }

    func testHistoryRenameDeleteSearch() {
        let app = launch(["-sampleData"])
        let history = app.buttons["historyButton"]
        XCTAssertTrue(history.waitForExistence(timeout: 10))
        history.tap()
        let rows = app.buttons.matching(identifier: "threadRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 3)
        snap(app, "11-history")

        // Rename the newest chat.
        rows.element(boundBy: 0).swipeLeft()
        app.buttons["Rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText("Lisbon Plans")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(row(app, "Lisbon Plans").waitForExistence(timeout: 5))

        // Delete it, with confirmation.
        rows.element(boundBy: 0).swipeLeft()
        app.buttons["Delete"].tap()
        let confirm = app.buttons["Delete Chat"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        snap(app, "12-delete-confirm")
        confirm.tap()
        XCTAssertTrue(row(app, "Lisbon Plans").waitForNonExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)

        // Search finds message text too.
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("chlorophyll")
        XCTAssertTrue(row(app, "How photosynthesis works").waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 1)
        snap(app, "13-search")
        rows.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["assistantBubble"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "14-saved-chat")
    }

    func testProPasteTextAndAsk() {
        let app = launch(["-forcePro"])
        let paste = app.buttons["pasteTextButton"]
        XCTAssertTrue(paste.waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "usagePill").label.contains("unlimited"))
        paste.tap()
        let editor = element(app, "pasteEditor")
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        editor.typeText("Quarterly report. Revenue grew 12 percent. Two new stores opened in Austin.")
        snap(app, "15-paste-sheet")
        app.buttons["usePasteButton"].tap()
        XCTAssertTrue(element(app, "documentBanner").waitForExistence(timeout: 5))
        let field = element(app, "composerField")
        XCTAssertTrue((field.value as? String ?? "").contains("key points"))
        sendAndWait(app)
        XCTAssertTrue(app.staticTexts["assistantBubble"].firstMatch.label.hasPrefix("Based on your document"))
        snap(app, "16-document-answer")
    }

    func testUnavailableModelScreen() {
        let app = launch(["-mockUnavailable"])
        XCTAssertTrue(element(app, "availabilityCard").waitForExistence(timeout: 10))
        snap(app, "17-home-unavailable")
        app.buttons["newChatButton"].tap()
        let title = element(app, "availabilityTitle")
        XCTAssertTrue(title.waitForExistence(timeout: 5))
        XCTAssertEqual(title.label, "Turn on Apple Intelligence")
        XCTAssertTrue(app.buttons["checkAgainButton"].exists)
        XCTAssertTrue(element(app, "disclaimer").exists)
        snap(app, "18-chat-unavailable")
    }
}
