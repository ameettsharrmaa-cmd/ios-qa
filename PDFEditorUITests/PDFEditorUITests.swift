import XCTest

/// End-to-end QA on the simulator, with screenshots of every screen.
final class PDFEditorUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(pro: Bool = false, sample: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-hangLog", "-longToasts", "-mockPlans", "-skipIntro"] + (pro ? ["-forcePro"] : []) + (sample ? ["-sampleData"] : [])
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
        let card = shownCard(app, name)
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
        XCTAssertTrue(button.waitForExistence(timeout: 8), "missing tool \(id)")
        let strip = app.scrollViews["toolStrip"]
        // Whether the whole button lies inside the strip. Frames are compared, because asking iOS whether a
        // button under the edge of the strip can be tapped fails the test outright.
        func inside() -> Bool {
            let frame = button.frame, room = strip.frame
            return frame.width > 1 && frame.minX >= room.minX - 1 && frame.maxX <= room.maxX + 1
        }
        var tries = 0
        Thread.sleep(forTimeInterval: 0.6)
        while strip.exists && !inside() && tries < 12 {
            // Drag by just the distance that is missing, slowly, and hold at the end: a quick drag makes the
            // strip fly past the button, back and forth for ever.
            let missing = button.frame.midX - strip.frame.midX
            let move = max(-150, min(150, missing))
            let middle = strip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let from = middle.withOffset(CGVector(dx: move / 2, dy: 0))
            let to = middle.withOffset(CGVector(dx: -move / 2, dy: 0))
            from.press(forDuration: 0.1, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.5)
            Thread.sleep(forTimeInterval: 0.6)
            tries += 1
        }
        XCTAssertTrue(inside(), "\(id) is still off-screen")
        button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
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
        XCTAssertTrue(app.buttons["importButton"].exists)
        XCTAssertTrue(app.buttons["home-pdfToWord"].exists, "converters are there without a PDF too")
        snap(app, "01-library-empty")
        // Sample PDFs fill the library in one tap.
        XCTAssertTrue(shown(app, "emptySampleButton"))
        app.buttons["emptySampleButton"].tap()
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["No PDFs yet"].exists)
    }

    /// Started like a user does it, without any test argument: the plans come once and can be closed,
    /// and My PDFs is empty and stays empty.
    func testNoSamplePDFsByThemselves() {
        let clean = XCUIApplication()
        clean.launchArguments += ["-resetData", "-skipIntro"]
        clean.launch()
        XCTAssertTrue(clean.buttons["importButton"].waitForExistence(timeout: 40))
        clean.terminate()
        let app = XCUIApplication()
        for start in 0..<2 {
            app.launch()
            let close = app.buttons["paywallClose"]
            if start == 0 {
                XCTAssertTrue(close.waitForExistence(timeout: 40), "the plans are shown on the first launch")
                close.tap()
                XCTAssertTrue(close.waitForNonExistence(timeout: 20))
            } else {
                XCTAssertFalse(close.waitForExistence(timeout: 8), "the plans came a second time")
            }
            XCTAssertTrue(app.staticTexts["No PDFs yet"].waitForExistence(timeout: 40))
            XCTAssertFalse(app.buttons["docCard"].exists)
            XCTAssertTrue(app.buttons["importButton"].exists)
            XCTAssertTrue(app.buttons["toolsButton"].exists)
            snap(app, "02-first-launch")
            app.terminate()
        }
    }

    func testLibraryWithSamples() {
        let app = launch()
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForExistence(timeout: 10))
        XCTAssertEqual(app.buttons.matching(identifier: "docCard").count, 3)
        XCTAssertTrue(element(app, "usageCard").exists)
        XCTAssertTrue(app.buttons["quick-sign"].exists)
        XCTAssertTrue(app.buttons["quick-fill"].exists)
        snap(app, "02-library")
        XCTAssertTrue(shown(app, "signatureCard"))
    }

    func testSearchFiltersThumbnails() {
        let app = launch()
        XCTAssertTrue(app.buttons["searchButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(shown(app, "searchButton"))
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
        shownCard(app, "Meeting Notes")
        let all = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: cards)
        XCTAssertEqual(XCTWaiter().wait(for: [all], timeout: 5), .completed)
    }

    /// The first launch: the plans with 7 free days, closed with one tap. Without a plan the converters ask
    /// for one, on Home and in Tools; reading, the pen and backups stay open.
    func testFirstLaunchPlansAndWhatIsLocked() {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-sampleData", "-mockPlans"]
        app.launch()
        let close = app.buttons["paywallClose"]
        XCTAssertTrue(close.waitForExistence(timeout: 40))
        XCTAssertTrue(app.staticTexts["Every tool free for 7 days. You pay from day 8."].waitForExistence(timeout: 20))
        for (id, price) in [("weekly", "$0.99 per week"), ("monthly", "$3.99 per month"), ("yearly", "$15.00 per year")] {
            let plan = app.buttons["plan-pdfeditor_pro_" + id]
            XCTAssertTrue(plan.isHittable, "\(id) is not on the screen")
            plan.tap()
            XCTAssertTrue(app.staticTexts["7 days free, then \(price) from day 8. Cancel a day earlier and pay nothing."].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["Start 7 Days Free"].isHittable)
            snap(app, "39-plan-" + id)
        }
        let pass = app.buttons["plan-pdfeditor_pass_7days"]
        XCTAssertTrue(pass.isHittable)
        pass.tap()
        XCTAssertTrue(app.staticTexts["$1.99 today, one payment. Ends after 7 days and does not renew."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Get the 7-Day Pass"].isHittable)
        snap(app, "39-plan-pass")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20))

        XCTAssertTrue(app.buttons["home-pdfToWord"].waitForExistence(timeout: 40))
        snap(app, "45-home-without-plan")
        app.buttons["home-pdfToWord"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(app.buttons["convert-pdfToJPG"].waitForExistence(timeout: 20))
        snap(app, "47-tools-without-plan")
        app.buttons["convert-pdfToJPG"].tap()
        XCTAssertTrue(close.waitForExistence(timeout: 20))
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 20))
        XCTAssertTrue(shown(app, "convert-backup"))
        app.buttons["convert-backup"].tap()
        XCTAssertTrue(app.staticTexts["Backup ready"].waitForExistence(timeout: 40), "a backup never needs a plan")
    }

    func testDrawFromHomeIsFree() {
        let app = launch()
        XCTAssertTrue(app.buttons["quick-draw"].waitForExistence(timeout: 10))
        XCTAssertTrue(shown(app, "quick-draw"))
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
        XCTAssertTrue(app.buttons["quick-sign"].waitForExistence(timeout: 10))
        XCTAssertTrue(shown(app, "quick-sign"))
        app.buttons["quick-sign"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForExistence(timeout: 5))
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.staticTexts["LucyPDF Pro"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(shown(app, "quick-pages"))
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
        XCTAssertTrue(app.buttons["plan-pdfeditor_pass_7days"].exists)
        XCTAssertFalse(app.buttons["plan-pdfeditor_lifetime"].exists, "not sold any more")
        XCTAssertTrue(app.buttons["Restore"].exists)
        snap(app, "03-paywall")
        app.buttons["paywallClose"].tap()
        XCTAssertTrue(app.buttons["crownButton"].waitForExistence(timeout: 5))
    }

    /// The tray has a clear Export button that offers sharing and saving to a chosen place.
    func testExportButtonInTheTray() {
        let app = launch(pro: true)
        open(app, "Meeting Notes")
        let export = app.buttons["footerExport"]
        XCTAssertTrue(export.waitForExistence(timeout: 20))
        XCTAssertTrue(export.isHittable)
        XCTAssertTrue(app.buttons["signButton"].isHittable, "Sign stays next to it")
        snap(app, "42-editor-export-button")
        export.tap()
        XCTAssertTrue(app.buttons["Share\u{2026}"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Save to Files\u{2026}"].exists)
        snap(app, "43-export-choices")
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
        XCTAssertTrue(shown(app, "quick-pages"))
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
        XCTAssertTrue(shown(app, "quick-sign"))
        app.buttons["quick-sign"].tap()
        XCTAssertTrue(app.buttons["pickCard"].firstMatch.waitForExistence(timeout: 10))
        app.buttons.matching(identifier: "pickCard").firstMatch.tap()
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
        XCTAssertTrue(reveal(app, signatureCard))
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
        // The page itself, not the short message: on a slow Mac that is gone before the test looks.
        XCTAssertTrue(placement.waitForNonExistence(timeout: 40), "the signature is still being placed")
        let changed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == true"), object: app.buttons["undoButton"])
        XCTAssertEqual(XCTWaiter().wait(for: [changed], timeout: 40), .completed, "the signature is not on the page")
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
        let anyway = app.buttons["compressAnyway"]
        (anyway.exists ? anyway : app.buttons["compressAction"]).tap()
        XCTAssertTrue(app.staticTexts["Compressed copy saved"].waitForExistence(timeout: 20))
        app.buttons["toolDone"].tap()

        moreMenu(app, "Extract or Split")
        let range = app.textFields["rangeField"]
        XCTAssertTrue(range.waitForExistence(timeout: 5))
        range.tap()
        range.typeText("2")
        XCTAssertTrue(app.buttons["stripPage-1"].isSelected, "typed page is framed in the strip")
        snap(app, "16-extract")
        app.buttons["extractButton"].tap()
        XCTAssertTrue(app.staticTexts["Saved as a new PDF"].waitForExistence(timeout: 20))
        app.buttons["toolDone"].tap()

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

    func testEditTextChangesALineAndTextHasStyles() {
        let app = launch(pro: true)
        open(app, "Invoice")
        let canvas = element(app, "drawingCanvas")

        tapTool(app, "tool-text")
        XCTAssertTrue(app.buttons["size-24"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["color-purple"].exists)
        app.buttons["size-24"].tap()
        app.buttons["textBold"].tap()
        XCTAssertTrue(app.buttons["textBold"].isSelected)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.8)).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.typeText("Approved")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(toast(app, "Text added"))

        tapTool(app, "tool-editText")
        let box = app.textViews["inlineTextEditor"]
        var y = 0.08
        while !box.exists && y < 0.6 {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)).tap()
            _ = box.waitForExistence(timeout: 3)
            y += 0.04
        }
        XCTAssertTrue(box.exists, "no text of the invoice could be picked")
        XCTAssertFalse((box.value as? String ?? "").isEmpty, "the old words are not in the box")
        snap(app, "15-text-typing")
        box.typeText(" Amit")
        XCTAssertTrue((box.value as? String ?? "").hasSuffix(" Amit"))
        XCTAssertTrue(app.buttons["inlineBold"].waitForExistence(timeout: 5))
        app.buttons["inlineBold"].tap()
        app.buttons["inlineColor-blue"].tap()
        app.buttons["inlineDone"].tap()
        XCTAssertTrue(toast(app, "Text changed"))
        XCTAssertFalse(box.exists)
        snap(app, "16-text-edited")
    }

    func testToolsConvertMergeAndOpen() {
        let app = launch(pro: true)
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["toolsButton"].exists, "Home has Import PDF and Tools side by side")
        snap(app, "17-home-footer")
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(app.buttons["convert-pdfToWord"].waitForExistence(timeout: 5))
        snap(app, "18-tools")
        for id in ["pdfToWord", "wordToPDF", "pdfToJPG", "picturesToPDF", "excelToPDF", "powerPointToPDF", "pdfToText", "scan", "merge", "compress", "backup", "restore", "protect", "watermark"] {
            XCTAssertTrue(shown(app, "convert-" + id), "missing \(id)")
        }

        XCTAssertTrue(shown(app, "convert-pdfToWord"))
        app.buttons["convert-pdfToWord"].tap()
        let docs = app.buttons.matching(identifier: "toolDoc")
        XCTAssertTrue(docs.firstMatch.waitForExistence(timeout: 5))
        docs.firstMatch.tap()
        let title = app.staticTexts["toolResultTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertEqual(title.label, "Word file ready")
        XCTAssertTrue(app.buttons["toolSave"].exists)
        XCTAssertTrue(app.buttons["toolShare"].exists)
        snap(app, "19-word-ready")
        app.buttons["toolDone"].tap()

        XCTAssertTrue(shown(app, "convert-merge"))
        app.buttons["convert-merge"].tap()
        XCTAssertTrue(docs.firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["mergeChosen"].isEnabled, "two PDFs are needed")
        docs.element(boundBy: 0).tap()
        docs.element(boundBy: 1).tap()
        app.buttons["mergeChosen"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 30))
        XCTAssertEqual(title.label, "PDFs joined")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 15), "the joined PDF did not open")
        snap(app, "20-merged-open")
    }

    func testAutoFillFromMyDetails() {
        let app = launch(pro: true)
        open(app, "Service Agreement")
        moreMenu(app, "Fill Form")
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["autoFillButton"].exists)
        // Nothing saved yet: the details are asked for first.
        app.buttons["autoFillButton"].tap()
        let first = app.textFields["detail-firstName"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        first.tap()
        first.typeText("Jordan")
        let last = app.textFields["detail-lastName"]
        last.tap()
        last.typeText("Lee")
        snap(app, "21-my-details")
        app.buttons["saveDetailsButton"].tap()
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        XCTAssertEqual(name.value as? String, "Jordan Lee")
        snap(app, "22-auto-filled")
        app.buttons["saveFormButton"].tap()
        XCTAssertTrue(toast(app, "Form saved"))
    }

    func testPrintedFormIsFilledFromDetails() {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-longToasts", "-mockPlans", "-skipIntro", "-forcePro", "-formSample"]
        app.launch()
        open(app, "Membership Form")
        moreMenu(app, "Fill Form")
        let name = app.textFields["blank-0"]
        XCTAssertTrue(name.waitForExistence(timeout: 20), "the blanks of the printed form were not found")
        XCTAssertTrue(app.textFields["blank-8"].exists || app.staticTexts["smartFillNote"].exists)
        // Nothing saved yet: the first answer is typed here, and kept for the next form.
        name.tap()
        name.typeText("Jordan Lee")
        snap(app, "23-printed-form-answers")
        let fill = app.buttons["smartFillButton"]
        var swipes = 0
        while !fill.isHittable && swipes < 6 {
            app.swipeUp()
            swipes += 1
        }
        fill.tap()
        XCTAssertTrue(toast(app, "Form filled"))
        snap(app, "24-printed-form-filled")
        moreMenu(app, "Fill Form")
        XCTAssertTrue(name.waitForExistence(timeout: 20))
        XCTAssertEqual(name.value as? String, "Jordan Lee", "the typed name was not remembered")
    }
}
