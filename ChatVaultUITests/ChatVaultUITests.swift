import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class ChatVaultUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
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

    /// Finds text by its label (bubbles also carry an identifier, so subscripts by text are unreliable).
    private func text(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func button(_ app: XCUIApplication, _ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func chatRow(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'chatRow' AND label CONTAINS %@", title)).firstMatch
    }

    private func openChat(_ app: XCUIApplication, _ title: String = "Book Club") {
        let row = chatRow(app, title)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Missing chat \(title)")
        row.tap()
        XCTAssertTrue(app.buttons["chatSearchButton"].waitForExistence(timeout: 5))
    }

    /// Taps a button of the bar under the open chat.
    private func readerBar(_ app: XCUIApplication, _ id: String) {
        let entry = app.buttons[id].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 5), "Missing reader button \(id)")
        entry.tap()
    }

    private func openTab(_ app: XCUIApplication, _ title: String) {
        let tab = app.buttons["tab-\(title)"].firstMatch
        XCTAssertTrue(tab.waitForExistence(timeout: 10), "Missing tab \(title)")
        tab.tap()
    }

    private func searchInChat(_ app: XCUIApplication, _ text: String) {
        app.buttons["chatSearchButton"].tap()
        let field = app.textFields["chatSearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(text)
    }

    private func expectPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Chat Vault Pro"].waitForExistence(timeout: 5))
        for id in ["chatvault_pro_weekly", "chatvault_pro_monthly", "chatvault_pro_yearly", "chatvault_lifetime"] {
            XCTAssertTrue(app.buttons["plan-\(id)"].exists, "missing plan \(id)")
        }
    }

    private func back(_ app: XCUIApplication) {
        let named = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == 'BackButton' OR label IN {'Chat Vault', 'Back', 'Book Club'}")).firstMatch
        if named.waitForExistence(timeout: 2) {
            named.tap()
        } else {
            app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
        }
    }

    // MARK: - Tests

    func testOnboardingAndEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(element(app, "onboarding").waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["How to export a chat"].exists)
        XCTAssertTrue(element(app, "disclaimer").exists || app.staticTexts["Not affiliated with any messaging service."].exists)
        snap(app, "01-onboarding")
        app.buttons["onboardingDone"].tap()
        XCTAssertTrue(app.staticTexts["No chats yet"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["emptyImportButton"].exists)
        snap(app, "02-library-empty")
    }

    func testLibraryAndFreeImportLimit() {
        let app = launch()
        XCTAssertTrue(chatRow(app, "Book Club").waitForExistence(timeout: 10))
        XCTAssertTrue(chatRow(app, "Alex & Sam").exists)
        snap(app, "03-library")
        // The free plan keeps one chat; the samples already fill it.
        app.buttons["importButton"].tap()
        expectPaywall(app)
        snap(app, "04-paywall-import")
    }

    func testChatBubblesAndDaySeparators() {
        let app = launch()
        openChat(app)
        XCTAssertTrue(text(app, "Started the new book on the train this morning").waitForExistence(timeout: 5))
        XCTAssertTrue(element(app, "daySeparator").exists)
        snap(app, "05-chat")
        back(app)
        openChat(app, "Alex & Sam")
        XCTAssertTrue(text(app, "Yes! 🙌").waitForExistence(timeout: 5))
        snap(app, "06-chat-one-to-one")
    }

    func testInChatSearchHighlightsAndSteps() {
        let app = launch()
        openChat(app)
        searchInChat(app, "book")
        let count = element(app, "searchCount")
        XCTAssertTrue(count.waitForExistence(timeout: 5))
        // The search starts a moment after the last letter.
        let found = expectation(for: NSPredicate(format: "label ENDSWITH 'of 4'"), evaluatedWith: count)
        wait(for: [found], timeout: 10)
        let first = count.label
        XCTAssertTrue(first.hasSuffix("of 4"), "Unexpected count \(first)")
        snap(app, "07-chat-search")
        app.buttons["searchPrev"].tap()
        XCTAssertNotEqual(element(app, "searchCount").label, first)
        app.buttons["searchNext"].tap()
        XCTAssertEqual(element(app, "searchCount").label, first)
        app.buttons["searchDone"].tap()
        XCTAssertFalse(app.textFields["chatSearchField"].waitForExistence(timeout: 1))
    }

    func testJumpToDate() {
        let app = launch()
        openChat(app)
        readerBar(app, "jumpToDate")
        XCTAssertTrue(app.buttons["jumpGo"].waitForExistence(timeout: 5))
        snap(app, "08-jump-to-date")
        app.buttons["jumpGo"].tap()
        XCTAssertTrue(text(app, "Welcome everyone! First pick: The Lighthouse Keeper's Atlas 📚").waitForExistence(timeout: 5))
        snap(app, "09-jumped")
    }

    func testProFeaturesAreLockedOnFree() {
        let app = launch()
        openChat(app)
        searchInChat(app, "corner")
        XCTAssertTrue(element(app, "lockedMedia").waitForExistence(timeout: 5), "Photos are locked on the free plan")
        snap(app, "10-media-locked")
        app.buttons["searchDone"].tap()
        readerBar(app, "statsButton")
        expectPaywall(app)
        snap(app, "11-paywall-stats")
    }

    func testPhotoAndStatsForPro() {
        let app = launch(pro: true)
        openChat(app)
        searchInChat(app, "corner")
        let photo = element(app, "photoTile")
        XCTAssertTrue(photo.waitForExistence(timeout: 5))
        app.buttons["searchDone"].tap()
        snap(app, "12-photo-inline")
        photo.tap()
        XCTAssertTrue(element(app, "photoViewer").waitForExistence(timeout: 5))
        snap(app, "13-photo-viewer")
        app.buttons["closeMedia"].firstMatch.tap()

        readerBar(app, "statsButton")
        XCTAssertTrue(text(app, "Active days").waitForExistence(timeout: 10))
        XCTAssertTrue(text(app, "Messages per person").exists)
        XCTAssertTrue(text(app, "Over time").exists)
        snap(app, "14-stats")
        app.swipeUp()
        snap(app, "15-stats-words")
    }

    func testExportTextAndPDF() {
        let app = launch(pro: true)
        openChat(app)
        readerBar(app, "exportButton")
        XCTAssertTrue(app.buttons["exportGo"].waitForExistence(timeout: 5))
        button(app, "PDF").tap()
        snap(app, "16-export")
        app.buttons["exportGo"].tap()
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 15)
            || app.buttons["Copy"].waitForExistence(timeout: 3) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
        snap(app, "17-export-share")
    }

    func testStarMessageAndStarredScope() {
        let app = launch(pro: true)
        openChat(app)
        let bubble = text(app, "Started the new book on the train this morning")
        XCTAssertTrue(bubble.waitForExistence(timeout: 5))
        bubble.press(forDuration: 1.2)
        let star = button(app, "Star")
        XCTAssertTrue(star.waitForExistence(timeout: 5))
        star.tap()
        XCTAssertTrue(element(app, "starIcon").waitForExistence(timeout: 5))
        back(app)
        openTab(app, "Starred")
        XCTAssertTrue(app.buttons["starredRow"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "18-starred")
    }

    func testLibrarySearchAcrossChats() {
        let app = launch()
        XCTAssertTrue(chatRow(app, "Book Club").waitForExistence(timeout: 10))
        openTab(app, "Search")
        let field = app.textFields["librarySearchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        snap(app, "19a-search-empty")
        field.tap()
        field.typeText("pizza")
        XCTAssertTrue(app.buttons["messageHit"].firstMatch.waitForExistence(timeout: 5))
        snap(app, "19-library-search")
        app.buttons["messageHit"].firstMatch.tap()
        XCTAssertTrue(app.buttons["chatSearchButton"].waitForExistence(timeout: 5), "Opens the chat at the hit")
    }

    func testFavoriteFromTheCardMenu() {
        let app = launch()
        XCTAssertTrue(chatRow(app, "Book Club").waitForExistence(timeout: 10))
        XCTAssertTrue(chatRow(app, "Book Club").label.contains("1 photo"), "The card shows what the file holds")
        app.buttons["chatOptions"].firstMatch.tap()
        let add = button(app, "Add to Favorites")
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let favorites = app.buttons["scope-Favorites"]
        XCTAssertTrue(favorites.waitForExistence(timeout: 5))
        favorites.tap()
        XCTAssertTrue(chatRow(app, "Book Club").waitForExistence(timeout: 5))
        XCTAssertFalse(chatRow(app, "Alex & Sam").exists)
        snap(app, "22-favorites")
    }

    func testGalleryIsLockedOnFree() {
        let app = launch()
        openTab(app, "Gallery")
        let item = app.buttons["lockedGalleryItem"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        snap(app, "23-gallery-locked")
        item.tap()
        expectPaywall(app)
    }

    func testGalleryTabAndChatGallery() {
        let app = launch(pro: true)
        openTab(app, "Gallery")
        let item = app.buttons["galleryItem"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5))
        snap(app, "24-gallery")
        item.tap()
        XCTAssertTrue(element(app, "photoViewer").waitForExistence(timeout: 5))
        app.buttons["closeMedia"].firstMatch.tap()

        let chat = app.buttons["galleryChat"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 5))
        chat.tap()
        XCTAssertTrue(element(app, "galleryMonth").waitForExistence(timeout: 5))
        snap(app, "25-chat-gallery")
        app.buttons["galleryItem"].firstMatch.press(forDuration: 1.2)
        let show = button(app, "Show in Chat")
        XCTAssertTrue(show.waitForExistence(timeout: 5))
        show.tap()
        XCTAssertTrue(app.buttons["chatSearchButton"].waitForExistence(timeout: 5), "Opens the chat at the photo")
    }

    func testSettingsAndHowTo() {
        let app = launch()
        XCTAssertTrue(app.buttons["settingsButton"].waitForExistence(timeout: 10))
        app.buttons["settingsButton"].tap()
        XCTAssertTrue(element(app, "vaultLockToggle").waitForExistence(timeout: 5))
        snap(app, "20-settings")
        // Vault Lock is Pro: switching it on from the free plan shows the paywall.
        let toggle = app.switches["vaultLockToggle"].firstMatch
        if toggle.exists {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        } else {
            element(app, "vaultLockToggle").tap()
        }
        expectPaywall(app)
        app.buttons["paywallClose"].tap()
        let howTo = app.buttons["settingsHowTo"]
        XCTAssertTrue(howTo.waitForExistence(timeout: 5))
        howTo.tap()
        XCTAssertTrue(element(app, "onboarding").waitForExistence(timeout: 5))
        snap(app, "21-how-to-export")
    }
}
