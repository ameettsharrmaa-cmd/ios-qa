import XCTest

/// The app exactly as it ships now (everything free, no test switches except fresh data and sample PDFs):
/// every screen is opened and every button is pressed at least once.
final class ShippingUITests: XCTestCase {

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String] = ["-sampleData"]) -> XCUIApplication {
        let app = XCUIApplication()
        // -longToasts only keeps messages on screen longer, so a slow Mac can still read them.
        app.launchArguments += ["-resetData", "-longToasts"] + extra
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

    private func open(_ app: XCUIApplication, _ name: String) {
        let card = app.buttons.matching(identifier: "docCard")
            .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 15), "missing \(name)")
        card.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 10))
    }

    private func toast(_ app: XCUIApplication, _ text: String) -> Bool {
        app.staticTexts.matching(identifier: "toast").matching(NSPredicate(format: "label == %@", text)).firstMatch
            .waitForExistence(timeout: 10)
    }

    private func drag(_ el: XCUIElement, from a: CGVector, to b: CGVector) {
        el.coordinate(withNormalizedOffset: a).press(forDuration: 0.05, thenDragTo: el.coordinate(withNormalizedOffset: b))
    }

    private func hittable(_ el: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND hittable == true"), object: el)
        return XCTWaiter().wait(for: [ready], timeout: timeout) == .completed
    }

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

    private func moreMenu(_ app: XCUIApplication, _ item: String) {
        XCTAssertTrue(hittable(app.buttons["moreMenu"]), "the ••• menu cannot be opened")
        app.buttons["moreMenu"].tap()
        let button = app.buttons[item]
        XCTAssertTrue(button.waitForExistence(timeout: 8), "missing menu item \(item)")
        button.tap()
    }

    /// Closes a screen of iOS itself (file picker, photo picker, share sheet) and waits for `back` to be usable again.
    private func closeSystemScreen(_ app: XCUIApplication, back: XCUIElement, _ what: String) {
        Thread.sleep(forTimeInterval: 3) // these screens load in a process of their own
        var pressed = false
        for label in ["Cancel", "Close"] {
            let button = app.buttons[label].firstMatch
            if button.exists && button.isHittable {
                button.tap()
                pressed = true
                break
            }
        }
        if !pressed {
            // No such button (the file picker inside a folder): pull the sheet down by its top. Asking about a
            // button that lies under the sheet would fail the test, so this comes first.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
                .press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)))
            Thread.sleep(forTimeInterval: 2)
        }
        if !hittable(back, timeout: 4) {
            // The round X at the top left of the photo and file pickers.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.11, dy: 0.125)).tap()
        }
        if !hittable(back, timeout: 4) {
            app.swipeDown(velocity: .fast)
        }
        if !hittable(back, timeout: 4) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap()
        }
        XCTAssertTrue(hittable(back, timeout: 8), "\(what): the app did not come back")
    }

    /// Really saves in the save screen of iOS and waits for the app’s question. The inside of that screen comes from
    /// the Files app: on a test Mac it stayed white for up to a minute the first time, so there is a lot of patience
    /// here. A screen that never fills still fails the test. The seconds are written to the log.
    private func saveInFiles(_ app: XCUIApplication, _ what: String) {
        let save = app.buttons["Save"].firstMatch
        let opened = Date()
        XCTAssertTrue(save.waitForExistence(timeout: 150), "\(what): the save screen did not open")
        print("SAVESCREEN|\(what)|filled after \(Int(Date().timeIntervalSince(opened))) s")
        Thread.sleep(forTimeInterval: 2)
        save.tap()
        let tapped = Date()
        let saved = app.alerts["Saved"]
        var answered = false
        while !saved.exists && Date().timeIntervalSince(tapped) < 120 {
            // A file of that name is there from the time before: iOS asks what to do.
            if !answered {
                for label in ["Replace", "Keep Both"] {
                    let button = app.buttons[label].firstMatch
                    if button.exists {
                        button.tap()
                        answered = true
                        break
                    }
                }
            }
            Thread.sleep(forTimeInterval: 1)
        }
        print("SAVESCREEN|\(what)|saved after \(Int(Date().timeIntervalSince(tapped))) s, asked about the old file: \(answered)")
        XCTAssertTrue(saved.exists, "\(what): the app did not ask what to do next")
    }

    // MARK: Home

    func testHomeEveryButton() {
        let app = launch()
        let cards = app.buttons.matching(identifier: "docCard")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        XCTAssertEqual(cards.count, 3)
        XCTAssertFalse(app.buttons["crownButton"].exists, "nothing is sold in this version")
        XCTAssertTrue(app.buttons["importButton"].exists)
        XCTAssertTrue(app.buttons["toolsButton"].exists)

        // Every tool of the row asks which PDF, and can be cancelled.
        let quick = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quick-'"))
        XCTAssertGreaterThanOrEqual(quick.count, 5)
        for id in ["draw", "pages", "merge", "split", "compress", "protect", "watermark"].map({ "quick-" + $0 }) {
            let tile = app.buttons[id]
            XCTAssertTrue(tile.waitForExistence(timeout: 8), "no \(id)")
            // Bring the tile fully onto the screen; the row scrolls sideways.
            let screen = app.frame
            var tries = 0
            while (tile.frame.maxX > screen.maxX || tile.frame.minX < screen.minX) && tries < 8 {
                let move: CGFloat = tile.frame.maxX > screen.maxX ? 120 : -120
                let middle = app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: screen.midX, dy: tile.frame.midY))
                middle.withOffset(CGVector(dx: move / 2, dy: 0))
                    .press(forDuration: 0.1, thenDragTo: middle.withOffset(CGVector(dx: -move / 2, dy: 0)),
                           withVelocity: .slow, thenHoldForDuration: 0.5)
                Thread.sleep(forTimeInterval: 0.6)
                tries += 1
            }
            tile.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).tap()
            XCTAssertTrue(app.buttons["pickCard"].firstMatch.waitForExistence(timeout: 8), "\(id) did not ask which PDF")
            app.buttons["Cancel"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 1.2)
            XCTAssertTrue(hittable(app.buttons["toolsButton"]))
        }

        // The newest PDF at the top opens, and so do its Sign and Fill buttons.
        app.buttons["latestPDF"].tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["latest-fill"]))
        app.buttons["latest-fill"].tap()
        XCTAssertTrue(app.navigationBars["Fill Form"].waitForExistence(timeout: 10))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.firstMatch.tap()

        // My signature card opens the pad.
        XCTAssertTrue(hittable(app.buttons["signatureCard"]))
        app.buttons["signatureCard"].tap()
        XCTAssertTrue(element(app, "signatureCanvas").waitForExistence(timeout: 8))
        app.buttons["Cancel"].firstMatch.tap()

        // Import PDF opens the file picker of iOS.
        XCTAssertTrue(hittable(app.buttons["importButton"]))
        app.buttons["importButton"].tap()
        closeSystemScreen(app, back: app.buttons["toolsButton"], "Import PDF")
        snap(app, "30-home")
    }

    func testHomeRenameDuplicateDelete() {
        let app = launch()
        let cards = app.buttons.matching(identifier: "docCard")
        XCTAssertTrue(cards.firstMatch.waitForExistence(timeout: 15))
        let notes = cards.matching(NSPredicate(format: "label CONTAINS 'Meeting Notes'")).firstMatch

        notes.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 8))
        for item in ["Sign", "Fill Form", "Duplicate", "Delete"] { XCTAssertTrue(app.buttons[item].exists, "menu has no \(item)") }
        snap(app, "31-pdf-menu")
        app.buttons["Rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.typeText(" 2")
        app.alerts.buttons["Save"].tap()
        let renamed = cards.matching(NSPredicate(format: "label CONTAINS 'Meeting Notes 2'")).firstMatch
        XCTAssertTrue(renamed.waitForExistence(timeout: 8), "the new name is not shown")

        renamed.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 8))
        app.buttons["Duplicate"].tap()
        XCTAssertTrue(toast(app, "Copy created"))
        let four = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 4"), object: cards)
        XCTAssertEqual(XCTWaiter().wait(for: [four], timeout: 8), .completed)

        let invoice = cards.matching(NSPredicate(format: "label CONTAINS 'Invoice'")).firstMatch
        invoice.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 8))
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete \u{201C}'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 8), "deleting is not asked about first")
        confirm.tap()
        XCTAssertTrue(toast(app, "PDF deleted"))
        let three = XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 3"), object: cards)
        XCTAssertEqual(XCTWaiter().wait(for: [three], timeout: 8), .completed)
    }

    // MARK: Tools

    func testToolsEveryConverter() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 15))
        app.buttons["toolsButton"].tap()
        let merge = app.buttons["convert-merge"]
        XCTAssertTrue(merge.waitForExistence(timeout: 8))
        let title = app.staticTexts["toolResultTitle"]
        let docs = app.buttons.matching(identifier: "toolDoc")

        // PDF to JPG, PDF to Text, PDF to Word: choose a PDF, get files to save or share.
        for (tool, expected) in [("convert-pdfToJPG", "picture"), ("convert-pdfToText", "Text file ready"), ("convert-pdfToWord", "Word file ready")] {
            XCTAssertTrue(hittable(app.buttons[tool]), "\(tool) cannot be pressed")
            app.buttons[tool].tap()
            XCTAssertTrue(docs.firstMatch.waitForExistence(timeout: 8))
            docs.firstMatch.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 40), "\(tool) gave no result")
            XCTAssertTrue(title.label.contains(expected), "\(tool): \(title.label)")
            XCTAssertTrue(app.buttons["toolSave"].exists)
            XCTAssertTrue(app.buttons["toolShare"].exists)
            if tool == "convert-pdfToText" {
                snap(app, "32-text-ready")
                app.buttons["toolShare"].tap()
                closeSystemScreen(app, back: app.buttons["toolDone"], "Share")
                app.buttons["toolSave"].tap()
                closeSystemScreen(app, back: app.buttons["toolDone"], "Save to Files")
            }
            app.buttons["toolDone"].tap()
        }

        // Compress: a copy is made, or the app says the PDF cannot get smaller.
        XCTAssertTrue(hittable(app.buttons["convert-compress"]))
        app.buttons["convert-compress"].tap()
        XCTAssertTrue(docs.firstMatch.waitForExistence(timeout: 8))
        docs.firstMatch.tap()
        let cannot = app.alerts["That didn't work"]
        let answered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in title.exists || cannot.exists }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [answered], timeout: 60), .completed, "Compress gave no answer")
        if cannot.exists {
            cannot.buttons["OK"].tap()
            app.navigationBars.buttons.firstMatch.tap()
        } else {
            XCTAssertEqual(title.label, "PDF made smaller")
            app.buttons["toolDone"].tap()
        }

        // Back Up: one file with every PDF.
        XCTAssertTrue(hittable(app.buttons["convert-backup"]))
        app.buttons["convert-backup"].tap()
        XCTAssertTrue(title.waitForExistence(timeout: 40))
        XCTAssertEqual(title.label, "Backup ready")
        snap(app, "33-backup-ready")
        app.buttons["toolDone"].tap()

        // Scan needs a real camera: on a simulator the app says so instead of doing nothing.
        XCTAssertTrue(hittable(app.buttons["convert-scan"]))
        app.buttons["convert-scan"].tap()
        if cannot.waitForExistence(timeout: 5) {
            cannot.buttons["OK"].tap()
        } else {
            closeSystemScreen(app, back: merge, "Scan")
        }

        // These open screens of iOS itself.
        for tool in ["convert-restore", "convert-wordToPDF", "convert-picturesToPDF"] {
            XCTAssertTrue(hittable(app.buttons[tool]), "\(tool) cannot be pressed")
            app.buttons[tool].tap()
            closeSystemScreen(app, back: merge, tool)
        }

        app.buttons["toolsClose"].tap()
        XCTAssertTrue(hittable(app.buttons["importButton"]))
    }

    // MARK: Editor

    func testEditorEveryToolAndStyle() {
        let app = launch()
        open(app, "Meeting Notes")
        let canvas = element(app, "drawingCanvas")

        // Marking tools need selected text and say so.
        for tool in ["tool-highlight", "tool-underline", "tool-strikeout"] {
            tapTool(app, tool)
            XCTAssertTrue(toast(app, "Select text first: long-press a word"), "\(tool) said nothing")
            Thread.sleep(forTimeInterval: 2.6) // let the message go before the next one
        }

        // Pen with every colour and width.
        tapTool(app, "tool-pen")
        for color in ["black", "crimson", "blue", "green", "orange", "purple", "gray"] {
            let swatch = app.buttons["color-\(color)"]
            XCTAssertTrue(swatch.waitForExistence(timeout: 5), "no colour \(color)")
            swatch.tap()
            XCTAssertTrue(swatch.isSelected, "\(color) is not shown as chosen")
        }
        for width in ["width-2", "width-4", "width-8"] {
            app.buttons[width].tap()
            XCTAssertTrue(app.buttons[width].isSelected)
        }
        drag(canvas, from: CGVector(dx: 0.2, dy: 0.72), to: CGVector(dx: 0.6, dy: 0.78))
        XCTAssertTrue(app.buttons["undoButton"].isEnabled)
        app.buttons["undoButton"].tap()
        XCTAssertTrue(toast(app, "Undone"))
        app.buttons["redoButton"].tap()
        XCTAssertTrue(toast(app, "Redone"))

        // Shapes.
        for tool in ["tool-rectangle", "tool-oval", "tool-arrow"] {
            tapTool(app, tool)
            drag(canvas, from: CGVector(dx: 0.55, dy: 0.62), to: CGVector(dx: 0.85, dy: 0.72))
        }

        // Text in every size, bold.
        tapTool(app, "tool-text")
        for size in ["size-11", "size-14", "size-18", "size-24"] {
            XCTAssertTrue(app.buttons[size].waitForExistence(timeout: 5), "no \(size)")
            app.buttons[size].tap()
            XCTAssertTrue(app.buttons[size].isSelected)
        }
        app.buttons["textBold"].tap()
        XCTAssertTrue(app.buttons["textBold"].isSelected)
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.85)).tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.typeText("Checked")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(toast(app, "Text added"))
        // Cancel leaves the page alone.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.9)).tap()
        XCTAssertTrue(app.alerts.buttons["Cancel"].waitForExistence(timeout: 8))
        app.alerts.buttons["Cancel"].tap()

        // Sticky note.
        tapTool(app, "tool-note")
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.2)).tap()
        let note = app.alerts.textFields.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 8))
        note.typeText("Ask Sam")
        app.alerts.buttons["Add"].tap()
        XCTAssertTrue(toast(app, "Note added"))
        snap(app, "34-every-tool")

        tapTool(app, "tool-select")
        XCTAssertTrue(app.buttons["tool-select"].isSelected)
    }

    func testEditTextCancelDeleteAndColours() {
        let app = launch()
        open(app, "Invoice")
        let canvas = element(app, "drawingCanvas")
        tapTool(app, "tool-editText")
        let box = app.textViews["inlineTextEditor"]

        func pick() {
            var y = 0.08
            while !box.exists && y < 0.6 {
                canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)).tap()
                _ = box.waitForExistence(timeout: 3)
                y += 0.04
            }
            XCTAssertTrue(box.exists, "no text could be picked")
        }

        // Cancel changes nothing.
        pick()
        box.typeText("zzz")
        app.buttons["inlineCancel"].tap()
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertFalse(box.exists, "Cancel did not close the box")
        XCTAssertFalse(app.buttons["undoButton"].isEnabled, "Cancel must not change the page")

        // Every colour of the bar can be pressed, then Done. The words are typed first: a space typed after
        // a button of the bar was pressed would press that button again.
        pick()
        box.typeText(" ok")
        for color in ["black", "crimson", "blue", "green", "orange", "purple", "gray"] {
            let dot = app.buttons["inlineColor-\(color)"]
            XCTAssertTrue(dot.waitForExistence(timeout: 5), "no colour \(color) above the keyboard")
            if dot.isHittable { dot.tap() }
        }
        app.buttons["inlineBold"].tap()
        snap(app, "35-edit-text-bar")
        app.buttons["inlineDone"].tap()
        XCTAssertTrue(toast(app, "Text changed"))

        // Delete removes the text, and Undo brings it back.
        Thread.sleep(forTimeInterval: 2.6)
        pick()
        let delete = app.buttons["inlineDelete"]
        XCTAssertTrue(delete.waitForExistence(timeout: 5))
        delete.tap()
        XCTAssertTrue(toast(app, "Text removed"))
        app.buttons["undoButton"].tap()
        XCTAssertTrue(toast(app, "Undone"))
    }

    func testExportShareAndSave() {
        let app = launch()
        open(app, "Meeting Notes")
        // Export in the tray offers both ways.
        app.buttons["footerExport"].tap()
        XCTAssertTrue(app.buttons["Share\u{2026}"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Save to Files\u{2026}"].exists)
        snap(app, "36-export-choices")
        app.buttons["Share\u{2026}"].tap()
        closeSystemScreen(app, back: app.buttons["footerExport"], "Share")

        app.buttons["footerExport"].tap()
        XCTAssertTrue(app.buttons["Save to Files\u{2026}"].waitForExistence(timeout: 8))
        app.buttons["Save to Files\u{2026}"].tap()
        // Saved for real; the app asks whether to go on. Keep Editing stays in the editor.
        saveInFiles(app, "Save to Files")
        snap(app, "41-saved-question")
        app.alerts["Saved"].buttons["Keep Editing"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]), "Keep Editing left the editor")

        // The arrow at the top shares directly.
        app.buttons["shareButton"].tap()
        closeSystemScreen(app, back: app.buttons["footerExport"], "Share at the top")

        // Save to… in the menu.
        moreMenu(app, "Save to\u{2026}")
        saveInFiles(app, "Save to")
        // Done goes back to Home.
        app.alerts["Saved"].buttons["Done"].tap()
        XCTAssertTrue(hittable(app.buttons["importButton"], timeout: 15), "Done did not go back to Home")
    }

    /// Save, go on editing, save again to the same place: what people do all the time.
    func testSavingTwiceInTheSamePlace() {
        let app = launch()
        open(app, "Invoice")
        for round in 1...2 {
            app.buttons["footerExport"].tap()
            XCTAssertTrue(app.buttons["Save to Files\u{2026}"].waitForExistence(timeout: 8))
            app.buttons["Save to Files\u{2026}"].tap()
            saveInFiles(app, "save \(round)")
            app.alerts["Saved"].buttons["Keep Editing"].tap()
            XCTAssertTrue(hittable(app.buttons["footerExport"]))
        }
    }

    /// The file saved yesterday is replaced after the app was opened again.
    func testSavingOverAFileFromBefore() {
        for round in 1...2 {
            let app = launch() // fresh start; files saved outside the library stay
            open(app, "Service Agreement")
            app.buttons["footerExport"].tap()
            XCTAssertTrue(app.buttons["Save to Files\u{2026}"].waitForExistence(timeout: 8))
            app.buttons["Save to Files\u{2026}"].tap()
            saveInFiles(app, "start \(round)")
            app.alerts["Saved"].buttons["Done"].tap()
            XCTAssertTrue(hittable(app.buttons["importButton"], timeout: 15))
            app.terminate()
        }
    }

    /// The same page changes many times over, on a PDF with form fields: once in a while the app froze here.
    func testPagesManyTimesOnAForm() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Pages")
        XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 20))
        for round in 1...8 {
            app.buttons["addBlankPageButton"].tap()
            XCTAssertTrue(app.navigationBars["Pages (3)"].waitForExistence(timeout: 20), "round \(round): no page was added")
            app.buttons["pageMenu-0"].tap()
            XCTAssertTrue(app.buttons["Rotate"].waitForExistence(timeout: 20))
            app.buttons["Rotate"].tap()
            app.buttons["pageMenu-2"].tap()
            XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 20))
            app.buttons["Delete"].tap()
            let confirm = app.buttons["Delete Page 3"]
            XCTAssertTrue(confirm.waitForExistence(timeout: 20), "round \(round): deleting was not asked about")
            confirm.tap()
            XCTAssertTrue(app.navigationBars["Pages (2)"].waitForExistence(timeout: 20), "round \(round): the page is still there")
            print("PAGESROUND|\(round)")
        }
        app.buttons["Done"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"], timeout: 15))
    }

    /// Only the share sheet and the Files screen of iOS: does Replace finish there?
    func testDiagShareSheetReplace() {
        let app = launch()
        open(app, "Service Agreement")
        for round in 1...2 {
            app.buttons["footerExport"].tap()
            XCTAssertTrue(app.buttons["Share\u{2026}"].waitForExistence(timeout: 20))
            app.buttons["Share\u{2026}"].tap()
            Thread.sleep(forTimeInterval: 15)
            let cell = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
            XCTAssertTrue(cell.waitForExistence(timeout: 60))
            cell.tap()
            let save = app.buttons["Save"].firstMatch
            XCTAssertTrue(save.waitForExistence(timeout: 150), "round \(round) save screen")
            Thread.sleep(forTimeInterval: 4)
            snap(app, "diag-\(round)-before")
            save.tap()
            let start = Date()
            var replaced = false
            while Date().timeIntervalSince(start) < 120 {
                if !replaced, app.buttons["Replace"].firstMatch.exists { app.buttons["Replace"].firstMatch.tap(); replaced = true }
                if !save.exists && !app.activityIndicators.firstMatch.exists && !app.buttons["Replace"].firstMatch.exists { break }
                Thread.sleep(forTimeInterval: 1)
            }
            print("DIAG|\(round)|\(Int(Date().timeIntervalSince(start))) s|replaced \(replaced)")
            Thread.sleep(forTimeInterval: 5)
            snap(app, "diag-\(round)-after")
            XCTAssertTrue(hittable(app.buttons["footerExport"], timeout: 60), "round \(round): iOS did not finish")
        }
    }

    func testEveryMenuSheetOpensAndCloses() {
        let app = launch()
        open(app, "Service Agreement")
        let back = app.buttons["footerExport"]

        moreMenu(app, "Fill Form")
        XCTAssertTrue(app.buttons["autoFillButton"].waitForExistence(timeout: 8))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(back))

        moreMenu(app, "Pages")
        XCTAssertTrue(app.buttons["addBlankPageButton"].waitForExistence(timeout: 8))
        XCTAssertTrue(element(app, "pageGrid").exists)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(hittable(back))

        moreMenu(app, "Merge PDFs")
        XCTAssertTrue(app.buttons["confirmMergeButton"].waitForExistence(timeout: 8))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(back))

        moreMenu(app, "Extract or Split")
        XCTAssertTrue(app.textFields["rangeField"].waitForExistence(timeout: 8))
        XCTAssertTrue(element(app, "extractSplitView").exists)
        // The second tab splits the PDF in two.
        let split = app.segmentedControls.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'split'")).firstMatch
        XCTAssertTrue(split.exists, "no Split tab")
        split.tap()
        XCTAssertTrue(app.buttons["splitButton"].waitForExistence(timeout: 8))
        XCTAssertTrue(element(app, "splitStepper").exists)
        snap(app, "37-split")
        app.buttons["splitButton"].tap()
        XCTAssertTrue(app.staticTexts["toast"].waitForExistence(timeout: 10), "Split said nothing")
        if app.buttons["Close"].firstMatch.exists && app.buttons["Close"].firstMatch.isHittable { app.buttons["Close"].firstMatch.tap() }
        XCTAssertTrue(hittable(back))

        moreMenu(app, "Compress")
        XCTAssertTrue(app.buttons["compressAction"].waitForExistence(timeout: 8))
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(hittable(back))

        moreMenu(app, "Watermark")
        let mark = app.textFields["watermarkField"]
        XCTAssertTrue(mark.waitForExistence(timeout: 8))
        mark.tap()
        mark.typeText(" 2")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(hittable(back))

        // A password is added and taken away again.
        moreMenu(app, "Add Password")
        XCTAssertTrue(element(app, "protectView").waitForExistence(timeout: 8))
        let password = app.secureTextFields["passwordField"]
        password.tap()
        password.typeText("1234")
        let again = app.secureTextFields["confirmPasswordField"]
        again.tap()
        again.typeText("1234")
        app.buttons["protectButton"].tap()
        XCTAssertTrue(toast(app, "Password added"))
        Thread.sleep(forTimeInterval: 2.6)
        moreMenu(app, "Remove Password")
        XCTAssertTrue(app.buttons["removePasswordButton"].waitForExistence(timeout: 8))
        app.buttons["removePasswordButton"].tap()
        XCTAssertTrue(toast(app, "Password removed"))
    }

    // MARK: Signature

    func testSignaturePadEveryButton() {
        let app = launch()
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        let pad = element(app, "signatureCanvas")
        XCTAssertTrue(pad.waitForExistence(timeout: 8))
        let save = app.buttons["saveSignatureButton"]

        drag(pad, from: CGVector(dx: 0.15, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.3))
        drag(pad, from: CGVector(dx: 0.5, dy: 0.3), to: CGVector(dx: 0.85, dy: 0.65))
        XCTAssertTrue(save.isEnabled)
        app.buttons["Undo Stroke"].tap()
        XCTAssertTrue(save.isEnabled, "one stroke is left")
        app.buttons["Clear"].tap()
        XCTAssertFalse(save.isEnabled, "nothing to save after Clear")

        // From Photos and From Files open the pickers of iOS.
        app.buttons["signatureFromPhotos"].tap()
        closeSystemScreen(app, back: app.buttons["signatureFromFiles"], "From Photos")
        app.buttons["signatureFromFiles"].tap()
        closeSystemScreen(app, back: app.buttons["signatureFromPhotos"], "From Files")
        snap(app, "38-signature-pad")

        drag(pad, from: CGVector(dx: 0.15, dy: 0.6), to: CGVector(dx: 0.5, dy: 0.3))
        drag(pad, from: CGVector(dx: 0.5, dy: 0.3), to: CGVector(dx: 0.85, dy: 0.65))
        save.tap()
        XCTAssertTrue(element(app, "signaturePlacement").waitForExistence(timeout: 8))

        // Redraw goes back to the pad; Cancel leaves the page unsigned.
        app.buttons["redrawSignatureButton"].tap()
        XCTAssertTrue(pad.waitForExistence(timeout: 8))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertFalse(app.buttons["undoButton"].isEnabled, "nothing was placed")

        // The saved signature is placed with Place.
        app.buttons["signButton"].tap()
        XCTAssertTrue(element(app, "signaturePlacement").waitForExistence(timeout: 8))
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(toast(app, "Signature placed"))
        snap(app, "39-signed-black")
    }

    // MARK: My Details

    func testMyDetailsEveryFieldIsKept() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Fill Form")
        XCTAssertTrue(app.buttons["myDetailsButton"].waitForExistence(timeout: 8))
        app.buttons["myDetailsButton"].tap()

        let values: [(String, String)] = [
            ("detail-firstName", "Jordan"), ("detail-lastName", "Lee"), ("detail-birthDate", "4 May 1990"),
            ("detail-email", "jordan@example.com"), ("detail-phone", "5550100"), ("detail-street", "12 Oak Road"),
            ("detail-city", "Springfield"), ("detail-state", "IL"), ("detail-zip", "62701"), ("detail-country", "USA"),
            ("detail-company", "Lee Design"),
        ]
        func reach(_ id: String) -> XCUIElement {
            let field = app.textFields[id]
            var swipes = 0
            while !(field.exists && field.isHittable) && swipes < 8 {
                app.swipeUp()
                swipes += 1
            }
            XCTAssertTrue(field.exists && field.isHittable, "\(id) cannot be reached")
            return field
        }
        for (id, value) in values {
            let field = reach(id)
            // The keyboard changes kind between fields; tap again when the first tap did not give the field the cursor.
            var taps = 0
            repeat {
                field.tap()
                Thread.sleep(forTimeInterval: 0.8)
                taps += 1
            } while !((field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false) && taps < 4
            field.typeText(value)
        }
        snap(app, "40-my-details-full")
        app.buttons["saveDetailsButton"].tap()

        // Saving fills the form at once.
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        XCTAssertEqual(name.value as? String, "Jordan Lee")
        XCTAssertTrue(app.staticTexts["autoFillNote"].label.contains("filled"), app.staticTexts["autoFillNote"].label)

        // Everything is still there when the details are opened again; Cancel keeps them.
        app.buttons["myDetailsButton"].tap()
        XCTAssertTrue(app.textFields["detail-firstName"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.textFields["detail-firstName"].value as? String, "Jordan")
        XCTAssertEqual(app.textFields["detail-email"].value as? String, "jordan@example.com")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        app.buttons["saveFormButton"].tap()
        XCTAssertTrue(toast(app, "Form saved"))
    }
}
