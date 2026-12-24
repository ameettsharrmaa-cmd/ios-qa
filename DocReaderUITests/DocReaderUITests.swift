import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class DocReaderUITests: XCTestCase {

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

    private func row(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier == 'itemRow' AND label CONTAINS %@", title)).firstMatch
    }

    /// Scrolls the library until the row is on screen (List cells off screen aren't in the hierarchy).
    private func reveal(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let r = row(app, title)
        _ = r.waitForExistence(timeout: 40)
        var tries = 0
        while !(r.exists && r.isHittable) && tries < 4 {
            app.swipeUp()
            tries += 1
        }
        XCTAssertTrue(r.waitForExistence(timeout: 20), "Missing row \(title)")
        return r
    }

    private func open(_ app: XCUIApplication, _ title: String) {
        reveal(app, title).tap()
    }

    /// Pops the current screen. Prefers the real back button: an embedded QuickLook preview can add
    /// buttons of its own, so "first button in a navigation bar" isn't reliable.
    private func back(_ app: XCUIApplication) {
        let named = app.navigationBars.buttons.matching(
            NSPredicate(format: "identifier == 'BackButton' OR label IN {'Library', 'Back', 'Work', 'All Files'}")).firstMatch
        if named.waitForExistence(timeout: 2) {
            named.tap()
        } else {
            app.navigationBars.firstMatch.buttons.element(boundBy: 0).tap()
        }
    }

    /// Ends search. iOS 26's Liquid Glass search has no "Cancel" button (it uses a close button),
    /// so try the known variants, then fall back to clearing the field and dismissing the keyboard.
    private func dismissSearch(_ app: XCUIApplication) {
        for label in ["Cancel", "Close", "close"] {
            let b = app.buttons[label].firstMatch
            if b.exists && b.isHittable { b.tap(); return }
        }
        let clear = app.searchFields.firstMatch.buttons.firstMatch
        if clear.exists && clear.isHittable { clear.tap() }
        if app.keyboards.firstMatch.exists {
            let ret = app.keyboards.buttons.matching(NSPredicate(format: "label IN {'search', 'Search', 'return', 'Return'}")).firstMatch
            if ret.exists { ret.tap() }
        }
    }

    private func expectPaywall(_ app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts["Doc Reader Pro"].waitForExistence(timeout: 20), "Paywall did not appear")
    }

    private func closePaywall(_ app: XCUIApplication) {
        app.buttons["paywallClose"].tap()
    }

    // MARK: - Free

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.staticTexts["Your shelf is empty"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["importButton"].exists)
        XCTAssertTrue(app.buttons["emptyImportButton"].exists)
        snap(app, "01-library-empty")
    }

    func testLibraryScopesSortFolderAndStorage() {
        let app = launch()
        XCTAssertTrue(app.buttons["continueReading"].waitForExistence(timeout: 40))
        XCTAssertTrue(row(app, "Reading Notes").waitForExistence(timeout: 20), "Most recently read file is listed first")
        XCTAssertTrue(app.buttons["continueListen"].exists, "Reading Notes can be read aloud")
        snap(app, "02-library")

        app.buttons["type-pdf"].tap()
        XCTAssertTrue(row(app, "Quarterly Report").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Reading Notes").exists, "The PDF tile filters the list")
        snap(app, "02b-type-filter")
        app.buttons["type-pdf"].tap()
        XCTAssertTrue(row(app, "Reading Notes").waitForExistence(timeout: 20), "Tapping the tile again clears the filter")

        app.buttons["seeAllButton"].tap()
        XCTAssertTrue(app.navigationBars["All Files"].waitForExistence(timeout: 20))
        app.buttons["Favorites"].tap()
        XCTAssertTrue(row(app, "Welcome to Doc Reader").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Trail Guide").exists)
        snap(app, "03-favorites")

        app.buttons["Recent"].tap()
        XCTAssertTrue(row(app, "Reading Notes").waitForExistence(timeout: 20))
        XCTAssertTrue(row(app, "Quarterly Report").exists)
        snap(app, "04-recent")
        app.buttons["All"].tap()

        app.buttons["sortMenu"].tap()
        XCTAssertTrue(app.buttons["Name"].waitForExistence(timeout: 20))
        snap(app, "05-sort-menu")
        app.buttons["Name"].tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("budget")
        XCTAssertTrue(row(app, "Monthly Budget").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Trail Guide").exists)
        snap(app, "06-search")
        dismissSearch(app)
        back(app)

        XCTAssertTrue(app.buttons["tab-Folders"].waitForExistence(timeout: 20))
        app.buttons["tab-Folders"].tap()
        let folder = app.buttons["folderRow"].firstMatch
        XCTAssertTrue(folder.waitForExistence(timeout: 20))
        snap(app, "06b-folders")
        folder.tap()
        XCTAssertTrue(app.navigationBars["Work"].waitForExistence(timeout: 20))
        XCTAssertTrue(row(app, "Quarterly Report").exists)
        snap(app, "07-folder")
        back(app)

        XCTAssertTrue(app.buttons["tab-Settings"].waitForExistence(timeout: 20))
        app.buttons["tab-Settings"].tap()
        XCTAssertTrue(app.buttons["storageButton"].waitForExistence(timeout: 20))
        snap(app, "07b-settings")
        app.buttons["storageButton"].tap()
        XCTAssertTrue(element(app, "storageTotal").waitForExistence(timeout: 20))
        snap(app, "08-storage")
    }

    func testHomeSearchButtonOpensSearch() {
        let app = launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 40))
        app.buttons["searchButton"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 20), "The search field is focused")
        search.typeText("trail")
        XCTAssertTrue(row(app, "Trail Guide").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Monthly Budget").exists)
        snap(app, "06a-home-search")
    }

    func testFavoriteStarOnCard() {
        let app = launch()
        let star = app.buttons["Add Reading Notes to favorites"]
        XCTAssertTrue(star.waitForExistence(timeout: 40))
        star.tap()
        XCTAssertTrue(app.buttons["Remove Reading Notes from favorites"].waitForExistence(timeout: 20))
    }

    func testBookmarksTabOpensTheSpotAndRemoves() {
        let app = launch()
        XCTAssertTrue(app.buttons["tab-Bookmarks"].waitForExistence(timeout: 40))
        app.buttons["tab-Bookmarks"].tap()
        let entry = app.buttons["bookmarkEntry"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 20))
        XCTAssertTrue(entry.label.contains("Revenue summary"), "Unexpected: \(entry.label)")
        snap(app, "16b-bookmarks-tab")
        entry.tap()
        XCTAssertTrue(app.staticTexts["pageIndicator"].waitForExistence(timeout: 40))
        XCTAssertEqual(app.staticTexts["pageIndicator"].label, "Page 1 of 3")
        app.buttons["nextPage"].tap()
        expectation(for: NSPredicate(format: "label == 'Page 2 of 3'"), evaluatedWith: app.staticTexts["pageIndicator"])
        waitForExpectations(timeout: 40)
        back(app)

        XCTAssertTrue(app.buttons["bookmarkMenu"].firstMatch.waitForExistence(timeout: 20))
        app.buttons["bookmarkMenu"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove Bookmark"].waitForExistence(timeout: 20))
        app.buttons["Remove Bookmark"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Remove this bookmark?"].waitForExistence(timeout: 20), "Asks before removing")
        app.buttons["Remove Bookmark"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No bookmarks yet"].waitForExistence(timeout: 20))
    }

    func testReaderTrayThemesAndCollapse() {
        let app = launch(pro: true)
        open(app, "The Lighthouse Keeper")
        XCTAssertTrue(app.buttons["trayTheme-dusk"].waitForExistence(timeout: 40))
        app.buttons["trayLarger"].tap()
        app.buttons["trayTheme-dusk"].tap()
        XCTAssertTrue(app.buttons["trayTheme-dusk"].isSelected)
        snap(app, "24b-reader-dusk")
        app.buttons["trayCloseButton"].tap()
        XCTAssertTrue(app.buttons["trayOpenButton"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["trayTheme-dusk"].exists)
        app.buttons["trayOpenButton"].tap()
        XCTAssertTrue(app.buttons["trayTheme-dusk"].waitForExistence(timeout: 20))
    }

    func testTextReaderSettingsAndSearch() {
        let app = launch()
        open(app, "Welcome to Doc Reader")
        XCTAssertTrue(element(app, "readerView").waitForExistence(timeout: 40))
        snap(app, "09-reader")

        app.buttons["readerSettingsButton"].tap()
        XCTAssertTrue(app.buttons["theme-sepia"].waitForExistence(timeout: 20))
        snap(app, "10-reader-settings")
        app.buttons["theme-sepia"].tap()
        expectPaywall(app)
        closePaywall(app)
        XCTAssertTrue(app.buttons["readerSettingsDone"].waitForExistence(timeout: 20))
        app.buttons["readerSettingsDone"].tap()

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("bookmark")
        let count = app.staticTexts["matchCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        XCTAssertTrue(count.label.hasPrefix("1 of"), "Unexpected: \(count.label)")
        app.buttons["nextMatch"].tap()
        XCTAssertTrue(count.label.hasPrefix("2 of"), "Unexpected: \(count.label)")
        snap(app, "11-reader-search")
    }

    func testMarkdownAndRichTextReaders() {
        let app = launch()
        open(app, "Reading Notes")
        XCTAssertTrue(element(app, "readerView").waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["Notes on Focused Reading"].waitForExistence(timeout: 20))
        snap(app, "12-markdown")
        back(app)

        open(app, "The Lighthouse Keeper")
        XCTAssertTrue(element(app, "readerView").waitForExistence(timeout: 40))
        snap(app, "13-rich-text")
    }

    func testPDFSearchAndBookmarks() {
        let app = launch()
        open(app, "Quarterly Report")
        XCTAssertTrue(app.staticTexts["pageIndicator"].waitForExistence(timeout: 40))
        snap(app, "14-pdf")

        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("revenue")
        let count = app.staticTexts["matchCount"]
        XCTAssertTrue(count.waitForExistence(timeout: 20))
        let found = NSPredicate(format: "label CONTAINS ' of '")
        expectation(for: found, evaluatedWith: count)
        waitForExpectations(timeout: 40)
        snap(app, "15-pdf-search")
        dismissSearch(app)

        app.buttons["bookmarksButton"].tap()
        XCTAssertTrue(app.buttons["addBookmark"].waitForExistence(timeout: 20))
        XCTAssertEqual(app.buttons.matching(identifier: "bookmarkRow").count, 1, "Sample bookmark")
        app.buttons["addBookmark"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "bookmarkRow").element(boundBy: 1).waitForExistence(timeout: 20))
        snap(app, "16-bookmarks")
        app.buttons["bookmarksDone"].tap()
    }

    func testQuickLookAndWebViewers() {
        let app = launch()
        open(app, "Trail Guide")
        XCTAssertTrue(app.buttons["moreMenu"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["Quick Look"].waitForExistence(timeout: 20))
        sleep(2)
        snap(app, "17-html-web")
        app.buttons["Quick Look"].tap()
        sleep(2)
        snap(app, "18-html-quicklook")
        back(app)

        XCTAssertTrue(app.buttons["continueReading"].waitForExistence(timeout: 40), "Back in the library")
        open(app, "Monthly Budget")
        XCTAssertTrue(app.navigationBars["Monthly Budget"].waitForExistence(timeout: 40))
        XCTAssertTrue(app.buttons["moreMenu"].exists)
        XCTAssertTrue(app.buttons["Web"].exists, "Display mode picker")
        sleep(2)
        snap(app, "19-csv-quicklook")
    }

    func testProFeaturesLockedOnFree() {
        let app = launch()
        app.buttons["proButton"].tap()
        expectPaywall(app)
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-docreader_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-docreader_lifetime"].exists)
        snap(app, "20-paywall")
        closePaywall(app)

        open(app, "Welcome to Doc Reader")
        XCTAssertTrue(app.buttons["readAloudButton"].waitForExistence(timeout: 40))
        app.buttons["readAloudButton"].tap()
        expectPaywall(app)
        closePaywall(app)

        app.buttons["moreMenu"].tap()
        XCTAssertTrue(app.buttons["Convert to PDF"].waitForExistence(timeout: 20))
        app.buttons["Convert to PDF"].tap()
        expectPaywall(app)
        closePaywall(app)
        back(app)

        reveal(app, "Trail Guide").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Tags"].waitForExistence(timeout: 20))
        app.buttons["Tags"].tap()
        expectPaywall(app)
        closePaywall(app)
    }

    func testDeleteAsksForConfirmation() {
        let app = launch()
        reveal(app, "Trail Guide").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete “Trail Guide'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 20))
        snap(app, "21-delete-confirm")
        confirm.tap()
        XCTAssertTrue(row(app, "Trail Guide").waitForNonExistence(timeout: 20))
    }

    // MARK: - Pro

    func testReadAloudAndVoiceForPro() {
        let app = launch(pro: true)
        open(app, "Welcome to Doc Reader")
        XCTAssertTrue(app.buttons["readAloudButton"].waitForExistence(timeout: 40))
        app.buttons["readAloudButton"].tap()
        XCTAssertTrue(app.buttons["listenPlay"].waitForExistence(timeout: 40), "Read aloud opens the player")
        app.buttons["listenPlay"].tap()
        let progress = app.staticTexts["listenProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 20))
        XCTAssertTrue(progress.label.hasPrefix("Sentence "), "Unexpected: \(progress.label)")
        snap(app, "22a-listen")
        app.buttons["listenForward"].tap()
        XCTAssertFalse(progress.label.hasPrefix("Sentence 1 of"), "Skipped ahead: \(progress.label)")
        app.buttons["listenClose"].tap()
        XCTAssertTrue(element(app, "readAloudBar").waitForExistence(timeout: 20), "Reading goes on in the document")
        XCTAssertTrue(app.buttons["pauseSpeech"].exists)
        snap(app, "22-read-aloud")

        app.buttons["voiceButton"].tap()
        XCTAssertTrue(app.buttons["voiceAutomatic"].waitForExistence(timeout: 20))
        snap(app, "23-voices")
        app.buttons["voiceDone"].tap()

        XCTAssertTrue(app.buttons["stopSpeech"].waitForExistence(timeout: 20))
        app.buttons["stopSpeech"].tap()
        XCTAssertFalse(element(app, "readAloudBar").waitForExistence(timeout: 2))
    }

    func testListenFromHomeForPro() {
        let app = launch(pro: true)
        XCTAssertTrue(app.buttons["continueListen"].waitForExistence(timeout: 40))
        app.buttons["continueListen"].tap()
        XCTAssertTrue(app.buttons["listenPlay"].waitForExistence(timeout: 40), "The player opens by itself")
        XCTAssertTrue(app.staticTexts["Reading Notes"].exists)
        app.buttons["listenStop"].tap()
        XCTAssertTrue(app.buttons["readAloudButton"].waitForExistence(timeout: 20), "Stop returns to the document")
    }

    func testSepiaThemeForPro() {
        let app = launch(pro: true)
        open(app, "The Lighthouse Keeper")
        XCTAssertTrue(app.buttons["readerSettingsButton"].waitForExistence(timeout: 40))
        app.buttons["readerSettingsButton"].tap()
        XCTAssertTrue(app.buttons["theme-sepia"].waitForExistence(timeout: 20))
        app.buttons["theme-sepia"].tap()
        XCTAssertFalse(app.staticTexts["Doc Reader Pro"].waitForExistence(timeout: 1))
        app.buttons["readerSettingsDone"].tap()
        snap(app, "24-reader-sepia")
    }

    func testConvertToPDFForPro() {
        let app = launch(pro: true)
        open(app, "Trail Guide")
        XCTAssertTrue(app.buttons["moreMenu"].waitForExistence(timeout: 40))
        app.buttons["moreMenu"].tap()
        app.buttons["Convert to PDF"].tap()
        let save = app.buttons["saveConvertedButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 40), "Conversion did not finish")
        snap(app, "25-converted")
        save.tap()
        XCTAssertTrue(element(app, "savedLabel").waitForExistence(timeout: 20))
    }

    func testTagsAndFoldersForPro() {
        let app = launch(pro: true)
        reveal(app, "Welcome to Doc Reader").press(forDuration: 1.2)
        app.buttons["Tags"].tap()
        XCTAssertTrue(app.buttons["tag-red"].waitForExistence(timeout: 20))
        app.buttons["tag-red"].tap()
        snap(app, "26-tags")
        app.buttons["tagsDone"].tap()
        app.swipeDown()
        XCTAssertTrue(app.buttons["tagFilter-red"].waitForExistence(timeout: 20))
        app.buttons["tagFilter-red"].tap()
        XCTAssertTrue(row(app, "Welcome to Doc Reader").waitForExistence(timeout: 20))
        XCTAssertFalse(row(app, "Trail Guide").exists)
        snap(app, "27-tag-filter")
        app.buttons["tagFilter-red"].tap()

        app.buttons["tab-Folders"].tap()
        let newFolder = app.buttons["newFolderButton"]
        XCTAssertTrue(newFolder.waitForExistence(timeout: 20))
        newFolder.tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.typeText("Travel")
        app.alerts.buttons["Create"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'folderRow' AND label CONTAINS 'Travel'")).firstMatch
            .waitForExistence(timeout: 20))
        snap(app, "28-new-folder")
    }
}
