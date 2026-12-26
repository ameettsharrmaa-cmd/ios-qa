import XCTest

/// End-to-end QA on the simulator, with a screenshot of every screen, dialog and sheet.
/// The simulator has no camera: `-sampleScan` makes the scanner, the gallery import, the OCR picker and the
/// QR camera deliver invented generated content. The real camera and photo picker need an iPhone.
final class ScanlyAndroidUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// `reset: false` is a second start of the same installed app: nothing is wiped and nothing is seeded.
    private func launch(sample: Bool = true, pro: Bool = false, onboarding: Bool = false, real: Bool = false,
                        reset: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments: [String] = []
        if reset { arguments.append("-resetData") }
        arguments.append(contentsOf: ["-mockPlans", "-sampleScan", "-noExternal"])
        if sample { arguments.append("-sampleData") }
        if pro { arguments.append("-forcePro") }
        if !onboarding { arguments.append("-skipOnboarding") }
        if real { arguments.append("-realDocs") }
        arguments.append(contentsOf: extra)
        app.launchArguments += arguments
        app.launch()
        return app
    }

    private func waitValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 40,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected value \"\(value)\", found \"\(element.exists ? (element.value as? String ?? "") : "(missing)")\"",
                       file: file, line: line)
    }

    /// Types into the Home search field and closes the keyboard.
    private func search(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no search field", file: file, line: line)
        field.tap()
        field.typeText(text + "\n")
    }

    /// Empties the Home search field again (`count` characters) and closes the keyboard.
    private func clearSearch(_ app: XCUIApplication, _ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20), "no search field", file: file, line: line)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count + 2) + "\n")
        let left = field.value as? String ?? ""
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

    func testOnboardingThenPaywallThenEmptyHome() {
        let app = launch(sample: false, onboarding: true)
        let next = need(app, "onboardingNext", timeout: 40)
        XCTAssertTrue(app.staticTexts["Scan anything"].waitForExistence(timeout: 20))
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

        // The paywall comes once, right after onboarding.
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        for id in ["scanly_monthly_99", "scanly_quarterly_269", "scanly_yearly_599"] {
            XCTAssertTrue(el(app, "plan-\(id)").exists, "missing plan \(id)")
        }
        waitLabel(el(app, "plan-scanly_monthly_99"), contains: "₹99")
        waitLabel(el(app, "plan-scanly_quarterly_269"), contains: "Popular")
        waitLabel(el(app, "plan-scanly_yearly_599"), contains: "Best value")
        XCTAssertTrue(el(app, "paywallRestore").exists)
        XCTAssertTrue(el(app, "paywallTerms").exists)
        XCTAssertTrue(el(app, "paywallPrivacy").exists)
        XCTAssertTrue(el(app, "paywallRenewText").exists)
        snap(app, "04-paywall-after-onboarding")
        // Yearly is selected at first; a tap selects another plan.
        XCTAssertTrue(el(app, "plan-scanly_yearly_599").isSelected)
        tap(app, "plan-scanly_monthly_99")
        XCTAssertTrue(el(app, "plan-scanly_monthly_99").isSelected)
        XCTAssertFalse(el(app, "plan-scanly_yearly_599").isSelected)
        tap(app, "plan-scanly_quarterly_269")
        XCTAssertTrue(el(app, "plan-scanly_quarterly_269").isSelected)
        // (Each message is waited out: it sits near the bottom, where these buttons are.)
        tap(app, "paywallRestore")
        toast(app, "Checking purchases")
        waitGone(el(app, "toast"))
        tap(app, "paywallTerms")
        toast(app, "Opening https://www.apple.com/legal")
        waitGone(el(app, "toast"))
        tap(app, "paywallPrivacy")
        toast(app, "scanlyandroid-legal/privacy.html")
        waitGone(el(app, "toast"))
        tap(app, "paywallSubscribe")
        toast(app, "Billing is not available right now")
        snap(app, "05-paywall-billing-toast")
        waitGone(el(app, "toast"))
        tap(app, "paywallContinueFree")

        waitLabel(need(app, "emptyMessage"), contains: "No documents yet.")
        XCTAssertTrue(el(app, "scanFab").exists)
        XCTAssertTrue(el(app, "importFab").exists)
        snap(app, "06-home-empty")
        tap(app, "tab-Favorites")
        waitLabel(need(app, "emptyMessage"), contains: "No favorites yet.")
        snap(app, "07-favorites-empty")
    }

    func testOnboardingSkipThenImportAndEmptyDocument() {
        let app = launch(sample: false, onboarding: true)
        tap(app, "onboardingSkip")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        tap(app, "paywallClose")
        XCTAssertTrue(need(app, "tab-Home").exists)
        waitLabel(need(app, "emptyMessage"), contains: "Tap Scan to get started.")

        // Import from the Home button, then empty the document again.
        tap(app, "importFab")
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
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))
        waitCount(cards(app), 3)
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
        field.typeText(" X9")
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

        let search = app.textFields["searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 20))
        search.tap()
        search.typeText("receipt")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Cafe receipt")
        snap(app, "12-search")
        search.typeText("zz")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"receiptzz\".")
        snap(app, "13-search-empty")
    }

    func testFavorites() {
        let app = launch()
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))
        // The name under the picture opens the document too.
        app.staticTexts.matching(identifier: "docName").firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Invoice 1042")
        tap(app, "backButton")
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        XCTAssertEqual(cards(app).firstMatch.label, "Invoice 1042")
        snap(app, "14-favorites")
        // Taking the star away empties the tab.
        app.buttons.matching(identifier: "docStar").firstMatch.tap()
        waitLabel(need(app, "emptyMessage"), contains: "Tap the star on a document to pin it here.")

        tap(app, "tab-Home")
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
        tap(app, "scanFab")
        // The scan becomes a document named "Scan <date>" and opens.
        waitLabel(need(app, "screenTitle"), contains: "Scan ")
        waitCount(pages(app), 3)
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
        waitCount(pages(app), 4)
        snap(app, "17-document-more-pages")

        let star = need(app, "docFavorite")
        XCTAssertEqual(star.value as? String, "off")
        star.tap()
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", "on"), object: star)
        XCTAssertEqual(XCTWaiter.wait(for: [on], timeout: 20), .completed)

        tap(app, "docRename")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        tap(app, "docRename")
        let field = app.textFields["renameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(" Q7")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "screenTitle"), contains: "Q7")

        tap(app, "backButton")
        waitCount(cards(app), 1)
        waitLabel(app.staticTexts.matching(identifier: "docMeta").firstMatch, contains: "4 pages")
        tap(app, "tab-Favorites")
        waitCount(cards(app), 1)
        tap(app, "tab-Home")

        cards(app).firstMatch.tap()
        tap(app, "docDelete")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        waitCount(pages(app), 4)
        tap(app, "docDelete")
        waitLabel(need(app, "dialogText"), contains: "This document and all its pages will be permanently deleted.")
        snap(app, "18-delete-from-document")
        tap(app, "dialogConfirm")
        waitLabel(need(app, "emptyMessage"), contains: "No documents yet.")
    }

    // MARK: 4. Page editor

    func testPageEditorFiltersAndRotate() {
        let app = launch()
        openDoc(app, "Meeting notes")
        waitCount(pages(app), 2)
        snap(app, "21-document")
        pages(app).firstMatch.tap()
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        XCTAssertTrue(need(app, "pageImage").exists)
        let rotate = need(app, "rotateButton")
        snap(app, "22-page-editor")

        for filter in ["original", "grayscale", "magicColor", "bwSharp", "bwClean"] {
            let chip = need(app, "filter-\(filter)")
            reach(app, chip)
            chip.tap()
            waitEnabled(rotate)
            if filter == "bwSharp" { snap(app, "23-page-after-bw-sharp") }
        }
        rotate.tap()
        waitEnabled(rotate)
        snap(app, "24-page-rotated")

        // Sign is a premium feature: free users land on the paywall.
        tap(app, "signButton")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        tap(app, "paywallClose")
        waitLabel(need(app, "screenTitle"), contains: "Edit page")
        tap(app, "backButton")
        waitCount(pages(app), 2)

        tap(app, "actionShareJpg")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "30-share-jpg")
    }

    // MARK: 5. Export

    func testExportDialogIsLockedOnFreeAndSharesPdf() {
        let app = launch()
        openDoc(app, "Invoice 1042")
        tap(app, "actionSharePdf")
        waitLabel(need(app, "dialogTitle"), contains: "Export PDF")
        XCTAssertTrue(el(app, "watermarkCheckLock").exists)
        XCTAssertTrue(el(app, "passwordCheckLock").exists)
        snap(app, "25-export-dialog-free")
        tap(app, "dialogCancel")
        waitGone(el(app, "dialogTitle"))
        // A locked option leads to the paywall: first the watermark, then the password.
        tap(app, "actionSharePdf")
        tap(app, "watermarkCheck")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        tap(app, "paywallContinueFree")
        tap(app, "actionSharePdf")
        tap(app, "passwordCheck")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        snap(app, "26-paywall-from-export")
        tap(app, "paywallClose")

        tap(app, "actionSharePdf")
        tap(app, "dialogConfirm")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "27-share-pdf")
    }

    func testPremiumExportWithWatermarkAndPassword() {
        let app = launch(pro: true)
        openDoc(app, "Meeting notes")
        tap(app, "actionSharePdf")
        let watermark = need(app, "watermarkCheck")
        XCTAssertFalse(el(app, "watermarkCheckLock").exists, "premium has no locks")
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
        snap(app, "28-export-dialog-premium")
        tap(app, "dialogConfirm")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "29-share-protected-pdf")
    }

    // MARK: 6. Signature (premium)

    func testPremiumSettingsToolsAndSignature() {
        let app = launch(pro: true)
        tap(app, "tab-Settings")
        waitLabel(need(app, "planName"), contains: "Scanly Premium")
        XCTAssertFalse(el(app, "upgradeButton").exists)
        snap(app, "43-settings-premium")
        tap(app, "tab-Tools")
        tap(app, "tool-watermark")
        toast(app, "Open a document and tap Share PDF to add a watermark or password")
        snap(app, "44-tools-premium-hint")
        // Premium: the Signature tool opens the pad; Back leaves it without saving.
        tap(app, "tool-signature")
        waitLabel(need(app, "screenTitle"), contains: "Draw signature")
        tap(app, "backButton")
        XCTAssertTrue(need(app, "tool-signature").exists)
        tap(app, "tab-Home")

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

    // MARK: 7. Tools

    func testOcrAndQrTools() {
        // Camera refused: the QR screen says why and offers the way to Settings.
        let refused = launch(extra: ["-denyCamera"])
        tap(refused, "tab-Tools")
        tap(refused, "tool-qr")
        waitLabel(need(refused, "qrDeniedText"), contains: "Camera permission is required to scan QR codes.")
        snap(refused, "45-qr-permission-needed")
        tap(refused, "qrGrant")
        toast(refused, "Opening app-settings:")
        refused.terminate()

        let app = launch()
        tap(app, "tab-Tools")
        for id in ["tool-scan", "tool-import", "tool-ocr", "tool-qr", "tool-signature", "tool-watermark"] {
            XCTAssertTrue(need(app, id).exists)
        }
        snap(app, "34-tools")

        tap(app, "tool-ocr")
        waitLabel(need(app, "screenTitle"), contains: "Extract text (OCR)")
        let pick = need(app, "ocrPick")
        XCTAssertEqual(pick.label, "Pick an image")
        snap(app, "35-ocr-empty")
        pick.tap()
        let text = need(app, "ocrText", timeout: 60)
        waitLabel(text, contains: "INVOICE")
        waitLabel(text, contains: "1042")
        waitLabel(pick, contains: "Pick another image")
        snap(app, "36-ocr-result")
        tap(app, "ocrCopy")
        toast(app, "Copied to clipboard")
        tap(app, "backButton")

        tap(app, "tool-qr")
        waitLabel(need(app, "screenTitle"), contains: "QR scanner")
        XCTAssertTrue(need(app, "qrSamplePreview").exists)
        snap(app, "37-qr-camera")
        waitLabel(need(app, "qrValue", timeout: 30), contains: "https://example.com/scanly-sample")
        XCTAssertTrue(el(app, "qrOpen").exists, "a link can be opened")
        XCTAssertTrue(el(app, "qrShare").exists)
        snap(app, "38-qr-result")
        tap(app, "qrCopy")
        toast(app, "Copied to clipboard")
        tap(app, "qrOpen")
        toast(app, "Opening https://example.com/scanly-sample")
        tap(app, "qrScanAgain")
        XCTAssertTrue(need(app, "qrSamplePreview").exists)
        XCTAssertTrue(need(app, "qrValue", timeout: 30).exists)
        tap(app, "qrShare")
        XCTAssertTrue(shareSheetShown(app), "Share sheet did not appear")
        snap(app, "39-share-text")
    }

    func testToolsCreateDocumentsAndPremiumGates() {
        let app = launch(sample: false)
        tap(app, "tab-Tools")
        tap(app, "tool-scan")
        waitCount(pages(app), 3)
        tap(app, "backButton")
        tap(app, "tool-import")
        waitCount(pages(app), 2)
        tap(app, "backButton")

        // Free plan: both premium tools open the paywall.
        tap(app, "tool-signature")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        tap(app, "paywallClose")
        tap(app, "tool-watermark")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        snap(app, "40-paywall-from-tools")
        tap(app, "paywallContinueFree")

        tap(app, "tab-Home")
        waitCount(cards(app), 2)

        tap(app, "tab-Settings")
        waitLabel(need(app, "planName"), contains: "Free plan")
        XCTAssertTrue(need(app, "settings-manage").exists)
        waitLabel(need(app, "settings-about"), contains: "Version 1.0.0")
        snap(app, "41-settings-free")
        tap(app, "settings-restore")
        toast(app, "Checking purchases")
        snap(app, "42-settings-restore-toast")
        tap(app, "upgradeButton")
        XCTAssertTrue(app.staticTexts["Scanly Premium"].waitForExistence(timeout: 20))
        tap(app, "paywallClose")
        waitLabel(need(app, "planName"), contains: "Free plan")
        tap(app, "settings-manage")
        toast(app, "Opening https://apps.apple.com/account/subscriptions")
        // "About" only shows its text: a tap changes nothing.
        tap(app, "settings-about")
        XCTAssertTrue(need(app, "planName").exists)

        // OCR again, picking a second time, then sharing the text.
        tap(app, "tab-Tools")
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
    private func launchReal(pro: Bool) throws -> XCUIApplication {
        let app = launch(sample: false, pro: pro, real: true)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists)
        if !cards(app).firstMatch.waitForExistence(timeout: 20) {
            throw XCTSkip("The real pictures are only added to the app on CI")
        }
        return app
    }

    /// Every real picture format is a document with one page, and opens in the page editor with its real size.
    func testRealPicturesOpenInTheApp() throws {
        let app = try launchReal(pro: false)
        snap(app, "real-library")
        for (name, size, kind) in Self.realPictures {
            search(app, name)
            waitCount(cards(app), 1)
            XCTAssertEqual(cards(app).firstMatch.label, name)
            waitLabel(app.staticTexts.matching(identifier: "docMeta").firstMatch, contains: "1 pages")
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
        let app = try launchReal(pro: true)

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
        tap(app, "tab-Home")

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
        // First start: onboarding is shown and finished, three sample documents, premium for the signature.
        var app = launch(sample: true, pro: true, onboarding: true)
        tap(app, "onboardingSkip")
        XCTAssertTrue(need(app, "tab-Home", timeout: 40).exists)
        XCTAssertTrue(cards(app).firstMatch.waitForExistence(timeout: 40))

        // Real work: scan, rename, favourite, rotate a page, draw a signature and place it.
        tap(app, "scanFab")
        waitCount(pages(app), 3)
        tap(app, "docRename")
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
        snap(app, "47-before-closing")

        // Close the app and start it again, with nothing wiped and nothing seeded.
        app.terminate()
        app = launch(sample: false, pro: true, onboarding: true, reset: false)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists, "onboarding is not shown a second time")
        XCTAssertFalse(el(app, "onboardingNext").exists)
        search(app, "P5")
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
        tap(app, "tab-Home")

        // Delete the scan, close, start again: it stays deleted and the rest stays.
        search(app, "P5")
        waitCount(cards(app), 1)
        app.buttons.matching(identifier: "docMenu").firstMatch.tap()
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
        app.buttons["Delete"].tap()
        tap(app, "dialogConfirm")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"P5\".")
        app.terminate()

        app = launch(sample: false, pro: true, onboarding: true, reset: false)
        XCTAssertTrue(need(app, "tab-Home", timeout: 60).exists)
        search(app, "P5")
        waitLabel(need(app, "emptyMessage"), contains: "No documents match \"P5\".")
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
