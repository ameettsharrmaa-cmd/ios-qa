import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class PDFEditorUITests: XCTestCase {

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

    private func open(_ app: XCUIApplication, _ name: String) {
        // The latest PDF also has its own buttons at the top, so look only at the thumbnails.
        let card = app.buttons.matching(identifier: "docCard")
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10), "missing \(name)")
        card.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 8))
    }

    private func toast(_ app: XCUIApplication, _ text: String) -> Bool {
        // Wait for a toast with exactly this text: an earlier toast can still be fading out (and vanish
        // between "exists" and reading its label), which made this check flaky.
        let t = app.staticTexts.matching(identifier: "toast").matching(NSPredicate(format: "label == %@", text)).firstMatch
        return t.waitForExistence(timeout: 8)
    }

    private func element(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func drag(_ el: XCUIElement, from a: CGVector, to b: CGVector) {
        el.coordinate(withNormalizedOffset: a).press(forDuration: 0.05, thenDragTo: el.coordinate(withNormalizedOffset: b))
    }

    /// Taps a tool in the horizontally scrolling bottom strip, scrolling it into view first.
    private func tapTool(_ app: XCUIApplication, _ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "missing tool \(id)")
        let strip = app.scrollViews["toolStrip"]
        var tries = 0
        while !button.isHittable && tries < 8 && strip.exists {
            let toLeft = button.frame.minX > strip.frame.midX
            let from = strip.coordinate(withNormalizedOffset: CGVector(dx: toLeft ? 0.8 : 0.2, dy: 0.5))
            let to = strip.coordinate(withNormalizedOffset: CGVector(dx: toLeft ? 0.35 : 0.65, dy: 0.5))
            from.press(forDuration: 0.05, thenDragTo: to)
            tries += 1
        }
        XCTAssertTrue(button.isHittable, "\(id) is still off-screen")
        button.tap()
    }

    /// Pro is applied a moment after launch; the free-plan card goes away when it is.
    private func waitForPro(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(element(app, "usageCard").waitForNonExistence(timeout: 20), "Pro was not applied")
    }

    private func moreMenu(_ app: XCUIApplication, _ item: String) {
        app.buttons["moreMenu"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "missing menu item \(item)")
        button.tap()
    }

    // MARK: Free

    func testEmptyLibrary() {
        let app = launch(sample: false)
        XCTAssertTrue(app.staticTexts["No PDFs yet"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["emptyImportButton"].exists)
        snap(app, "01-library-empty")
    }

    func testLibraryWithSamples() {
        let app = launch()
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "docCard").count, 3)
        XCTAssertTrue(element(app, "usageCard").exists)
        XCTAssertTrue(app.buttons["latestPDF"].exists)
        XCTAssertTrue(app.buttons["latest-sign"].exists)
        XCTAssertTrue(app.buttons["latest-fill"].exists)
        XCTAssertTrue(app.buttons["signatureCard"].exists)
        snap(app, "02-library")
    }

    func testSearchFiltersThumbnails() {
        let app = launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 10))
        app.buttons["searchButton"].tap()
        let field = app.textFields["searchField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("invoice")
        let cards = app.buttons.matching(identifier: "docCard")
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 1"), object: cards)
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 5), .completed)
        XCTAssertTrue(cards.firstMatch.label.contains("Invoice INV-2207"))
        snap(app, "20-search")
        app.buttons["searchButton"].tap()
        let all = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: cards)
        XCTAssertEqual(XCTWaiter().wait(for: [all], timeout: 5), .completed)
    }

    func testDrawFromHomeIsFree() {
        let app = launch()
        XCTAssertTrue(app.buttons["quick-draw"].waitForExistence(timeout: 10))
        app.buttons["quick-draw"].tap()
        let cards = app.buttons.matching(identifier: "pickCard")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(cards.count, 3)
        snap(app, "21-pick-pdf")
        cards.firstMatch.tap()
        // The editor opens with the pen already chosen.
        XCTAssertTrue(app.buttons["color-blue"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["tool-pen"].isSelected)
    }

    func testProQuickActionsAreLockedOnFree() {
        let app = launch()
        XCTAssertTrue(app.buttons["latest-sign"].waitForExistence(timeout: 10))
        app.buttons["latest-sign"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForNonExistence(timeout: 5))
        app.buttons["quick-pages"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
    }

    func testFreeLimitShowsPaywall() {
        let app = launch()
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10))
        app.buttons["importButton"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
        for id in ["weekly", "monthly", "yearly"] {
            XCTAssertTrue(app.buttons["plan-pdfeditor_pro_\(id)"].exists, "missing \(id) plan")
        }
        XCTAssertTrue(app.buttons["plan-pdfeditor_lifetime"].exists)
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "03-paywall")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["crownButton"].waitForExistence(timeout: 5))
    }

    func testViewerPenAndUndo() {
        let app = launch()
        open(app, "Meeting Notes")
        XCTAssertTrue(app.staticTexts["pageIndicator"].exists)
        snap(app, "04-editor")

        tapTool(app, "tool-pen")
        XCTAssertTrue(app.buttons["color-blue"].waitForExistence(timeout: 3))
        app.buttons["color-blue"].tap()
        app.buttons["width-8"].tap()
        let canvas = element(app, "drawingCanvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 3))
        drag(canvas, from: CGVector(dx: 0.2, dy: 0.4), to: CGVector(dx: 0.8, dy: 0.45))
        XCTAssertTrue(app.buttons["undoButton"].isEnabled)
        snap(app, "05-pen")

        app.buttons["undoButton"].tap()
        XCTAssertTrue(toast(app, "Undone"))
        XCTAssertTrue(app.buttons["redoButton"].isEnabled)
        // Let the "Undone" toast go so a new toast is clearly the redo one.
        let undone = app.staticTexts.matching(identifier: "toast").matching(NSPredicate(format: "label == %@", "Undone")).firstMatch
        _ = undone.waitForNonExistence(timeout: 6)
        app.buttons["redoButton"].tap()
        XCTAssertTrue(toast(app, "Redone"))
    }

    func testHighlightAsksForSelection() {
        let app = launch()
        open(app, "Meeting Notes")
        tapTool(app, "tool-highlight")
        XCTAssertTrue(toast(app, "Select text first: long-press a word"))
        snap(app, "06-highlight-hint")
    }

    func testProToolsAreLockedOnFree() {
        let app = launch()
        open(app, "Invoice")
        tapTool(app, "tool-text")
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
        app.buttons["paywallClose"].tap()
        app.buttons["signButton"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
    }

    func testFreeExportOffersFooterOrPro() {
        let app = launch()
        open(app, "Invoice")
        app.buttons["shareButton"].tap()
        let withFooter = app.buttons["Export with Footer"]
        XCTAssertTrue(withFooter.waitForExistence(timeout: 5))
        snap(app, "07-export-choice")
        withFooter.tap()
        let shown = app.otherElements["ActivityListView"].waitForExistence(timeout: 10)
            || app.buttons["Copy"].waitForExistence(timeout: 3) || app.cells["Copy"].exists
        XCTAssertTrue(shown, "Share sheet did not appear")
        snap(app, "08-share")
    }

    // MARK: Pro

    func testPagesFromHome() {
        let app = launch(pro: true)
        waitForPro(app)
        app.buttons["quick-pages"].tap()
        let card = app.buttons.matching(identifier: "pickCard")
            .matching(NSPredicate(format: "label CONTAINS %@", "Service Agreement")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 10))
    }

    func testSignLatestAndSignatureCard() {
        let app = launch(pro: true)
        waitForPro(app)
        app.buttons["latest-sign"].tap()
        let pad = element(app, "signatureCanvas")
        XCTAssertTrue(pad.waitForExistence(timeout: 10))
        drag(pad, from: CGVector(dx: 0.2, dy: 0.6), to: CGVector(dx: 0.8, dy: 0.35))
        app.buttons["saveSignatureButton"].tap()
        XCTAssertTrue(app.buttons["placeSignatureButton"].waitForExistence(timeout: 5))
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(toast(app, "Signature placed"))

        // Back home, the card now shows the saved signature.
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let signatureCard = app.buttons["signatureCard"]
        XCTAssertTrue(signatureCard.waitForExistence(timeout: 5))
        XCTAssertTrue(signatureCard.label.contains("Tap to redraw"), signatureCard.label)
        snap(app, "22-home-pro")
    }

    func testSignDrawPlaceAndReuse() {
        let app = launch(pro: true)
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        let pad = element(app, "signatureCanvas")
        XCTAssertTrue(pad.waitForExistence(timeout: 5))
        drag(pad, from: CGVector(dx: 0.15, dy: 0.6), to: CGVector(dx: 0.45, dy: 0.3))
        drag(pad, from: CGVector(dx: 0.45, dy: 0.3), to: CGVector(dx: 0.85, dy: 0.65))
        snap(app, "09-signature-pad")
        app.buttons["saveSignatureButton"].tap()

        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 5))
        drag(placement, from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 0.3, dy: 0.2))
        let handle = element(app, "signatureResizeHandle")
        if handle.exists { drag(handle, from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: -1.5, dy: -0.5)) }
        snap(app, "10-signature-placing")
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(toast(app, "Signature placed"))
        snap(app, "11-signed")

        // The saved signature is reused without drawing again.
        app.buttons["signButton"].tap()
        XCTAssertTrue(element(app, "signaturePlacement").waitForExistence(timeout: 5))
        app.buttons["Cancel"].tap()
    }

    func testPageGrid() {
        let app = launch(pro: true)
        open(app, "Service Agreement")
        moreMenu(app, "Pages")
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 5))
        snap(app, "12-pages")

        app.buttons["addBlankPageButton"].tap()
        XCTAssertTrue(app.navigationBars["Pages (3)"].waitForExistence(timeout: 5))

        app.buttons["pageMenu-0"].tap()
        app.buttons["Rotate"].tap()

        app.buttons["pageMenu-2"].tap()
        app.buttons["Delete"].tap()
        let confirm = app.buttons["Delete Page 3"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["undoButton"].isEnabled)
    }

    func testFillForm() {
        let app = launch(pro: true)
        open(app, "Service Agreement")
        moreMenu(app, "Fill Form")
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["formProgress"].exists)
        name.tap()
        name.typeText("Jordan Lee")
        let agree = app.switches["field-agree_terms"]
        if agree.exists { agree.tap() }
        snap(app, "13-form")
        app.buttons["saveFormButton"].tap()
        XCTAssertTrue(toast(app, "Form saved"))
    }

    func testTextShapesAndNotes() {
        let app = launch(pro: true)
        open(app, "Invoice")
        let canvas = element(app, "drawingCanvas")

        tapTool(app, "tool-rectangle")
        XCTAssertTrue(canvas.waitForExistence(timeout: 3))
        drag(canvas, from: CGVector(dx: 0.3, dy: 0.3), to: CGVector(dx: 0.7, dy: 0.45))

        tapTool(app, "tool-arrow")
        drag(canvas, from: CGVector(dx: 0.2, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.5))

        tapTool(app, "tool-text")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.65)).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Paid in full")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(toast(app, "Text added"))

        tapTool(app, "tool-note")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.3)).tap()
        let note = app.alerts.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.typeText("Check the tax rate")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(toast(app, "Note added"))
        snap(app, "14-annotated")

        // Pro export has no footer step.
        app.buttons["shareButton"].tap()
        XCTAssertFalse(app.buttons["Export with Footer"].waitForExistence(timeout: 2))
    }

    func testToolsMenu() {
        let app = launch(pro: true)
        open(app, "Service Agreement")

        moreMenu(app, "Compress")
        XCTAssertTrue(app.buttons["compressAction"].waitForExistence(timeout: 5))
        app.buttons["compressAction"].tap()
        XCTAssertTrue(element(app, "compressedSize").waitForExistence(timeout: 20))
        snap(app, "15-compress")
        app.buttons["compressAction"].tap()
        XCTAssertTrue(toast(app, "Compressed copy saved"))

        moreMenu(app, "Extract or Split")
        let range = app.textFields["rangeField"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        range.tap()
        range.typeText("2")
        XCTAssertTrue(app.buttons["stripPage-1"].isSelected, "typed page is framed in the strip")
        snap(app, "16-extract")
        app.buttons["extractButton"].tap()
        XCTAssertTrue(toast(app, "Saved as a new PDF"))

        moreMenu(app, "Watermark")
        XCTAssertTrue(app.buttons["applyWatermarkButton"].waitForExistence(timeout: 5))
        snap(app, "17-watermark")
        app.buttons["applyWatermarkButton"].tap()
        XCTAssertTrue(toast(app, "Watermark added"))

        moreMenu(app, "Add Password")
        let pw = app.secureTextFields["passwordField"]
        XCTAssertTrue(pw.waitForExistence(timeout: 5))
        pw.tap()
        pw.typeText("1234")
        let confirm = app.secureTextFields["confirmPasswordField"]
        confirm.tap()
        confirm.typeText("1234")
        snap(app, "18-password")
        app.buttons["protectButton"].tap()
        XCTAssertTrue(toast(app, "Password added"))
    }

    func testMergeFromLibrary() {
        let app = launch(pro: true)
        open(app, "Meeting Notes")
        moreMenu(app, "Merge PDFs")
        let rows = app.buttons.matching(identifier: "mergeRow")
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(rows.count, 2)
        rows.element(boundBy: 0).tap()
        snap(app, "19-merge")
        app.buttons["confirmMergeButton"].tap()
        XCTAssertTrue(toast(app, "Pages added"))
        // The result itself: Meeting Notes (1 page) now has the merged pages too.
        let indicator = app.staticTexts["pageIndicator"]
        XCTAssertTrue(indicator.waitForExistence(timeout: 5))
        XCTAssertFalse(indicator.label.hasSuffix("of 1"), "merge did not add pages: \(indicator.label)")
    }
}
