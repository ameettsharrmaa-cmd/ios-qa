import XCTest

/// End-to-end QA on the simulator, with a screenshot of every screen, dialog and sheet.
/// The simulator has no camera: `-sampleScan` makes the scanner, the gallery import, the OCR picker and the
/// QR camera deliver invented generated content. The real camera and photo picker need an iPhone.
final class ScanlyAndroidUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// `reset: false` is a second start of the same installed app: nothing is wiped and nothing is seeded.
    private func launch(sample: Bool = true, onboarding: Bool = false, real: Bool = false,
                        reset: Bool = true, next: Bool = false, help: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments: [String] = []
        if reset { arguments.append("-resetData") }
        arguments.append(contentsOf: ["-sampleScan", "-noExternal", "-hangLog"])
        if sample { arguments.append("-sampleData") }
        // "What next?" opens over every new document; its own tests ask for it, the others go straight on.
        if !next { arguments.append("-quietDocs") }
        // The printer steps come before the first print; their own test asks for them.
        if !help { arguments.append(contentsOf: ["-print_help_seen", "YES"]) }
        if !onboarding { arguments.append("-skipOnboarding") }
        if real { arguments.append("-realDocs") }
        arguments.append(contentsOf: extra)
        app.launchArguments += arguments
        app.launch()
        return app
    }

    /// Where the app stood when it gave no answer, if that happened (App/HangLog.swift).
    override func tearDown() {
        let path = "/tmp/scanly-hang.txt"
        if let text = try? String(contentsOfFile: path, encoding: .utf8), text.contains("HANG") {
            print("HANGLOG \(name)\n\(text.prefix(60000))\nHANGLOG END")
            let note = XCTAttachment(string: text)
            note.name = "hang-log"
            note.lifetime = .keepAlways
            add(note)
        }
        try? FileManager.default.removeItem(atPath: path)
        super.tearDown()
    }

    private func waitValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 40,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected value \"\(value)\", found \"\(element.exists ? (element.value as? String ?? "") : "(missing)")\"",
                       file: file, line: line)
    }

    /// Waits (no fixed pause) until the field holds one of these texts; returns what it holds at the end.
    private func fieldValue(_ field: XCUIElement, becomes wanted: [String], timeout: TimeInterval = 6) -> String {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value IN %@", wanted), object: field)
        _ = XCTWaiter.wait(for: [reached], timeout: timeout)
        return field.value as? String ?? ""
    }

    /// Types into the search field (Home and Documents share it) and closes the keyboard.
    /// Keys can get lost on a slow Mac, so the field is read back and typed again when it holds something else.
    private func search(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no search field", file: file, line: line)
        var value: String = field.value as? String ?? ""
        var tries = 0
        while value != text && tries < 4 {
            if !(value.isEmpty || value == "Search documents") {
                clearSearch(app, value.count, file: file, line: line)
            }
            field.tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 8)
            field.typeText(text)
            value = fieldValue(field, becomes: [text])
            tries += 1
        }
        XCTAssertEqual(value, text, "the search field holds the typed text", file: file, line: line)
        if app.keyboards.firstMatch.exists { field.typeText("\n") }
    }

    /// Empties the search field again (`count` characters) and closes the keyboard.
    private func clearSearch(_ app: XCUIApplication, _ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no search field", file: file, line: line)
        // On a slow Mac the first keys can be lost while the keyboard is still coming up, so: wait for it, delete
        // what the field really holds, look again, and try a few times.
        var left: String = field.value as? String ?? ""
        var tries = 0
        while !(left.isEmpty || left == "Search documents") && tries < 4 {
            field.coordinate(withNormalizedOffset: CGVector(dx: 0.97, dy: 0.5)).tap()
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 8)
            field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: max(left.count, count) + 2))
            left = fieldValue(field, becomes: ["", "Search documents"])
            tries += 1
        }
        if app.keyboards.firstMatch.exists { field.typeText("\n") }
        XCTAssertTrue(left.isEmpty || left == "Search documents", "the search field is empty again, not \"\(left)\"", file: file, line: line)
    }

    /// Two strokes on the signature pad.
    private func drawSignature(_ app: XCUIApplication) {
        let canvas = need(app, "signatureCanvas")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.6))
        start.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.65)))
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Any element with this identifier.
    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @discardableResult
    private func need(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(id)", file: file, line: line)
        return element
    }

    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        need(app, id, file: file, line: line).tap()
    }

    private func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS[c] %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected \"\(text)\" in \"\(element.exists ? element.label : "(missing)")\"", file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, "still on screen", file: file, line: line)
    }

    private func waitEnabled(_ element: XCUIElement, timeout: TimeInterval = 40, file: StaticString = #filePath, line: UInt = #line) {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: timeout), .completed, "not enabled", file: file, line: line)
    }

    private func waitCount(_ query: XCUIElementQuery, _ count: Int, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let reached = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == \(count)"), object: query)
        XCTAssertEqual(XCTWaiter.wait(for: [reached], timeout: timeout), .completed,
                       "expected \(count), found \(query.count)", file: file, line: line)
    }

    private func toast(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let element = need(app, "toast", file: file, line: line)
        waitLabel(element, contains: text, file: file, line: line)
    }

    /// Opens a menu button (a row's "more", the document's "more", the Add page tile) and picks an entry.
    private func choose(_ app: XCUIApplication, menu id: String, _ item: String,
                        file: StaticString = #filePath, line: UInt = #line) {
        let menu = app.buttons.matching(identifier: id).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 20), "missing \(id)", file: file, line: line)
        menu.tap()
        let entry = app.buttons[item]
        XCTAssertTrue(entry.waitForExistence(timeout: 20), "no menu entry \(item)", file: file, line: line)
        entry.tap()
    }

    /// The six tool tiles of Home, row by row.
    private static let toolTiles = ["tool-import", "tool-ocr", "tool-qr", "tool-signature", "tool-watermark", "tool-compress"]

    private func cards(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "docCard")
    }

    private func pages(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(identifier: "pageCard")
    }

    private func openDoc(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let card = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "docCard", name)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 40), "no card \(name)", file: file, line: line)
        card.tap()
        waitLabel(need(app, "screenTitle", file: file, line: line), contains: name, file: file, line: line)
    }

    private func shareSheetShown(_ app: XCUIApplication) -> Bool {
        app.otherElements["ActivityListView"].waitForExistence(timeout: 40)
            || app.buttons["Copy"].waitForExistence(timeout: 20) || app.cells["Copy"].exists
    }

    /// Swipes a row of buttons until this one can be tapped.
    private func reach(_ app: XCUIApplication, _ element: XCUIElement) {
        // A chip that is half off the screen cannot be asked whether it can be tapped, so its frame decides.
        let screen: CGRect = app.windows.firstMatch.frame
        var tries = 0
        while tries < 6 {
            let frame: CGRect = element.frame
            if !frame.isEmpty && frame.minX >= 4 && frame.maxX <= screen.maxX - 4 { return }
            let y: CGFloat = min(max(frame.midY / max(screen.height, 1), 0.05), 0.95)
            let toLeft: Bool = frame.maxX > screen.maxX - 4
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: toLeft ? 0.8 : 0.2, dy: y))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: toLeft ? 0.3 : 0.7, dy: y))
            from.press(forDuration: 0.05, thenDragTo: to)
            tries += 1
        }
    }

    // MARK: 1. First start

    func testOnboardingThenEmptyHome() {
        let app = launch(sample: false, onboarding: true)
        let next = need(app, "onboardingNext", timeout: 40)
        XCTAssertTrue(app.staticTexts["Scan paper into clean PDFs"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Auto edges"].exists, "the first page lists what the app does")
        XCTAssertEqual(next.label, "Next")
        snap(app, "01-onboarding-1")
        // The pages can be swiped as well: one swipe, then one tap on Next, reaches the last page.
        app.swipeLeft()
        XCTAssertTrue(app.staticTexts["Edit & export"].waitForExistence(timeout: 20))
        snap(app, "02-onboarding-2")
        next.tap()
        XCTAssertTrue(app.staticTexts["OCR & QR tools"].waitForExistence(timeout: 20))
        waitLabel(next, contains: "Get started")
        snap(app, "03-onboarding-3")
        next.tap()

        // Home comes right after onboarding: title, the search field and the six tool tiles. No "Last scan" yet.
        XCTAssertTrue(need(app, "homeTitle").exists)
        XCTAssertTrue(el(app, "homeTagline").exists)
        XCTAssertTrue(app.textFields["searchField"].exists)
        for id in Self.toolTiles {
            XCTAssertTrue(el(app, id).exists, "missing tile \(id)")
        }
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "tool-")).count, 6, "six tool tiles")
        // Every tile is a square of the same size, in two straight rows with the same gap, as wide as the card above.
        let frames = Self.toolTiles.map { el(app, $0).frame }
        for (index, frame) in frames.enumerated() {
            XCTAssertEqual(frame.width, frame.height, accuracy: 1, "tile \(index) is not a square")
            XCTAssertEqual(frame.width, frames[0].width, accuracy: 1, "tile \(index) has another size")
            XCTAssertEqual(frame.minX, frames[index % 3].minX, accuracy: 1, "tile \(index) is out of its column")
            XCTAssertEqual(frame.minY, frames[index / 3 * 3].minY, accuracy: 1, "tile \(index) is out of its row")
        }
        XCTAssertEqual(frames[1].minX - frames[0].maxX, frames[2].minX - frames[1].maxX, accuracy: 1, "gaps between columns")
        XCTAssertEqual(frames[1].minX - frames[0].maxX, frames[3].minY - frames[0].maxY, accuracy: 1, "gap between rows")
        let hero = el(app, "heroScan").frame
        XCTAssertEqual(hero.minX, frames[0].minX, accuracy: 1, "left edge")
        XCTAssertEqual(hero.maxX, frames[2].maxX, accuracy: 1, "right edge")
        XCTAssertFalse(el(app, "lastScanCard").exists, "no Last scan card without documents")
        XCTAssertFalse(el(app, "tab-Tools").exists, "the Tools tab is gone")
        snap(app, "06-home-empty")
        tap(app, "tab-Documents")
        waitLabel(need(app, "emptyMessage"), contains: "No documents yet.")
        waitLabel(need(app, "docCount"), contains: "0 files on this iPhone")
        XCTAssertTrue(el(app, "scanFab").exists)
        snap(app, "06b-documents-empty")
        tap(app, "tab-Favorites")
        waitLabel(need(app, "emptyMessage"), contains: "No favorites yet.")
        snap(app, "07-favorites-empty")
    }

    func testOnboardingSkipThenImportAndEmptyDocument() {
        let app = launch(sample: false, onboarding: true)
        tap(app, "onboardingSkip")
        XCTAssertTrue(need(app, "tab-Home").exists)
        tap(app, "tab-Documents")
        waitLabel(need(app, "emptyMessage"), contains: "Tap + to start a scan.")
        tap(app, "tab-Home")

        // Import from the Home tile, then empty the document again.
        tap(app, "tool-import")
        tap(app, "source-photos")
        waitCount(pages(app), 2)
        // Delete both pages: the empty text shows and sharing says why it can't.
        for left in [1, 0] {
            app.buttons.matching(identifier: "pageDelete").firstMatch.tap()
            tap(app, "dialogConfirm")
            waitCount(pages(app), left)
        }
        XCTAssertTrue(need(app, "noPagesText").exists)
        snap(app, "19-document-empty")
        tap(app, "actionSharePdf")
        toast(app, "This document has no pages yet")
        snap(app, "20-no-pages-toast")
        // Scan from the document's own bottom bar fills it again.
        tap(app, "actionScan")
        waitCount(pages(app), 3)
        XCTAssertFalse(el(app, "noPagesText").exists)
    }

    // MARK: 2. Library

    func testLibraryRenameDeleteAndSearch() {
        let app = launch()
        tap(app, "tab-Documents")
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))
        waitCount(cards(app), 3)
        XCTAssertTrue(need(app, "documentsTitle").exists)
        waitLabel(need(app, "docCount"), contains: "3 files on this iPhone")
        XCTAssertEqual(cards(app).element(boundBy: 0).label, "Invoice 1042", "newest first")
        waitLabel(app.staticTexts.matching(identifier: "docMeta").element(boundBy: 1), contains: "2 pages")
        snap(app, "08-home-library")

        let menus = app.buttons.matching(identifier: "docMenu")
        XCTAssertTrue(menus.firstMatch.waitForExistence(timeout: 20))
        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 20))
        snap(app, "09-card-menu")
        app.buttons["Rename"].tap()
        waitLabel(need(app, "dialogTitle"), contains: "Rename")
        let field = app.textFields["renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        // Keys typed while the keyboard is still coming up can get lost on a slow Mac: read back, type again.
        var tries = 0
        while !(field.value as? String ?? "").contains("X9") && tries < 4 {
            _ = app.keyboards.firstMatch.waitForExistence(timeout: 8)
            field.typeText(" X9")
            _ = fieldValue(field, becomes: ["Invoice 1042 X9"])
            tries += 1
        }
        XCTAssertEqual(field.value as? String, "Invoice 1042 X9", "the typed text is in the field")
        snap(app, "10-rename-dialog")
        // To the home screen and back: the dialog and the typed text are still there.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        XCTAssertTrue((field.value as? String ?? "").contains("X9"), "typed text survived the background")
        tap(app, "dialogConfirm")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "docCard", "X9"))
            .firstMatch.waitForExistence(timeout: 20))

        // An empty name is not accepted: Save does nothing, Cancel keeps the old name.
        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 20))
        app.buttons["Rename"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 24))
        tap(app, "dialogConfirm")
        XCTAssertTrue(el(app, "dialogTitle").exists, "an empty name must not close the dialog")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "docCard", "X9"))
            .firstMatch.exists, "Cancel keeps the name")

        // A tap beside a dialog closes it without doing anything.
        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        XCTAssertTrue(need(app, "dialogTitle").exists)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        waitGone(el(app, "dialogTitle"))
        waitCount(cards(app), 3)

        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        waitLabel(need(app, "dialogTitle"), contains: "Delete document?")
        waitLabel(need(app, "dialogText"), contains: "and all its pages will be permanently deleted.")
        snap(app, "11-delete-document-dialog")
        tap(app, "dialogCancel")
        waitCount(cards(app), 3)
        menus.firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        tap(app, "dialogConfirm")
        waitCount(cards(app), 2)
        waitLabel(need(app, "docCount"), contains: "2 files on this iPhone")

        search(app, "receipt")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Cafe receipt")
        // The count line is about the library, not about the search.
        waitLabel(need(app, "docCount"), contains: "2 files on this iPhone")
        snap(app, "12-search")
        search(app, "receiptzz")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"receiptzz\".")
        snap(app, "13-search-empty")
        clearSearch(app, 9)
        waitCount(cards(app), 2)

        // Typing in Home's search field goes to Documents with that text; the text is shared by both tabs.
        tap(app, "tab-Home")
        XCTAssertTrue(need(app, "homeTitle").exists)
        search(app, "meet")
        XCTAssertTrue(need(app, "documentsTitle").exists, "typing on Home opens Documents")
        XCTAssertFalse(el(app, "homeTitle").exists)
        XCTAssertEqual(app.textFields["searchField"].value as? String, "meet")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Meeting notes")
        snap(app, "13b-home-search-opens-documents")
        tap(app, "tab-Home")
        XCTAssertEqual(app.textFields["searchField"].value as? String, "meet", "Home shows the same search text")
        tap(app, "tab-Documents")
        clearSearch(app, 4)
        waitCount(cards(app), 2)
    }

    func testFavorites() {
        let app = launch()
        tap(app, "tab-Documents")
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))
        // The name beside the picture opens the document too.
        app.staticTexts.matching(identifier: "docName").firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Invoice 1042")
        tap(app, "backButton")
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Invoice 1042")
        waitLabel(need(app, "favCount"), contains: "1 starred document")
        waitLabel(need(app, "favHint"), contains: "Tap the star on a document to pin it here.")
        snap(app, "14-favorites")
        // Taking the star away empties the tab.
        app.buttons.matching(identifier: "docStar").firstMatch.tap()
        waitLabel(need(app, "emptyMessage"), contains: "Tap the star on a document to pin it here.")
        waitLabel(need(app, "favCount"), contains: "0 starred documents")

        tap(app, "tab-Documents")
        waitCount(cards(app), 3)
        let stars = app.buttons.matching(identifier: "docStar")
        XCTAssertEqual(stars.element(boundBy: 1).label, "Add to favorites")
        stars.element(boundBy: 1).tap()
        waitLabel(stars.element(boundBy: 1), contains: "Remove from favorites")
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Meeting notes")
    }

    // MARK: 3. Scan, pages, document

    func testScanImportPagesRenameAndDelete() {
        let app = launch(sample: false)
        XCTAssertTrue(need(app, "homeTitle").exists)
        XCTAssertFalse(el(app, "lastScanCard").exists, "nothing scanned yet")
        // The "+" of the Documents tab starts a scan.
        tap(app, "tab-Documents")
        tap(app, "scanFab")
        tap(app, "source-camera")
        // The scan becomes a document named "Scan <date>" and opens.
        waitLabel(need(app, "screenTitle"), contains: "Scan ")
        waitCount(pages(app), 3)
        waitLabel(need(app, "docDetailMeta"), contains: "3 pages")
        snap(app, "15-document-after-scan")

        // (The page grid only builds the rows on screen, so the counts stay small here.)
        app.buttons.matching(identifier: "pageDelete").firstMatch.tap()
        waitLabel(need(app, "dialogTitle"), contains: "Delete page?")
        waitLabel(need(app, "dialogText"), contains: "This page will be permanently deleted.")
        snap(app, "16-delete-page-dialog")
        tap(app, "dialogCancel")
        waitCount(pages(app), 3)
        app.buttons.matching(identifier: "pageDelete").firstMatch.tap()
        tap(app, "dialogConfirm")
        waitCount(pages(app), 2)

        tap(app, "actionImport")
        tap(app, "source-photos")
        waitCount(pages(app), 4)
        snap(app, "17-document-more-pages")

        let star = need(app, "docFavorite")
        XCTAssertEqual(star.value as? String, "off")
        star.tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "on"), object: star)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 20), .completed)

        choose(app, menu: "docMore", "Rename")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        choose(app, menu: "docMore", "Rename")
        let field = app.textFields["renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(" Q7")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "screenTitle"), contains: "Q7")

        tap(app, "backButton")
        waitCount(cards(app), 1)
        waitLabel(app.staticTexts.matching(identifier: "docMeta").firstMatch, contains: "4 pages")
        waitLabel(need(app, "docCount"), contains: "1 file on this iPhone")
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)

        // Home now shows the scan as "Last scan"; the card opens the document, "All documents" the list.
        tap(app, "tab-Home")
        let last = need(app, "lastScanCard")
        waitLabel(last, contains: "Scan ")
        waitLabel(last, contains: "Q7")
        waitLabel(last, contains: "4 pages")
        snap(app, "17b-home-last-scan")
        last.tap()
        waitLabel(need(app, "screenTitle"), contains: "Q7")
        waitCount(pages(app), 4)
        tap(app, "backButton")
        XCTAssertTrue(need(app, "homeTitle").exists)
        tap(app, "allDocuments")
        XCTAssertTrue(need(app, "documentsTitle").exists, "All documents opens the Documents tab")
        waitCount(cards(app), 1)

        cards(app).firstMatch.tap()
        choose(app, menu: "docMore", "Delete")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        waitCount(pages(app), 4)
        choose(app, menu: "docMore", "Delete")
        waitLabel(need(app, "dialogText"), contains: "This document and all its pages will be permanently deleted.")
        snap(app, "18-delete-from-document")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "emptyMessage"), contains: "No documents yet.")
        waitLabel(need(app, "docCount"), contains: "0 files on this iPhone")
        tap(app, "tab-Home")
        XCTAssertTrue(need(app, "homeTitle").exists)
        XCTAssertFalse(el(app, "lastScanCard").exists, "the Last scan card goes with the last document")
    }

    /// The menu of a new scan stays open until something is chosen, also while the star and other work finish.
    func testDocumentMenuStaysOpen() {
        let app = launch()
        tap(app, "barScan")
        XCTAssertTrue(need(app, "docMore").exists)
        for round in 1...2 {
            tap(app, "docFavorite")
            app.buttons.matching(identifier: "docMore").firstMatch.tap()
            let delete = app.buttons["Delete"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 20), "the menu did not open, round \(round)")
            let end = Date().addingTimeInterval(40)
            while Date() < end {
                XCTAssertTrue(delete.exists, "the menu closed by itself, round \(round)")
                RunLoop.current.run(until: Date().addingTimeInterval(1))
            }
            delete.tap()
            tap(app, "dialogCancel")
            waitGone(el(app, "dialogTitle"))
        }
    }

    /// Leaving a document while its PDF is being made: the share screen must not open later over Home.
    func testShareDoesNotOpenAfterLeaving() {
        let app = launch()
        tap(app, "barScan")
        waitCount(pages(app), 3)
        tap(app, "actionSharePdf")
        tap(app, "dialogConfirm")
        tap(app, "backButton")
        XCTAssertTrue(need(app, "homeTitle").exists)
        let end = Date().addingTimeInterval(90)
        while Date() < end {
            XCTAssertFalse(app.otherElements["ActivityListView"].exists, "the share screen opened over Home")
            RunLoop.current.run(until: Date().addingTimeInterval(2))
        }
        tap(app, "heroScan")
        XCTAssertTrue(need(app, "source-camera").exists)
    }

    /// The row menu, again and again: "Delete" must always bring up its question.
    func testRowMenuManyTimes() {
        let app = launch()
        tap(app, "tab-Documents")
        for round in 1...40 {
            app.buttons.matching(identifier: "docMenu").firstMatch.tap()
            let delete = app.buttons["Delete"].firstMatch
            XCTAssertTrue(delete.waitForExistence(timeout: 20), "the menu did not open, round \(round)")
            delete.tap()
            XCTAssertTrue(el(app, "dialogTitle").waitForExistence(timeout: 20), "no question after Delete, round \(round)")
            tap(app, "dialogCancel")
            waitGone(el(app, "dialogTitle"))
        }
        waitCount(cards(app), 3)
    }

    // MARK: 4. Page editor

    func testPageEditorFiltersAndRotate() {
        let app = launch()
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        waitCount(pages(app), 2)
        snap(app, "21-document")
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        XCTAssertTrue(need(app, "pageImage").exists)
        waitLabel(need(app, "pageCounter"), contains: "Page 1 of 2")
        let rotate = need(app, "rotateButton")
        snap(app, "22-page-editor")

        for filter in ["original", "grayscale", "magicColor", "bwSharp", "bwClean"] {
            let chip = need(app, "filter-\(filter)")
            reach(app, chip)
            XCTAssertFalse(chip.isSelected, "\(filter) has no ring before it is tapped")
            chip.tap()
            waitEnabled(rotate)
            XCTAssertTrue(chip.isSelected, "\(filter) has the ring after it was applied")
            if filter == "bwSharp" { snap(app, "23-page-after-bw-sharp") }
        }
        rotate.tap()
        waitEnabled(rotate)
        snap(app, "24-page-rotated")

        // Without a saved signature, Sign opens the pad; Back returns to the page.
        tap(app, "signButton")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        tap(app, "backButton")
        waitLabel(need(app, "screenTitle"), contains: "Edit page")

        // Delete in the editor asks first; Cancel keeps the page, Delete goes back to the document without it.
        tap(app, "pageEditorDelete")
        waitLabel(need(app, "dialogTitle"), contains: "Delete page?")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "backButton")
        waitCount(pages(app), 2)
        pages(app).element(boundBy: 1).tap()
        waitLabel(need(app, "pageCounter"), contains: "Page 2 of 2")
        tap(app, "pageEditorDelete")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "screenTitle"), contains: "Meeting notes")
        waitCount(pages(app), 1)
        waitLabel(need(app, "docDetailMeta"), contains: "1 page")

        // The dashed "Add page" tile offers the camera, the photo library and Files.
        choose(app, menu: "addPage", "Import images")
        waitCount(pages(app), 3)
        snap(app, "24b-document-add-page")

        tap(app, "actionShareJpg")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "30-share-jpg")
    }

    // MARK: 5. Export

    func testExportDialogSharesPdf() {
        let app = launch()
        tap(app, "tab-Documents")
        openDoc(app, "Invoice 1042")
        tap(app, "actionSharePdf")
        waitLabel(need(app, "dialogTitle"), contains: "Export PDF")
        waitLabel(need(app, "exportFileName"), contains: "Invoice 1042.pdf")
        XCTAssertEqual(need(app, "watermarkCheck").value as? String, "off")
        XCTAssertEqual(need(app, "passwordCheck").value as? String, "off")
        XCTAssertFalse(app.staticTexts["PRO"].exists, "nothing is locked")
        snap(app, "25-export-dialog")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))

        tap(app, "actionSharePdf")
        tap(app, "dialogConfirm")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "27-share-pdf")
    }

    func testExportWithWatermarkAndPassword() {
        let app = launch()
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        tap(app, "actionSharePdf")
        let watermark = need(app, "watermarkCheck")
        watermark.tap()
        let markField = app.textFields["watermarkField"]
        XCTAssertTrue(markField.waitForExistence(timeout: 20))
        XCTAssertEqual(markField.value as? String, "CONFIDENTIAL")
        // Unticking hides the field again; ticking brings it back.
        watermark.tap()
        waitGone(markField)
        XCTAssertEqual(watermark.value as? String, "off")
        watermark.tap()
        XCTAssertTrue(markField.waitForExistence(timeout: 20))
        tap(app, "passwordCheck")
        let passwordField = app.textFields["passwordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 20))
        passwordField.tap()
        passwordField.typeText("s3cret\n")
        XCTAssertEqual(watermark.value as? String, "on")
        snap(app, "28-export-dialog-options")
        tap(app, "dialogConfirm")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "29-share-protected-pdf")
    }

    // MARK: 6. Signature

    func testToolsAndSignature() {
        let app = launch()
        tap(app, "tool-watermark")
        waitLabel(need(app, "screenTitle"), contains: "Protect PDF")
        snap(app, "44-protect-from-home")
        tap(app, "backButton")
        // The Signature tool opens the pad; Back leaves it without saving.
        tap(app, "tool-signature")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        tap(app, "backButton")
        XCTAssertTrue(need(app, "tool-signature").exists)
        tap(app, "tab-Documents")

        // No signature yet: Sign in the editor opens the pad.
        openDoc(app, "Invoice 1042")
        pages(app).firstMatch.tap()
        tap(app, "signButton")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        let save = need(app, "signatureSave")
        XCTAssertFalse(save.isEnabled, "nothing drawn yet")
        let canvas = need(app, "signatureCanvas")
        let start = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.6))
        drawSignature(app)
        waitEnabled(save)
        snap(app, "31-signature-pad")
        tap(app, "signatureClear")
        XCTAssertFalse(save.isEnabled, "Clear empties the box")
        start.press(forDuration: 0.05, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4)))
        waitEnabled(save)
        save.tap()

        // Back in the editor: now Sign shows the saved signature over the page.
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "signButton")
        XCTAssertTrue(need(app, "signaturePreview").exists)
        // Cancel leaves the page as it is; Sign starts again in the middle.
        tap(app, "signCancel")
        XCTAssertTrue(need(app, "rotateButton").exists)
        XCTAssertFalse(el(app, "signaturePreview").exists)
        tap(app, "signButton")
        let preview = need(app, "signaturePreview")
        waitValue(preview, "centre")
        // A drag over the page moves the signature.
        let image = need(app, "pageImage")
        image.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.1, thenDragTo: image.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.75)))
        waitValue(preview, "moved")
        snap(app, "32-place-signature")
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"))
        XCTAssertFalse(el(app, "signaturePreview").exists)
        snap(app, "33-page-signed")
    }

    // MARK: 6b. The shipped app: everything free

    func testFreeAppHasNoPaywallAndEveryToolOpens() {
        // First start: onboarding ends on Home, with no paywall in between.
        let first = launch(sample: false, onboarding: true)
        tap(first, "onboardingSkip")
        XCTAssertTrue(need(first, "homeTitle", timeout: 40).exists)
        XCTAssertFalse(el(first, "paywallTitle").exists, "the free app never shows the paywall")
        first.terminate()

        let app = launch()
        XCTAssertTrue(need(app, "homeTitle", timeout: 40).exists)
        XCTAssertFalse(el(app, "homePremium").exists, "no Upgrade pill")
        XCTAssertFalse(el(app, "homePremiumActive").exists, "no Premium pill")
        XCTAssertFalse(app.staticTexts["PRO"].exists, "no PRO chip on a tool")
        tap(app, "tool-signature")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        XCTAssertFalse(el(app, "paywallTitle").exists)
        tap(app, "backButton")
        snap(app, "60-free-home")
        tap(app, "tool-watermark")
        waitLabel(need(app, "screenTitle"), contains: "Protect PDF")
        XCTAssertFalse(el(app, "paywallTitle").exists)
        tap(app, "backButton")
        // Sign inside a page opens the pad as well.
        tap(app, "tab-Documents")
        openDoc(app, "Invoice 1042")
        pages(app).firstMatch.tap()
        tap(app, "signButton")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        tap(app, "backButton")
        tap(app, "backButton")
        tap(app, "backButton")
        // Settings: nothing about plans or purchases.
        tap(app, "tab-Settings")
        XCTAssertTrue(need(app, "settings-privacy").exists)
        XCTAssertFalse(el(app, "planName").exists)
        XCTAssertFalse(el(app, "upgradeButton").exists)
        XCTAssertFalse(el(app, "settings-restore").exists)
        XCTAssertFalse(el(app, "settings-manage").exists)
        snap(app, "61-free-settings")
    }

    // MARK: 6c. After an edit: Save and Export

    func testPageEditorSaveAndExport() {
        let app = launch()
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        XCTAssertTrue(need(app, "pageSave").exists, "Save is on the editor")
        XCTAssertTrue(need(app, "pageExport").exists, "Export is on the editor")
        tap(app, "filter-grayscale")
        waitEnabled(need(app, "pageSave"))
        snap(app, "62-editor-save-export")
        // Save: the document's PDF goes to the "choose where to save" screen (named here, not opened).
        tap(app, "pageSave")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 240), "the PDF with its text layer was not ready in 4 minutes")
        toast(app, "Saving Meeting notes.pdf to Files")
        tap(app, "backButton")
        waitLabel(need(app, "screenTitle"), contains: "Meeting notes")
        // The document screen says how to edit and saves the PDF to the phone with one tap.
        XCTAssertTrue(need(app, "editHint").exists)
        tap(app, "docSave")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 240), "the PDF with its text layer was not ready in 4 minutes")
        toast(app, "Saving Meeting notes.pdf to Files")
        // Export: the edited page as a PDF in the share sheet.
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "rotateButton")
        waitEnabled(need(app, "pageExport"))
        tap(app, "pageExport")
        _ = app.otherElements["ActivityListView"].waitForExistence(timeout: 240)
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "63-editor-export-share")
    }

    /// The Files "choose where to save" screen is up: it has Save (or Move) and Cancel in its bar.
    private func placePickerShown(_ app: XCUIApplication, ownSaveButtons: Int) -> Bool {
        let saves = app.buttons.matching(NSPredicate(format: "label == %@", "Save"))
        let end = Date().addingTimeInterval(240)
        while Date() < end {
            if saves.count > ownSaveButtons || app.buttons["Move"].exists || app.buttons["Cancel"].exists { return true }
            Thread.sleep(forTimeInterval: 1)
        }
        return false
    }

    /// The real iPhone screen: one tap on Save opens Files' "choose where to save".
    func testSaveOpensThePhonesPlacePicker() {
        let app = launch(extra: ["-realSavePicker"])
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        tap(app, "docSave")
        let picker = placePickerShown(app, ownSaveButtons: 0)
        snap(app, "64-save-place-picker")
        XCTAssertTrue(picker, "The Files save screen did not open from the document")
        XCTAssertFalse(el(app, "toast").exists && el(app, "toast").label.contains("Saving"), "not the test message")
        // The same from the editor's Save, in a fresh start (the Files screen has no fixed way out).
        app.terminate()
        let second = launch(extra: ["-realSavePicker"])
        editorSaveOpensPicker(second)
    }

    private func editorSaveOpensPicker(_ app: XCUIApplication) {
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "pageSave")
        // The editor has its own "Save" button, so the picker counts only with one more, or with Cancel / Move.
        let again = placePickerShown(app, ownSaveButtons: 1)
        snap(app, "65-editor-save-place-picker")
        XCTAssertTrue(again, "The Files save screen did not open from the editor")
    }

    /// "Start scan" offers the camera, the photo library and the phone's folders; each one makes a document.
    func testStartScanOffersCameraPhotosAndFiles() {
        let app = launch(sample: false)
        snap(app, "70-home-new-logo")
        tap(app, "heroScan")
        waitLabel(need(app, "sourceTitle"), contains: "Add a document")
        for id in ["source-camera", "source-photos", "source-files"] {
            XCTAssertTrue(el(app, id).exists, "missing \(id)")
        }
        snap(app, "71-start-scan-sheet")
        tap(app, "source-files")
        // The picked PDF becomes a document with its own name and both pages.
        waitLabel(need(app, "screenTitle"), contains: "Sample contract")
        waitCount(pages(app), 2)
        snap(app, "72-document-from-files")
        // More pages from Files into the same document.
        choose(app, menu: "addPage", "Import from Files")
        waitCount(pages(app), 4)
        tap(app, "docPrint")
        // The PDF with its text layer is made first; four pages take a slow Mac minutes.
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300), "the PDF for the printer was not ready")
        toast(app, "Printing Sample contract.pdf")
        tap(app, "backButton")

        tap(app, "heroScan")
        tap(app, "source-camera")
        waitCount(pages(app), 3)
        tap(app, "backButton")
        // Import has no camera row.
        tap(app, "tool-import")
        waitLabel(need(app, "sourceTitle"), contains: "Import a document")
        XCTAssertFalse(el(app, "source-camera").exists)
        snap(app, "73-import-sheet")
        tap(app, "source-photos")
        waitCount(pages(app), 2)
        tap(app, "backButton")
        tap(app, "tab-Settings")
        XCTAssertTrue(need(app, "brandCard").exists)
        snap(app, "74-settings-new-logo")
    }

    // MARK: What next?

    /// Brings the invented two-page contract in from Files; "What next?" opens over it.
    private func bringContract(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "heroScan", file: file, line: line)
        tap(app, "source-files", file: file, line: line)
        nextShown(app, "Sample contract · 2 pages", file: file, line: line)
    }

    private func nextShown(_ app: XCUIApplication, _ document: String, file: StaticString = #filePath, line: UInt = #line) {
        waitLabel(need(app, "nextTitle", file: file, line: line), contains: "What next?", file: file, line: line)
        waitLabel(need(app, "nextDocument", file: file, line: line), contains: document, file: file, line: line)
    }

    private func closeNext(_ app: XCUIApplication) {
        let top = need(app, "nextTitle").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        waitGone(el(app, "nextTitle"))
    }

    /// The list opens once over every new document (camera, photos, files), and never over an old one.
    func testWhatNextOpensOverNewDocumentsOnly() {
        let app = launch(sample: false, next: true)
        snap(app, "wn-01-home")
        tap(app, "heroScan")
        XCTAssertTrue(need(app, "source-files").exists)
        snap(app, "wn-02-add-a-document")
        tap(app, "source-files")
        nextShown(app, "Sample contract · 2 pages")
        for step in ["edit", "sign", "text", "protect", "compress", "print", "saveOrShare"] {
            XCTAssertTrue(el(app, "next-\(step)").isHittable, "missing or hidden: \(step)")
        }
        snap(app, "wn-03-what-next")
        closeNext(app)
        waitCount(pages(app), 2)
        snap(app, "wn-04-document")
        // Pages added to a document are not a new document.
        tap(app, "actionScan")
        waitCount(pages(app), 5)
        XCTAssertFalse(el(app, "nextTitle").waitForExistence(timeout: 6))
        tap(app, "backButton")
        // Opened again: the document, without the list.
        tap(app, "lastScanCard")
        waitCount(pages(app), 5)
        XCTAssertFalse(el(app, "nextTitle").waitForExistence(timeout: 6))
        tap(app, "backButton")
        tap(app, "heroScan")
        tap(app, "source-camera")
        nextShown(app, "3 pages")
        closeNext(app)
        tap(app, "backButton")
        tap(app, "tool-import")
        tap(app, "source-photos")
        nextShown(app, "2 pages")
    }

    /// Edit, Get the text, Protect and Compress start on the new document without choosing it again.
    func testWhatNextToolsStartOnTheDocument() {
        let app = launch(next: true)
        bringContract(app)
        tap(app, "next-edit")
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        waitLabel(need(app, "pageCounter"), contains: "Page 1 of 2")
        waitEnabled(need(app, "rotateButton"))
        snap(app, "wn-11-edit")
        tap(app, "backButton")
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-text")
        waitLabel(need(app, "ocrText", timeout: 300), contains: "SERVICE AGREEMENT")
        waitLabel(need(app, "ocrText"), contains: "confidential")
        snap(app, "wn-12-text")
        tap(app, "backButton")
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-protect")
        var rows = app.buttons.matching(identifier: "protectDoc")
        waitCount(rows, 1)
        XCTAssertEqual(rows.firstMatch.label, "Sample contract")
        XCTAssertEqual(rows.firstMatch.value as? String, "selected")
        let mark = need(app, "protectWatermark")
        mark.tap()
        mark.typeText("COPY\n")
        waitEnabled(need(app, "protectSave"))
        snap(app, "wn-13-protect")
        tap(app, "protectSave")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300))
        toast(app, "Sample contract protected.pdf")
        tap(app, "protectOther")
        waitCount(rows, 6)
        XCTAssertTrue(el(app, "protectPick").exists)
        tap(app, "backButton")
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-compress")
        rows = app.buttons.matching(identifier: "compressDoc")
        waitCount(rows, 1)
        XCTAssertEqual(rows.firstMatch.value as? String, "selected")
        tap(app, "compress-smallest")
        tap(app, "compressStart")
        waitLabel(need(app, "compressResult", timeout: 300), contains: "% smaller")
        snap(app, "wn-14-compress")
        tap(app, "compressOther")
        waitCount(rows, 7)
    }

    /// Sign: the signature is made first, then it lies on the last page; the next time it is there at once.
    func testWhatNextSign() {
        let app = launch(next: true)
        bringContract(app)
        tap(app, "next-sign")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        // Back without a signature: the page is there, nothing is being placed.
        tap(app, "backButton")
        waitLabel(need(app, "pageCounter"), contains: "Page 2 of 2")
        XCTAssertFalse(el(app, "signApply").exists)
        tap(app, "signButton")
        snap(app, "wn-21-draw-signature")
        tap(app, "signatureImport")
        XCTAssertTrue(need(app, "signaturePreview").exists)
        tap(app, "signCancel")
        tap(app, "backButton")
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-sign")
        waitLabel(need(app, "pageCounter"), contains: "Page 2 of 2")
        XCTAssertTrue(need(app, "signaturePreview").exists, "the saved signature is on the page at once")
        snap(app, "wn-22-sign-page")
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"))
        snap(app, "wn-23-signed")
        tap(app, "backButton")
        waitCount(pages(app), 2)
    }

    /// Sign on a fresh phone: after the signature is saved, it lies on the page without another tap.
    func testWhatNextFirstSignatureGoesOnThePage() {
        let app = launch(next: true)
        bringContract(app)
        tap(app, "next-sign")
        tap(app, "signatureImport")
        XCTAssertTrue(need(app, "signaturePreview").exists, "the new signature is on the page")
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"))
        XCTAssertFalse(el(app, "signApply").exists)
    }

    /// The steps to connect a printer: once before the first print, and any time from Settings.
    func testPrinterHelpOpensOnceAndFromSettings() {
        let app = launch(next: true, help: true)
        bringContract(app)
        tap(app, "next-print")
        waitLabel(need(app, "printerHelpTitle"), contains: "Connect your printer")
        XCTAssertTrue(el(app, "printerHelpPrint").isHittable)
        XCTAssertTrue(el(app, "printerHelpShare").isHittable)
        snap(app, "wn-51-printer-help")
        // Swiped away: nothing prints, and the steps are shown again next time.
        let top = need(app, "printerHelpTitle").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        top.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        waitGone(el(app, "printerHelpTitle"))
        XCTAssertFalse(el(app, "toast").waitForExistence(timeout: 5))
        tap(app, "docPrint")
        tap(app, "printerHelpPrint")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300))
        toast(app, "Printing Sample contract.pdf")
        waitGone(el(app, "toast"))
        // The second time it prints at once.
        tap(app, "docPrint")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300))
        toast(app, "Printing Sample contract.pdf")
        XCTAssertFalse(el(app, "printerHelpTitle").exists)
        tap(app, "backButton")
        tap(app, "tab-Settings")
        snap(app, "wn-52-settings")
        tap(app, "settings-printer")
        XCTAssertTrue(need(app, "printerHelpTitle").exists)
        XCTAssertFalse(el(app, "printerHelpPrint").exists)
        snap(app, "wn-53-printer-help-settings")
        tap(app, "printerHelpClose")
        waitGone(el(app, "printerHelpTitle"))
    }

    /// "Share PDF" in the printer steps: for a printer that has its own app.
    func testPrinterHelpShare() {
        let app = launch(help: true)
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        tap(app, "docPrint")
        tap(app, "printerHelpShare")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
    }

    /// Print, Save and Share JPG name this document's file.
    func testWhatNextPrintSaveShare() {
        let app = launch(next: true)
        bringContract(app)
        tap(app, "next-print")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300))
        toast(app, "Printing Sample contract.pdf")
        waitGone(el(app, "toast"))
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-saveOrShare")
        waitLabel(need(app, "nextTitle"), contains: "Save or share")
        snap(app, "wn-31-save-or-share")
        tap(app, "nextBack")
        waitLabel(need(app, "nextTitle"), contains: "What next?")
        tap(app, "next-saveOrShare")
        tap(app, "next-savePdf")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300))
        toast(app, "Saving Sample contract.pdf to Files")
        waitGone(el(app, "toast"))
        tap(app, "backButton")

        bringContract(app)
        tap(app, "next-saveOrShare")
        tap(app, "next-shareJpg")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
    }

    /// The iPhone's own print, save and share screens open after the list has gone.
    func testWhatNextOpensThePhonesOwnScreens() {
        var app = launch(next: true, extra: ["-realSavePicker"])
        bringContract(app)
        tap(app, "next-print")
        let printer = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'printer' OR label == 'Print Options' OR label == 'Copies'")).firstMatch
        XCTAssertTrue(printer.waitForExistence(timeout: 120), "The print screen did not open")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        snap(app, "wn-41-print")
        app.terminate()
        app = launch(next: true, extra: ["-realSavePicker"])
        bringContract(app)
        tap(app, "next-saveOrShare")
        tap(app, "next-savePdf")
        XCTAssertTrue(placePickerShown(app, ownSaveButtons: 0), "The Files save screen did not open")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        snap(app, "wn-42-save")
        app.terminate()
        app = launch(next: true, extra: ["-realSavePicker"])
        bringContract(app)
        tap(app, "next-saveOrShare")
        tap(app, "next-sharePdf")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        RunLoop.current.run(until: Date().addingTimeInterval(4))
        snap(app, "wn-43-share")
    }

    /// Compress: a document of the app and a PDF from Files both come out smaller, and the sizes are shown.
    func testCompressMakesASmallerPdf() {
        let app = launch()
        tap(app, "tool-compress")
        waitLabel(need(app, "screenTitle"), contains: "Compress PDF")
        let rows = app.buttons.matching(identifier: "compressDoc")
        waitCount(rows, 3)
        snap(app, "76-compress-empty")
        rows.element(boundBy: 0).tap()
        tap(app, "compress-smallest")
        tap(app, "compressStart")
        waitLabel(need(app, "compressResult", timeout: 300), contains: "% smaller")
        snap(app, "77-compress-result")
        tap(app, "compressSave")
        waitLabel(need(app, "toast"), contains: "small.pdf to Files")
        waitGone(el(app, "toast"))
        app.swipeDown()
        app.swipeDown()
        tap(app, "compressPick")
        XCTAssertTrue(need(app, "compressPicked").exists)
        XCTAssertFalse(el(app, "compressResult").exists, "another file starts afresh")
        tap(app, "compressStart")
        waitLabel(need(app, "compressResult", timeout: 300), contains: "% smaller")
        snap(app, "78-compress-pdf-from-files")
        tap(app, "compressShare")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
    }

    /// Print opens the iPhone's own print screen.
    func testPrintOpensThePrintScreen() {
        let app = launch(extra: ["-realSavePicker"])
        tap(app, "tab-Documents")
        openDoc(app, "Meeting notes")
        tap(app, "docPrint")
        let printer = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS[c] 'printer' OR label == 'Print Options' OR label == 'Copies'")).firstMatch
        let shown: Bool = printer.waitForExistence(timeout: 60)
        snap(app, "75-print-screen")
        XCTAssertTrue(shown, "The print screen did not open")
    }

    /// Signature from the gallery: the photo's ink becomes the signature and can be placed on a page.
    func testSignatureImportFromGallery() {
        let app = launch()
        tap(app, "tool-signature")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        XCTAssertFalse(need(app, "signatureSave").isEnabled, "nothing drawn")
        snap(app, "66-signature-pad-with-import")
        tap(app, "signatureImport")
        toast(app, "Signature imported")
        XCTAssertTrue(need(app, "homeTitle").exists, "back on Home")
        tap(app, "tab-Documents")
        openDoc(app, "Invoice 1042")
        pages(app).firstMatch.tap()
        tap(app, "signButton")
        XCTAssertTrue(need(app, "signaturePreview").exists, "the imported signature is on the page")
        XCTAssertTrue(need(app, "signNew").exists, "a new signature can be made from here")
        snap(app, "67-imported-signature-on-page")
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"))
        snap(app, "68-page-signed-with-imported")
    }

    /// Text (OCR) with a PDF: every page is read, the text can be edited, and a searchable PDF is saved.
    func testOcrPdfBecomesSearchablePdf() {
        let app = launch()
        tap(app, "tool-ocr")
        waitLabel(need(app, "screenTitle"), contains: "Extract text")
        let pdf = need(app, "ocrPickPdf")
        XCTAssertEqual(pdf.label, "Pick a PDF")
        pdf.tap()
        let text = need(app, "ocrText", timeout: 300)
        waitLabel(text, contains: "INVOICE")
        waitLabel(text, contains: "MEETING")
        waitLabel(pdf, contains: "Pick another PDF")
        snap(app, "69-ocr-pdf-result")
        // Edit, then Done: the text is shown again.
        tap(app, "ocrEdit")
        XCTAssertTrue(need(app, "ocrEditor").exists)
        snap(app, "70-ocr-edit-text")
        tap(app, "ocrEdit")
        XCTAssertTrue(need(app, "ocrText").exists)
        // Save searchable PDF: goes to "choose where to save" (named here, not opened).
        tap(app, "ocrSavePdf")
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 400), "the searchable PDF was not ready")
        toast(app, "Saving Sample scan searchable.pdf to Files")
    }

    /// Protect: choose a document, give a watermark and a password, save the protected PDF.
    func testProtectToolMakesAProtectedPdf() {
        let app = launch()
        tap(app, "tool-watermark")
        waitLabel(need(app, "screenTitle"), contains: "Protect PDF")
        let save = need(app, "protectSave")
        XCTAssertFalse(save.isEnabled, "nothing chosen yet")
        snap(app, "71-protect-empty")
        let rows = app.buttons.matching(identifier: "protectDoc")
        waitCount(rows, 3)
        rows.element(boundBy: 0).tap()
        XCTAssertFalse(save.isEnabled, "a file alone is not enough")
        let mark = need(app, "protectWatermark")
        mark.tap()
        mark.typeText("COPY")
        let secret = need(app, "protectPassword")
        secret.tap()
        secret.typeText("abc123")
        waitEnabled(save)
        snap(app, "72-protect-filled")
        save.tap()
        XCTAssertTrue(el(app, "toast").waitForExistence(timeout: 300), "the protected PDF was not ready")
        waitLabel(need(app, "toast"), contains: "protected.pdf to Files")
        // A PDF from Files (an invented one stands in for the picker) is protected the same way.
        tap(app, "protectPick")
        XCTAssertTrue(need(app, "protectPicked").exists)
        waitEnabled(save)
        save.tap()
        waitLabel(need(app, "toast", timeout: 300), contains: "Sample invoice protected.pdf to Files", timeout: 300)
    }

    /// Filters do not pile up: Original brings the page back after B&W.
    func testFiltersCanBeUndone() {
        let app = launch()
        tap(app, "tab-Documents")
        openDoc(app, "Invoice 1042")
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "filter-bwSharp")
        toast(app, "B&W Sharp applied")
        waitEnabled(need(app, "rotateButton"))
        tap(app, "filter-original")
        toast(app, "Original applied")
        snap(app, "73-filter-original-back")
    }

    // MARK: 7. Tools

    func testOcrAndQrTools() {
        // Camera refused: the QR screen says why and offers the way to Settings.
        let refused = launch(extra: ["-denyCamera"])
        tap(refused, "tool-qr")
        waitLabel(need(refused, "qrDeniedText"), contains: "Camera permission is required to scan QR codes.")
        snap(refused, "45-qr-permission-needed")
        tap(refused, "qrGrant")
        toast(refused, "Opening app-settings:")
        refused.terminate()

        let app = launch()
        for id in Self.toolTiles {
            XCTAssertTrue(need(app, id).exists)
        }
        // With documents in the library Home shows the newest one as "Last scan".
        waitLabel(need(app, "lastScanCard"), contains: "Invoice 1042")
        snap(app, "34-home-tools")

        tap(app, "tool-ocr")
        waitLabel(need(app, "screenTitle"), contains: "Extract text")
        let pick = need(app, "ocrPick")
        XCTAssertEqual(pick.label, "Pick an image")
        snap(app, "35-ocr-empty")
        pick.tap()
        let text = need(app, "ocrText", timeout: 60)
        waitLabel(text, contains: "INVOICE")
        waitLabel(text, contains: "1042")
        waitLabel(pick, contains: "Pick another image")
        XCTAssertTrue(need(app, "ocrImage").exists)
        waitLabel(need(app, "ocrLines"), contains: "lines")
        snap(app, "36-ocr-result")
        tap(app, "ocrCopy")
        toast(app, "Copied to clipboard")
        tap(app, "backButton")

        tap(app, "tool-qr")
        waitLabel(need(app, "screenTitle"), contains: "QR scanner")
        XCTAssertTrue(need(app, "qrSamplePreview").exists)
        snap(app, "37-qr-camera")
        // The stand-in camera delivers its code by itself after a few seconds, so the pill may already have
        // changed: it exists from the start and ends at "Code detected", together with the result card.
        XCTAssertTrue(need(app, "qrStatus").exists)
        waitLabel(need(app, "qrValue", timeout: 30), contains: "https://example.com/scanly-sample")
        waitLabel(need(app, "qrStatus"), contains: "Code detected")
        XCTAssertFalse(el(app, "qrSamplePreview").exists, "the camera stand-in is gone once a code was found")
        XCTAssertTrue(el(app, "qrOpen").exists, "a link can be opened")
        XCTAssertTrue(el(app, "qrShare").exists)
        snap(app, "38-qr-result")
        tap(app, "qrCopy")
        toast(app, "Copied to clipboard")
        tap(app, "qrOpen")
        toast(app, "Opening https://example.com/scanly-sample")
        tap(app, "qrScanAgain")
        XCTAssertTrue(need(app, "qrSamplePreview").exists)
        let pill: String = need(app, "qrStatus").label
        XCTAssertTrue(["Looking for a code", "Code detected"].contains(pill), "the pill shows one of its two states, not \"\(pill)\"")
        XCTAssertTrue(need(app, "qrValue", timeout: 30).exists)
        waitLabel(need(app, "qrStatus"), contains: "Code detected")
        tap(app, "qrShare")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "39-share-text")
    }

    func testToolsCreateDocumentsAndSettings() {
        let app = launch(sample: false)
        tap(app, "barScan")
        waitCount(pages(app), 3)
        tap(app, "backButton")
        // Back on Home the scan is the "Last scan".
        waitLabel(need(app, "lastScanCard"), contains: "3 pages")
        tap(app, "tool-import")
        tap(app, "source-photos")
        waitCount(pages(app), 2)
        tap(app, "backButton")

        // The import is now the newest document.
        waitLabel(need(app, "lastScanCard"), contains: "2 pages")

        tap(app, "tab-Documents")
        waitCount(cards(app), 2)
        waitLabel(need(app, "docCount"), contains: "2 files on this iPhone")

        tap(app, "tab-Settings")
        XCTAssertTrue(need(app, "settingsTitle").exists)
        waitLabel(need(app, "brandCard"), contains: "All tools are free")
        waitLabel(need(app, "settings-about"), contains: "Version 1.0.0")
        snap(app, "41-settings")
        tap(app, "settings-privacy")
        toast(app, "scanlyandroid-legal/privacy.html")
        tap(app, "settings-terms")
        toast(app, "Opening https://www.apple.com/legal")
        // "About" only shows its text: a tap changes nothing.
        tap(app, "settings-about")
        XCTAssertTrue(need(app, "brandCard").exists)

        // OCR again, picking a second time, then sharing the text.
        tap(app, "tab-Home")
        tap(app, "tool-ocr")
        let pick = need(app, "ocrPick")
        pick.tap()
        waitLabel(need(app, "ocrText", timeout: 60), contains: "INVOICE")
        waitLabel(pick, contains: "Pick another image")
        pick.tap()
        waitLabel(need(app, "ocrText", timeout: 60), contains: "INVOICE")
        tap(app, "ocrShare")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "46-share-ocr-text")
    }

    // MARK: 8. Real pictures inside the running app (-realDocs, CI only)

    /// name, size in pixels, name of the screenshot
    private static let realPictures: [(String, String, String)] = [
        ("Chart", "800 x 600", "gif"),
        ("Drawing", "1200 x 1600", "png"),
        ("Fax", "1000 x 700", "tiff"),
        ("Form page", "1654 x 2339", "jpg-form"),
        ("Old scan", "800 x 600", "bmp"),
        ("Small picture", "640 x 480", "webp"),
        ("Tall photo", "3024 x 4032", "jpg-tall"),
        ("Wide photo", "4032 x 3024", "jpg-wide"),
    ]

    /// Starts with `-realDocs`. The pictures are only in the app on CI: without them the test is skipped.
    private func launchReal() throws -> XCUIApplication {
        let app = launch(sample: false, real: true)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists)
        tap(app, "tab-Documents")
        if !cards(app).firstMatch.waitForExistence(timeout: 20) {
            throw XCTSkip("The real pictures are only added to the app on CI")
        }
        return app
    }

    /// Every real picture format is a document with one page, and opens in the page editor with its real size.
    func testRealPicturesOpenInTheApp() throws {
        let app = try launchReal()
        snap(app, "real-library")
        for (name, size, kind) in Self.realPictures {
            search(app, name)
            waitCount(cards(app), 1)
            XCTAssertEqual(cards(app).firstMatch.label, name)
            waitLabel(app.staticTexts.matching(identifier: "docMeta").firstMatch, contains: "1 page ")
            cards(app).firstMatch.tap()
            waitLabel(need(app, "screenTitle"), contains: name)
            waitCount(pages(app), 1)
            pages(app).firstMatch.tap()
            waitLabel(need(app, "screenTitle"), contains: "Edit page")
            waitValue(need(app, "pageImage"), size)
            snap(app, "real-\(kind)")
            tap(app, "backButton")
            waitCount(pages(app), 1)
            tap(app, "backButton")
            clearSearch(app, name.count)
        }
        search(app, "Locked")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"Locked\".")
    }

    /// The app's features on the real pictures: rename, favourite, delete, rotate, filter, sign, protected PDF.
    func testRealPicturesThroughEveryFeature() throws {
        let app = try launchReal()

        // Rename and favourite the GIF.
        search(app, "Chart")
        waitCount(cards(app), 1)
        app.buttons.matching(identifier: "docMenu").firstMatch.tap()
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 20))
        app.buttons["Rename"].tap()
        let field = app.textFields["renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(" Q1")
        tap(app, "dialogConfirm")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "docCard", "Q1"))
            .firstMatch.waitForExistence(timeout: 20))
        app.buttons.matching(identifier: "docStar").firstMatch.tap()
        clearSearch(app, 5)
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        waitLabel(cards(app).firstMatch, contains: "Q1")
        snap(app, "real-gif-renamed-favourite")
        tap(app, "tab-Documents")

        // Delete the TIFF.
        search(app, "Fax")
        waitCount(cards(app), 1)
        app.buttons.matching(identifier: "docMenu").firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        waitLabel(need(app, "dialogText"), contains: "\"Fax\" and all its pages will be permanently deleted.")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"Fax\".")
        clearSearch(app, 3)

        // Rotate the 12-megapixel photo: width and height swap.
        search(app, "Tall photo")
        waitCount(cards(app), 1)
        cards(app).firstMatch.tap()
        pages(app).firstMatch.tap()
        let image = need(app, "pageImage")
        waitValue(image, "3024 x 4032")
        tap(app, "rotateButton")
        waitValue(image, "4032 x 3024", timeout: 90)
        snap(app, "real-jpg-tall-rotated")
        tap(app, "backButton")
        tap(app, "backButton")
        clearSearch(app, 10)

        // The PNG: filter, rotate, sign, then a PDF with watermark and password.
        search(app, "Drawing")
        waitCount(cards(app), 1)
        cards(app).firstMatch.tap()
        pages(app).firstMatch.tap()
        waitValue(image, "1200 x 1600")
        let rotate = need(app, "rotateButton")
        tap(app, "filter-grayscale")
        waitEnabled(rotate, timeout: 90)
        let sharp = need(app, "filter-bwSharp")
        reach(app, sharp)
        sharp.tap()
        waitEnabled(rotate, timeout: 90)
        rotate.tap()
        waitValue(image, "1600 x 1200", timeout: 90)
        tap(app, "signButton")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        drawSignature(app)
        let save = need(app, "signatureSave")
        waitEnabled(save)
        save.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "signButton")
        XCTAssertTrue(need(app, "signaturePreview").exists)
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"), timeout: 90)
        waitValue(image, "1600 x 1200")
        snap(app, "real-png-filtered-rotated-signed")
        tap(app, "backButton")

        waitLabel(need(app, "screenTitle"), contains: "Drawing")
        tap(app, "actionSharePdf")
        tap(app, "watermarkCheck")
        XCTAssertTrue(app.textFields["watermarkField"].waitForExistence(timeout: 20))
        tap(app, "passwordCheck")
        let passwordField = app.textFields["passwordField"]
        XCTAssertTrue(passwordField.waitForExistence(timeout: 20))
        passwordField.tap()
        passwordField.typeText("s3cret\n")
        snap(app, "real-png-export-dialog")
        tap(app, "dialogConfirm")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "real-png-protected-pdf-share")
    }

    // MARK: 9. Saved on the phone (survives closing the app)

    func testEverythingSurvivesClosingTheApp() {
        // First start: onboarding is shown and finished, three sample documents.
        var app = launch(sample: true, onboarding: true)
        tap(app, "onboardingSkip")
        XCTAssertTrue(need(app, "tab-Home", timeout: 40).exists)
        tap(app, "tab-Documents")
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))

        // Real work: scan, rename, favourite, rotate a page, draw a signature and place it.
        tap(app, "scanFab")
        tap(app, "source-camera")
        waitCount(pages(app), 3)
        choose(app, menu: "docMore", "Rename")
        let field = app.textFields["renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(" P5")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "screenTitle"), contains: "P5")
        tap(app, "docFavorite")
        pages(app).firstMatch.tap()
        waitValue(need(app, "pageImage"), "800 x 1100")
        tap(app, "rotateButton")
        waitValue(need(app, "pageImage"), "1100 x 800")
        tap(app, "signButton")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        drawSignature(app)
        waitEnabled(need(app, "signatureSave"))
        tap(app, "signatureSave")
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "signButton")
        XCTAssertTrue(need(app, "signaturePreview").exists)
        tap(app, "signApply")
        waitEnabled(need(app, "rotateButton"))
        tap(app, "backButton")
        waitCount(pages(app), 3)
        tap(app, "backButton")
        XCTAssertTrue(need(app, "tab-Home").exists)
        waitLabel(need(app, "docCount"), contains: "4 files on this iPhone")
        snap(app, "47-before-closing")

        // Close the app and start it again, with nothing wiped and nothing seeded.
        app.terminate()
        app = launch(sample: false, onboarding: true, reset: false)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists, "onboarding is not shown a second time")
        XCTAssertFalse(el(app, "onboardingNext").exists)
        // Home after a restart: the scan is still the "Last scan"; searching there opens Documents.
        waitLabel(need(app, "lastScanCard"), contains: "P5")
        search(app, "P5")
        XCTAssertTrue(need(app, "documentsTitle").exists, "typing on Home opens Documents")
        waitLabel(need(app, "docCount"), contains: "4 files on this iPhone")
        waitCount(cards(app), 1)
        waitLabel(cards(app).firstMatch, contains: "P5")
        waitLabel(app.staticTexts.matching(identifier: "docMeta").firstMatch, contains: "3 pages")
        snap(app, "48-after-restart")
        cards(app).firstMatch.tap()
        waitCount(pages(app), 3)
        waitValue(need(app, "docFavorite"), "on")
        pages(app).firstMatch.tap()
        waitValue(need(app, "pageImage"), "1100 x 800")
        // The signature that was drawn before is still saved: Sign goes straight to placing it.
        tap(app, "signButton")
        XCTAssertTrue(need(app, "signaturePreview").exists)
        tap(app, "signCancel")
        snap(app, "49-page-after-restart")
        tap(app, "backButton")
        tap(app, "backButton")
        clearSearch(app, 2)
        // The sample documents are there once: nothing was seeded again.
        for name in ["Invoice", "Meeting", "Cafe"] {
            search(app, name)
            waitCount(cards(app), 1)
            clearSearch(app, name.count)
        }
        tap(app, "tab-Favorites")
        waitCount(cards(app), 2)
        tap(app, "tab-Documents")

        // Delete the scan, close, start again: it stays deleted and the rest stays.
        search(app, "P5")
        waitCount(cards(app), 1)
        app.buttons.matching(identifier: "docMenu").firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        tap(app, "dialogConfirm")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"P5\".")
        app.terminate()

        app = launch(sample: false, onboarding: true, reset: false)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists)
        waitLabel(need(app, "lastScanCard"), contains: "Invoice 1042")
        search(app, "P5")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"P5\".")
        waitLabel(need(app, "docCount"), contains: "3 files on this iPhone")
        clearSearch(app, 2)
        search(app, "Invoice")
        waitCount(cards(app), 1)
        clearSearch(app, 7)
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Invoice 1042")
        snap(app, "50-after-delete-and-restart")
    }
}
