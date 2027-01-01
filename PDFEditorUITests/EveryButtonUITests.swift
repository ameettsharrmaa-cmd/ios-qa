import XCTest

/// The buttons and events the other shipping tests only show or skip: each one is really used here, to its result.
extension ShippingUITests {

    // MARK: Helpers

    /// Presses a word of the page until iOS selects it.
    private func selectWord(_ app: XCUIApplication, x: CGFloat, y: CGFloat) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).press(forDuration: 1.2)
        Thread.sleep(forTimeInterval: 1)
    }

    /// Back from the editor to the home screen.
    private func goHome(_ app: XCUIApplication) {
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60))
    }

    private func card(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        shownCard(app, name)
    }

    private func enabled(_ el: XCUIElement, _ on: Bool = true) -> Bool {
        let wait = XCTNSPredicateExpectation(predicate: NSPredicate(format: "enabled == \(on)"), object: el)
        return XCTWaiter().wait(for: [wait], timeout: 40) == .completed
    }

    /// What is on the screen, for a failure inside a screen of iOS itself.
    private func explain(_ app: XCUIApplication, _ name: String) {
        snap(app, name)
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = name + "-tree"
        tree.lifetime = .keepAlways
        add(tree)
    }

    /// Saves the files of a finished tool in the save screen of iOS.
    private func saveToolFiles(_ app: XCUIApplication, _ what: String) {
        app.buttons["toolSave"].tap()
        let save = app.buttons["Save"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 150), "\(what): the save screen did not open")
        Thread.sleep(forTimeInterval: 2)
        save.tap()
        for label in ["Replace", "Keep Both"] where app.buttons[label].firstMatch.waitForExistence(timeout: 2) {
            app.buttons[label].firstMatch.tap()
            break
        }
        XCTAssertTrue(usable(app.buttons["toolDone"], timeout: 120), "\(what): the app did not come back after saving")
    }

    /// Chooses a file in the file picker of iOS.
    private func pickFile(_ app: XCUIApplication, _ name: String) {
        let byName = NSPredicate(format: "label CONTAINS[c] %@ OR identifier CONTAINS[c] %@", name, name)
        let file = app.cells.matching(byName).firstMatch
        if !file.waitForExistence(timeout: 60) {
            // The picker may open on Recents or on another place.
            for label in ["Browse", "On My iPhone"] {
                let button = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
                if button.exists { button.tap(); Thread.sleep(forTimeInterval: 3) }
                if file.exists { break }
            }
        }
        if !file.waitForExistence(timeout: 60) {
            explain(app, "picker-without-\(name)")
            XCTFail("\(name) is not in the file picker")
        }
        Thread.sleep(forTimeInterval: 1)
        file.tap()
        // Not the Open button of a result that is already there.
        let open = app.buttons.matching(NSPredicate(format: "label == 'Open' AND identifier != 'toolLook'")).firstMatch
        if open.waitForExistence(timeout: 4), open.isEnabled { open.tap() }
    }

    /// Chooses the newest photo in the photo picker of iOS (the drawn signature that qa.sh adds).
    private func pickPhoto(_ app: XCUIApplication, many: Bool, old: Bool = false) {
        let photos = app.images.matching(NSPredicate(format: "identifier BEGINSWITH 'PXG' OR label BEGINSWITH 'Photo,'"))
        if !photos.firstMatch.waitForExistence(timeout: 90) {
            explain(app, "photo-picker")
            XCTFail("no photo in the photo picker")
        }
        Thread.sleep(forTimeInterval: 2)
        explain(app, "photo-picker-open")
        // The photos every simulator has are years old; the drawn signature was added today.
        let newest = photos.matching(NSPredicate(format: (old ? "" : "NOT ") + "(label MATCHES '.*20[01][0-9].*')")).firstMatch
        (newest.exists ? newest : photos.firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        guard many else { return }
        Thread.sleep(forTimeInterval: 1)
        for label in ["Add", "Done"] where app.buttons[label].firstMatch.exists {
            app.buttons[label].firstMatch.tap()
            return
        }
        explain(app, "photo-picker-no-add")
        XCTFail("the photo picker has no Add button")
    }

    // MARK: Editor

    func testMarkingToolsOnSelectedText() {
        let app = launch()
        open(app, "Service Agreement")
        for (tool, message, y) in [("tool-highlight", "Highlight added", 0.240), ("tool-underline", "Underline added", 0.322),
                                   ("tool-strikeout", "Strike added", 0.354)] {
            selectWord(app, x: 0.25, y: CGFloat(y))
            tapTool(app, tool)
            XCTAssertTrue(toast(app, message), "\(tool) did nothing to the selected word")
            Thread.sleep(forTimeInterval: 2.6)
        }
        XCTAssertTrue(app.buttons["undoButton"].isEnabled)
        snap(app, "50-marked-text")
        for _ in 1...3 { app.buttons["undoButton"].tap(); Thread.sleep(forTimeInterval: 1) }
        XCTAssertTrue(enabled(app.buttons["undoButton"], false), "Undo did not take back all three marks")
    }

    func testEveryPageMenuButton() {
        let app = launch()
        open(app, "Service Agreement") // 2 pages
        for (page, item, message, count) in [(0, "Duplicate", "Page duplicated", 3), (0, "Insert Blank After", "Blank page added", 4),
                                             (0, "Move Later", "Page moved", 4), (3, "Move Earlier", "Page moved", 4)] {
            moreMenu(app, "Pages")
            let options = app.buttons["pageMenu-\(page)"]
            XCTAssertTrue(options.waitForExistence(timeout: 40))
            options.tap()
            let button = app.buttons[item].firstMatch
            XCTAssertTrue(button.waitForExistence(timeout: 40), "no \(item)")
            button.tap()
            XCTAssertTrue(app.navigationBars["Pages (\(count))"].waitForExistence(timeout: 40), "\(item): wrong number of pages")
            if item == "Move Earlier" { snap(app, "51-pages-moved") }
            app.buttons["Done"].firstMatch.tap()
            XCTAssertTrue(toast(app, message), "\(item) said nothing")
            XCTAssertTrue(hittable(app.buttons["footerExport"]))
        }
        // Dragging a page onto another moves it.
        moreMenu(app, "Pages")
        let first = app.buttons["pageMenu-0"], third = app.buttons["pageMenu-2"]
        XCTAssertTrue(third.waitForExistence(timeout: 40))
        first.coordinate(withNormalizedOffset: CGVector(dx: -0.4, dy: 1.6))
            .press(forDuration: 1.5, thenDragTo: third.coordinate(withNormalizedOffset: CGVector(dx: -0.4, dy: 1.6)),
                   withVelocity: .slow, thenHoldForDuration: 1)
        Thread.sleep(forTimeInterval: 2)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(toast(app, "Page moved"), "dragging a page did not move it")
    }

    func testExtractByTappingPagesAndSplitStepper() {
        let app = launch()
        open(app, "Service Agreement")
        moreMenu(app, "Extract or Split")
        let field = app.textFields["rangeField"], extract = app.buttons["extractButton"]
        XCTAssertTrue(app.buttons["stripPage-1"].waitForExistence(timeout: 40))
        XCTAssertFalse(extract.isEnabled, "nothing is chosen yet")
        // A page that is not there is refused.
        field.tap()
        field.typeText("9")
        XCTAssertTrue(app.staticTexts["Use page numbers from 1 to 2."].waitForExistence(timeout: 40))
        XCTAssertFalse(extract.isEnabled)
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        // Tapping chooses a page, tapping again lets it go.
        app.buttons["stripPage-0"].tap()
        XCTAssertEqual(field.value as? String, "1")
        app.buttons["stripPage-1"].tap()
        XCTAssertEqual(field.value as? String, "1-2")
        app.buttons["stripPage-0"].tap()
        XCTAssertEqual(field.value as? String, "2")
        snap(app, "52-extract")
        extract.tap()
        XCTAssertTrue(hittable(app.buttons["toolDone"], timeout: 60))
        app.buttons["toolDone"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))

        // Three pages: the split can be moved with the stepper.
        moreMenu(app, "Pages")
        XCTAssertTrue(app.buttons["addBlankPageButton"].waitForExistence(timeout: 40))
        app.buttons["addBlankPageButton"].tap()
        XCTAssertTrue(app.navigationBars["Pages (3)"].waitForExistence(timeout: 40))
        app.buttons["Done"].firstMatch.tap()
        moreMenu(app, "Extract or Split")
        let split = app.segmentedControls.buttons["Split"]
        XCTAssertTrue(split.waitForExistence(timeout: 40))
        split.tap()
        let more = app.steppers.firstMatch.buttons.element(boundBy: 1)
        XCTAssertTrue(more.waitForExistence(timeout: 40))
        more.tap()
        XCTAssertTrue(app.staticTexts["Part 1: pages 1\u{2013}2. Part 2: pages 3\u{2013}3."].waitForExistence(timeout: 40), "the stepper did not move the split")
        app.steppers.firstMatch.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Part 1: pages 1\u{2013}1. Part 2: pages 2\u{2013}3."].waitForExistence(timeout: 40))
        app.buttons["splitButton"].tap()
        XCTAssertTrue(hittable(app.buttons["toolDone"], timeout: 60))
        XCTAssertTrue(app.buttons["toolSave"].exists && app.buttons["toolShare"].exists)
        app.buttons["toolDone"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
        goHome(app)
        for name in ["(pages 2)", "(part 1)", "(part 2)"] {
            XCTAssertTrue(card(app, name).exists, "\(name) is not in the library")
        }
    }

    func testCompressInEveryQuality() {
        let app = launch()
        open(app, "Invoice")
        moreMenu(app, "Compress")
        let action = app.buttons["compressAction"]
        XCTAssertTrue(action.waitForExistence(timeout: 40))
        for quality in ["High", "Medium", "Smallest"] {
            app.segmentedControls.buttons[quality].tap()
            XCTAssertTrue(app.segmentedControls.buttons[quality].isSelected)
            action.tap()
            let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Save' OR label BEGINSWITH 'Keep'"), object: action)
            XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 60), .completed, "\(quality) gave no result")
        }
        snap(app, "53-compress")
        let anyway = app.buttons["compressAnyway"]
        (anyway.exists ? anyway : action).tap()
        XCTAssertTrue(app.staticTexts["Compressed copy saved"].waitForExistence(timeout: 40))
        XCTAssertTrue(hittable(app.buttons["toolSave"]) && hittable(app.buttons["toolShare"]))
        snap(app, "75-compressed-copy")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(app.navigationBars.staticTexts.matching(NSPredicate(format: "label CONTAINS 'compressed'")).firstMatch.waitForExistence(timeout: 40), "the copy did not open")
        goHome(app)
        XCTAssertTrue(card(app, "(compressed)").waitForExistence(timeout: 40))
    }

    func testPasswordWrongThenRight() {
        let app = launch()
        open(app, "Invoice")
        moreMenu(app, "Add Password")
        let password = app.secureTextFields["passwordField"].firstMatch
        XCTAssertTrue(app.buttons["protectButton"].waitForExistence(timeout: 40))
        let new = password.exists ? password : app.secureTextFields.element(boundBy: 0)
        new.tap()
        new.typeText("1234")
        let again = app.secureTextFields.element(boundBy: 1)
        again.tap()
        again.typeText("1234")
        app.buttons["protectButton"].tap()
        XCTAssertTrue(toast(app, "Password added"))
        goHome(app)

        // Cancel goes back home.
        let ask = app.alerts["Password Protected"]
        card(app, "Invoice").tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 40), "a locked PDF opened without asking")
        ask.buttons["Cancel"].tap()
        XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60), "Cancel did not go back")

        // A wrong password is refused, and the question can be opened again.
        card(app, "Invoice").tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 40))
        ask.secureTextFields.firstMatch.typeText("9999")
        ask.buttons["Open"].tap()
        XCTAssertTrue(toast(app, "Wrong password"))
        XCTAssertFalse(app.buttons["tool-select"].exists, "a wrong password opened the PDF")
        snap(app, "54-locked")
        app.buttons["Enter Password"].tap()
        XCTAssertTrue(ask.waitForExistence(timeout: 40))
        ask.secureTextFields.firstMatch.typeText("1234")
        ask.buttons["Open"].tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 40), "the right password did not open it")
    }

    /// The signature starts bottom right, can be dragged to the top left, and stays where it was left.
    func testSignatureStartsBottomRightAndGoesAnywhere() {
        let app = launch(["-sampleData", "-sampleSignature"])
        open(app, "Invoice")
        app.buttons["signButton"].tap()
        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 40))
        Thread.sleep(forTimeInterval: 2) // it looks at the page once more after opening
        let screen = app.frame, first = placement.frame
        XCTAssertGreaterThan(first.midX, screen.midX, "not on the right")
        XCTAssertGreaterThan(first.midY, screen.midY, "not at the bottom")
        XCTAssertLessThan(first.maxY, app.buttons["placeSignatureButton"].frame.minY, "under the buttons")
        snap(app, "67-signature-start")

        let from = placement.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.35)))
        Thread.sleep(forTimeInterval: 1)
        // It follows the finger: it ends where the finger ends.
        XCTAssertEqual(placement.frame.midX, screen.width * 0.3, accuracy: 25, "did not follow the finger sideways")
        XCTAssertEqual(placement.frame.midY, screen.height * 0.35, accuracy: 25, "did not follow the finger up")
        snap(app, "68-signature-dragged")
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(enabled(app.buttons["undoButton"]), "the signature was not placed")
    }

    /// After Place the signature follows the finger right away, a tap picks it up, and it can be removed.
    func testPlacedSignatureMovesResizesAndGoes() {
        let app = launch(["-sampleData", "-sampleSignature"])
        open(app, "Invoice")
        app.buttons["signButton"].tap()
        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 40))
        Thread.sleep(forTimeInterval: 2)
        let spot = placement.frame
        func at(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate {
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: y))
        }
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(enabled(app.buttons["undoButton"]))
        XCTAssertTrue(placement.waitForNonExistence(timeout: 20))

        // Straight from the page, without any button.
        at(spot.midX, spot.midY).press(forDuration: 0.1, thenDragTo: at(spot.midX - 130, spot.midY - 60))
        XCTAssertTrue(toast(app, "Moved"), "the placed signature did not follow the finger")
        XCTAssertFalse(placement.exists, "it is still picked up")
        snap(app, "76-signature-moved")

        // A tap picks it up where it was left, with Delete and Done.
        at(spot.midX - 130, spot.midY - 60).tap()
        XCTAssertTrue(placement.waitForExistence(timeout: 20), "a tap did not pick it up")
        XCTAssertEqual(placement.frame.midX, spot.midX - 130, accuracy: 25)
        XCTAssertEqual(placement.frame.midY, spot.midY - 60, accuracy: 25)
        let wide = placement.frame.width
        drag(element(app, "signatureResizeHandle"), from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 2, dy: 0.5))
        XCTAssertGreaterThan(placement.frame.width, wide + 15, "it did not grow")
        snap(app, "77-signature-picked-up")
        app.buttons["doneMarkButton"].tap()
        XCTAssertTrue(placement.waitForNonExistence(timeout: 20))

        at(spot.midX - 130, spot.midY - 60).tap()
        XCTAssertTrue(app.buttons["deleteMarkButton"].waitForExistence(timeout: 20))
        app.buttons["deleteMarkButton"].tap()
        XCTAssertTrue(toast(app, "Removed"))
        at(spot.midX - 130, spot.midY - 60).tap()
        XCTAssertFalse(placement.waitForExistence(timeout: 3), "the signature is still there")

        // Edit sits right after Select, and the page is ready for it at once.
        XCTAssertLessThan(app.buttons["tool-select"].frame.midX, app.buttons["tool-editText"].frame.midX)
        XCTAssertLessThan(app.buttons["tool-editText"].frame.midX, app.buttons["tool-text"].frame.midX)
        app.buttons["tool-editText"].tap()
        XCTAssertTrue(app.buttons["tool-editText"].isSelected)
    }

    /// One photo, then everything is on the same screen: no going back, no second photo.
    func testScanGoesStraightToEditSaveAndShare() {
        let app = launch(["-sampleCamera"])
        XCTAssertTrue(app.buttons["home-scan"].waitForExistence(timeout: 60))
        app.buttons["home-scan"].tap()
        XCTAssertTrue(hittable(app.buttons["chooseCamera"]))
        app.buttons["chooseCamera"].tap()
        XCTAssertTrue(app.buttons["scanShutter"].waitForExistence(timeout: 40))
        snap(app, "78-scan-camera")
        app.buttons["scanShutter"].tap()
        for id in ["scanEdit", "scanSave", "scanShare", "scanAdd", "scanCrop", "scanRotate", "scanRetake", "scanDelete", "scanDone"] {
            XCTAssertTrue(hittable(app.buttons[id], timeout: 60), "\(id) is missing after the photo")
        }
        snap(app, "79-scan-page")

        app.buttons["scanAdd"].tap()
        app.buttons["scanShutter"].tap()
        let count = app.staticTexts["scanCount"]
        let two = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Page 2 of 2'"), object: count)
        XCTAssertEqual(XCTWaiter().wait(for: [two], timeout: 60), .completed, count.label)
        XCTAssertTrue(hittable(app.buttons["scanRotate"], timeout: 60))
        app.buttons["scanRotate"].tap()
        XCTAssertTrue(hittable(app.buttons["scanCrop"], timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        app.buttons["scanCrop"].tap()
        XCTAssertTrue(element(app, "cropCorner-0").waitForExistence(timeout: 40))
        drag(element(app, "cropCorner-0"), from: CGVector(dx: 0.5, dy: 0.5), to: CGVector(dx: 1, dy: 1))
        snap(app, "80-scan-crop")
        app.buttons["cropDone"].tap()
        XCTAssertTrue(hittable(app.buttons["scanDelete"], timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        app.buttons["scanDelete"].tap()
        let one = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label == 'Page 1 of 1'"), object: count)
        XCTAssertEqual(XCTWaiter().wait(for: [one], timeout: 60), .completed, count.label)

        app.buttons["scanShare"].tap()
        closeSystemScreen(app, back: app.buttons["scanDone"], "Share")
        app.buttons["scanSave"].tap()
        closeSystemScreen(app, back: app.buttons["scanDone"], "Save")
        app.buttons["scanEdit"].tap()
        XCTAssertTrue(app.buttons["tool-editText"].waitForExistence(timeout: 60), "the scan did not open")
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["tool-editText"])
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 40), .completed, "Edit is not on")
        snap(app, "81-scan-in-editor")
        goHome(app)
        XCTAssertTrue(card(app, "Scan").waitForExistence(timeout: 40))
        XCTAssertEqual(app.buttons.matching(identifier: "docCard").count, 1, "the scan was saved more than once")
    }

    /// PDF to Text: the words can be changed on the spot.
    func testTextResultOpensForEditing() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-pdfToText"))
        app.buttons["convert-pdfToText"].tap()
        XCTAssertTrue(app.buttons.matching(identifier: "toolDoc").firstMatch.waitForExistence(timeout: 40))
        app.buttons.matching(identifier: "toolDoc").firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["toolEditText"], timeout: 60))
        snap(app, "82-text-result")
        app.buttons["toolEditText"].tap()
        let words = app.textViews["textFileEditor"]
        XCTAssertTrue(words.waitForExistence(timeout: 40))
        words.tap()
        words.typeText("QA ")
        snap(app, "83-text-editor")
        app.buttons["textFileSave"].tap()
        XCTAssertTrue(hittable(app.buttons["toolEditText"], timeout: 40))
        app.buttons["toolEditText"].tap()
        XCTAssertTrue(words.waitForExistence(timeout: 40))
        XCTAssertTrue((words.value as? String ?? "").contains("QA "), "the change was not kept")
    }

    /// A PDF a tool made: open, save and share on one screen.
    func testPDFResultHasOpenSaveAndShare() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-merge"))
        app.buttons["convert-merge"].tap()
        let docs = app.buttons.matching(identifier: "toolDoc")
        XCTAssertTrue(docs.firstMatch.waitForExistence(timeout: 40))
        docs.element(boundBy: 0).tap()
        docs.element(boundBy: 1).tap()
        app.buttons["mergeChosen"].tap()
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 60))
        XCTAssertTrue(hittable(app.buttons["toolSave"]) && hittable(app.buttons["toolShare"]))
        snap(app, "84-pdf-result")
        app.buttons["toolShare"].tap()
        closeSystemScreen(app, back: app.buttons["toolDone"], "Share")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 60))
    }

    func testSignaturePlacementCancel() {
        let app = launch(["-sampleData", "-sampleSignature"])
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 40))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(placement.waitForNonExistence(timeout: 40), "Cancel left the signature on the page")
        XCTAssertFalse(app.buttons["undoButton"].isEnabled, "Cancel changed the page")
    }

    /// Typing straight into a field of the page, without the Fill Form screen.
    func testTypingInAFieldOnThePage() {
        let app = launch()
        open(app, "Service Agreement")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.435)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 40), "tapping a field opened no keyboard")
        // The field of the page is no text field for the test tool, so the keys themselves are pressed.
        for letter in "jordan" {
            let small = app.keys[String(letter)], big = app.keys[letter.uppercased()]
            XCTAssertTrue(small.waitForExistence(timeout: 5) || big.exists, "no key \(letter)")
            (small.exists ? small : big).tap()
        }
        snap(app, "55-field-on-page")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "docCard").firstMatch.waitForExistence(timeout: 40))
        open(app, "Service Agreement")
        moreMenu(app, "Fill Form")
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 40))
        XCTAssertEqual((name.value as? String)?.lowercased(), "jordan", "what was typed on the page is lost")
    }

    func testPrintedFormMyDetailsButton() {
        let app = launch(["-formSample"])
        open(app, "Membership Form")
        moreMenu(app, "Fill Form")
        XCTAssertTrue(app.textFields["blank-0"].waitForExistence(timeout: 60))
        app.buttons["myDetailsButton"].tap()
        let first = app.textFields["detail-firstName"]
        XCTAssertTrue(first.waitForExistence(timeout: 40))
        first.tap()
        first.typeText("Jordan")
        app.buttons["saveDetailsButton"].tap()
        let filled = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS 'Jordan'"), object: app.textFields["blank-0"])
        XCTAssertEqual(XCTWaiter().wait(for: [filled], timeout: 40), .completed, "the saved name did not reach the form")
        snap(app, "56-printed-form-details")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
    }

    // MARK: Home

    func testHomeMenuSignFillAndCancels() {
        let app = launch()
        let notes = card(app, "Meeting Notes")
        XCTAssertTrue(notes.waitForExistence(timeout: 40))
        notes.press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Sign"].firstMatch.waitForExistence(timeout: 40))
        app.buttons["Sign"].firstMatch.tap()
        XCTAssertTrue(element(app, "signatureCanvas").waitForExistence(timeout: 60), "Sign did not open the pad")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
        goHome(app)

        card(app, "Service Agreement").press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Fill Form"].firstMatch.waitForExistence(timeout: 40))
        app.buttons["Fill Form"].firstMatch.tap()
        XCTAssertTrue(app.buttons["autoFillButton"].waitForExistence(timeout: 60), "Fill Form did not open the form")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
        goHome(app)

        card(app, "Meeting Notes").press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Rename"].waitForExistence(timeout: 40))
        app.buttons["Rename"].tap()
        let field = app.alerts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 40))
        field.typeText("zzz")
        app.alerts.buttons["Cancel"].tap()
        XCTAssertTrue(hittable(app.buttons["toolsButton"]))
        XCTAssertFalse(card(app, "zzz").exists, "Cancel renamed the PDF")

        // A search without results, and back.
        XCTAssertTrue(shown(app, "searchButton"))
        app.buttons["searchButton"].tap()
        let search = app.textFields["searchField"]
        XCTAssertTrue(search.waitForExistence(timeout: 40))
        search.typeText("qqqq")
        XCTAssertTrue(app.buttons["docCard"].firstMatch.waitForNonExistence(timeout: 40))
        XCTAssertFalse(app.buttons["home-pdfToWord"].exists, "the results need the room above the keyboard")
        snap(app, "57-no-results")
        app.buttons["searchButton"].tap()
        XCTAssertTrue(card(app, "Meeting Notes").waitForExistence(timeout: 40), "closing the search did not bring the PDFs back")
    }

    // MARK: Files and photos of the iPhone

    /// A PDF saved in Files comes back with Import, into an empty library.
    func testImportAPDFFromFiles() {
        var app = launch()
        open(app, "Meeting Notes")
        app.buttons["footerExport"].tap()
        XCTAssertTrue(app.buttons["Save to Files\u{2026}"].waitForExistence(timeout: 40))
        app.buttons["Save to Files\u{2026}"].tap()
        saveInFiles(app, "import")
        app.alerts["Saved"].buttons["Done"].tap()
        XCTAssertTrue(hittable(app.buttons["importButton"], timeout: 60))
        app.terminate()

        app = launch([])
        XCTAssertTrue(app.buttons["importButton"].waitForExistence(timeout: 40))
        snap(app, "58-empty-library")
        app.buttons["importButton"].tap()
        pickFile(app, "Meeting Notes")
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 60), "the chosen PDF did not open")
        goHome(app)
        XCTAssertTrue(card(app, "Meeting Notes").waitForExistence(timeout: 60), "the chosen PDF was not imported")
    }

    func testBackupAndRestore() {
        var app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-backup"))
        app.buttons["convert-backup"].tap()
        XCTAssertTrue(app.staticTexts["toolResultTitle"].waitForExistence(timeout: 60))
        saveToolFiles(app, "backup")
        app.terminate()

        app = launch([]) // an empty library, as after deleting everything
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-restore"))
        app.buttons["convert-restore"].tap()
        pickFile(app, "Backup")
        let title = app.staticTexts["toolResultTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 60), "restoring gave no result")
        XCTAssertEqual(title.label, "Backup restored")
        snap(app, "59-restored")
        app.buttons["toolDone"].tap()
        XCTAssertTrue(hittable(app.buttons["toolsClose"]))
        app.buttons["toolsClose"].tap()
        XCTAssertTrue(card(app, "Invoice").waitForExistence(timeout: 40))
        XCTAssertEqual(app.buttons.matching(identifier: "docCard").count, 3, "not every PDF came back")
    }

    /// PDF to Word, saved in Files, and that Word file back to a PDF which opens.
    func testWordFileFromFilesToPDF() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-pdfToWord"))
        app.buttons["convert-pdfToWord"].tap()
        let doc = app.buttons.matching(identifier: "toolDoc").matching(NSPredicate(format: "label CONTAINS 'Meeting Notes'")).firstMatch
        XCTAssertTrue(doc.waitForExistence(timeout: 40))
        doc.tap()
        XCTAssertTrue(app.staticTexts["toolResultTitle"].waitForExistence(timeout: 60))
        saveToolFiles(app, "word")
        app.buttons["toolDone"].tap()
        // Choosing the PDF is still open behind the result on some versions.
        if !shown(app, "convert-wordToPDF") { app.navigationBars.buttons.firstMatch.tap() }
        XCTAssertTrue(shown(app, "convert-wordToPDF"))
        app.buttons["convert-wordToPDF"].tap()
        pickFile(app, "Meeting Notes")
        let open = app.buttons["toolOpen"]
        XCTAssertTrue(open.waitForExistence(timeout: 90), "the Word file was not turned into a PDF")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'with 2 pages'")).firstMatch.exists, "one page became two")
        snap(app, "60-word-to-pdf")
        open.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        snap(app, "61-word-pdf-open")
    }

    func testPhotoToPDF() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-picturesToPDF"))
        app.buttons["convert-picturesToPDF"].tap()
        pickPhoto(app, many: true)
        let open = app.buttons["toolOpen"]
        XCTAssertTrue(open.waitForExistence(timeout: 90), "the photo was not turned into a PDF")
        open.tap()
        XCTAssertTrue(app.buttons["tool-select"].waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        snap(app, "62-photo-pdf-open")
    }

    /// The picture of a signature from the photo library becomes the signature and is placed on a page.
    func testSignatureFromAPhoto() {
        let app = launch()
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        let save = app.buttons["saveSignatureButton"]
        XCTAssertTrue(save.waitForExistence(timeout: 40))
        XCTAssertFalse(save.isEnabled)
        app.buttons["signatureFromPhotos"].tap()
        pickPhoto(app, many: false)
        XCTAssertTrue(enabled(save), "the photo gave no signature")
        XCTAssertTrue(usable(save, timeout: 60))
        snap(app, "63-signature-from-photo")
        save.tap()
        XCTAssertTrue(element(app, "signaturePlacement").waitForExistence(timeout: 40))
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(enabled(app.buttons["undoButton"]), "the signature was not placed")
        snap(app, "64-photo-signature-placed")
    }

    /// A photo that is no signature is refused in words, and the pad still works.
    func testAPhotoWithoutASignatureIsRefused() {
        let app = launch()
        open(app, "Service Agreement")
        app.buttons["signButton"].tap()
        XCTAssertTrue(app.buttons["signatureFromPhotos"].waitForExistence(timeout: 40))
        app.buttons["signatureFromPhotos"].tap()
        pickPhoto(app, many: false, old: true)
        let problem = app.alerts["No signature found"]
        XCTAssertTrue(problem.waitForExistence(timeout: 60), "a photo of flowers was taken for a signature")
        snap(app, "65-no-signature-found")
        problem.buttons["OK"].tap()
        XCTAssertTrue(problem.waitForNonExistence(timeout: 40))
        XCTAssertFalse(app.buttons["saveSignatureButton"].isEnabled)
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
    }

    /// The signature picture as a PDF in Files: chosen there, it becomes the signature.
    func testSignatureFromAFile() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-picturesToPDF"))
        app.buttons["convert-picturesToPDF"].tap()
        pickPhoto(app, many: true)
        XCTAssertTrue(app.buttons["toolOpen"].waitForExistence(timeout: 90))
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"], timeout: 60))
        app.buttons["footerExport"].tap()
        XCTAssertTrue(app.buttons["Save to Files\u{2026}"].waitForExistence(timeout: 40))
        app.buttons["Save to Files\u{2026}"].tap()
        saveInFiles(app, "signature file")
        app.alerts["Saved"].buttons["Keep Editing"].tap()
        XCTAssertTrue(hittable(app.buttons["signButton"], timeout: 60))
        app.buttons["signButton"].tap()
        XCTAssertTrue(app.buttons["signatureFromFiles"].waitForExistence(timeout: 40))
        app.buttons["signatureFromFiles"].tap()
        pickFile(app, "Photos")
        let save = app.buttons["saveSignatureButton"]
        XCTAssertTrue(enabled(save), "the file gave no signature")
        snap(app, "66-signature-from-file")
        XCTAssertTrue(usable(save, timeout: 60))
        save.tap()
        XCTAssertTrue(element(app, "signaturePlacement").waitForExistence(timeout: 40))
    }

    /// Tapping beside the box ends typing and keeps the words.
    func testTappingBesideTheTextBoxKeepsTheWords() {
        let app = launch()
        open(app, "Invoice")
        let canvas = element(app, "drawingCanvas"), box = app.textViews["inlineTextEditor"]
        tapTool(app, "tool-editText")
        var y = 0.08
        while !box.exists && y < 0.4 {
            canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: y)).tap()
            _ = box.waitForExistence(timeout: 3)
            y += 0.04
        }
        XCTAssertTrue(box.exists, "no text could be picked")
        box.typeText(" ok")
        // An empty place of the page, well above the keyboard.
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.45)).tap()
        XCTAssertTrue(box.waitForNonExistence(timeout: 40), "the box stayed open")
        XCTAssertTrue(enabled(app.buttons["undoButton"]), "the typed words are lost")
    }

    func testMergeUnchooseAndDeleteCancel() {
        let app = launch()
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 40))
        app.buttons["toolsButton"].tap()
        let merge = app.buttons["convert-merge"]
        XCTAssertTrue(shown(app, "convert-merge"))
        merge.tap()
        let docs = app.buttons.matching(identifier: "toolDoc"), join = app.buttons["mergeChosen"]
        XCTAssertTrue(docs.element(boundBy: 1).waitForExistence(timeout: 40))
        docs.element(boundBy: 0).tap()
        XCTAssertFalse(join.isEnabled, "one PDF cannot be joined")
        docs.element(boundBy: 1).tap()
        XCTAssertTrue(enabled(join))
        docs.element(boundBy: 0).tap()
        XCTAssertTrue(enabled(join, false), "tapping again did not let the PDF go")
        XCTAssertFalse(docs.element(boundBy: 0).isSelected)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["toolsClose"]))
        app.buttons["toolsClose"].tap()
        XCTAssertTrue(hittable(app.buttons["toolsButton"]))

        // Delete asks first; tapping beside the question keeps the PDF.
        card(app, "Meeting Notes").press(forDuration: 1.3)
        XCTAssertTrue(app.buttons["Delete"].waitForExistence(timeout: 40))
        app.buttons["Delete"].tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete \u{201C}'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 40))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 40), "the question stayed")
        XCTAssertTrue(card(app, "Meeting Notes").exists, "the PDF was deleted without a yes")
    }

    /// A PDF handed over by another app opens in the editor and stays in the library.
    func testOpenedFromAnotherApp() throws {
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { ctx in
            ctx.beginPage()
            ("Sent by another app" as NSString).draw(at: CGPoint(x: 72, y: 72), withAttributes: [.font: UIFont.systemFont(ofSize: 20)])
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Handed over.pdf")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let app = launch()
        XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60))
        app.open(file)
        if !app.buttons["tool-select"].waitForExistence(timeout: 60) { explain(app, "handed-over"); XCTFail("the PDF did not open") }
        snap(app, "67-from-another-app")
        goHome(app)
        XCTAssertTrue(card(app, "Handed over").waitForExistence(timeout: 40), "the PDF is not in the library")
    }

    // MARK: Converters on Home

    /// Every converter of the home screen opens its own screen with its own name and a way to choose a file.
    func testHomeEveryConverter() {
        let app = launch()
        XCTAssertTrue(app.buttons["home-pdfToWord"].waitForExistence(timeout: 60))
        snap(app, "70-home-full-names")
        for (id, title, button) in [("pdfToWord", "PDF to Word", "chooseFile"), ("wordToPDF", "Word to PDF", "chooseFile"),
                                    ("pdfToJPG", "PDF to JPG", "chooseFile"), ("picturesToPDF", "JPG to PDF", "choosePhotos"),
                                    ("excelToPDF", "Excel to PDF", "chooseFile"), ("powerPointToPDF", "PPT to PDF", "chooseFile"),
                                    ("pdfToText", "PDF to Text", "chooseFile"), ("scan", "Scan to PDF", "chooseCamera")] {
            XCTAssertTrue(shown(app, "home-" + id), "no \(title)")
            XCTAssertEqual(app.buttons["home-" + id].label, title)
            app.buttons["home-" + id].tap()
            let bar = app.navigationBars[title]
            XCTAssertTrue(bar.waitForExistence(timeout: 40), "\(title) did not open")
            XCTAssertTrue(hittable(app.buttons[button]), "\(title) has no way to choose a file")
            XCTAssertEqual(app.buttons["toolDoc"].firstMatch.exists, title.hasPrefix("PDF"), "\(title): wrong list of PDFs")
            snap(app, "71-" + id)
            if id == "scan" {
                app.buttons[button].tap()
                let cannot = app.alerts["That didn't work"]
                if cannot.waitForExistence(timeout: 5) { cannot.buttons["OK"].tap() } else { closeSystemScreen(app, back: app.buttons["toolsClose"], title) }
            } else {
                app.buttons[button].tap()
                closeSystemScreen(app, back: app.buttons["toolsClose"], title)
            }
            app.buttons["toolsClose"].tap()
            XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60))
        }
    }

    func testHomePDFToWordAndEdit() {
        let app = launch()
        XCTAssertTrue(app.buttons["home-pdfToWord"].waitForExistence(timeout: 60))
        app.buttons["home-pdfToWord"].tap()
        let doc = app.buttons.matching(identifier: "toolDoc").firstMatch, title = app.staticTexts["toolResultTitle"]
        for again in [true, false] {
            XCTAssertTrue(hittable(doc))
            doc.tap()
            XCTAssertTrue(title.waitForExistence(timeout: 60))
            XCTAssertEqual(title.label, "Word file ready")
            XCTAssertTrue(hittable(app.buttons["toolSave"]))
            XCTAssertTrue(hittable(app.buttons["toolShare"]))
            XCTAssertTrue(hittable(app.buttons["toolDone"]))
            snap(app, "72-home-word-ready")
            app.buttons[again ? "toolAnother" : "toolDone"].tap()
        }
        XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60), "Done did not go back to Home")

        // Edit PDF opens the chosen PDF with Edit Text already on.
        XCTAssertTrue(shown(app, "quick-edit"))
        app.buttons["quick-edit"].tap()
        XCTAssertTrue(app.buttons["pickCard"].firstMatch.waitForExistence(timeout: 40))
        app.buttons["pickCard"].firstMatch.tap()
        XCTAssertTrue(app.buttons["tool-editText"].waitForExistence(timeout: 60))
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["tool-editText"])
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 40), .completed, "Edit Text is not on")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertTrue(hittable(app.buttons["tool-editText"]), "the chosen tool is outside the bar")
        snap(app, "73-edit-from-home")
    }

    /// A new user without any PDF: a PDF from Files is converted right away, and Edit PDF asks for a file and goes on.
    func testFirstTimeWithoutAnyPDF() {
        var app = launch()
        XCTAssertTrue(app.buttons["home-pdfToWord"].waitForExistence(timeout: 60))
        open(app, "Meeting Notes")
        moreMenu(app, "Save to\u{2026}")
        saveInFiles(app, "first time")
        app.alerts["Saved"].buttons["Done"].tap()
        XCTAssertTrue(hittable(app.buttons["importButton"], timeout: 60))
        app.terminate()

        app = launch([])
        XCTAssertTrue(app.buttons["home-pdfToJPG"].waitForExistence(timeout: 60))
        snap(app, "74-home-first-time")
        app.buttons["home-pdfToJPG"].tap()
        XCTAssertTrue(hittable(app.buttons["chooseFile"]))
        app.buttons["chooseFile"].tap()
        pickFile(app, "Meeting Notes")
        let title = app.staticTexts["toolResultTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 90), "the PDF from Files was not converted")
        XCTAssertEqual(title.label, "1 picture ready")
        app.buttons["toolDone"].tap()
        XCTAssertTrue(hittable(app.buttons["toolsButton"], timeout: 60))
        XCTAssertTrue(app.staticTexts["No PDFs yet"].exists, "converting must not fill the library")

        XCTAssertTrue(shown(app, "quick-edit"))
        app.buttons["quick-edit"].tap()
        pickFile(app, "Meeting Notes")
        XCTAssertTrue(app.buttons["tool-editText"].waitForExistence(timeout: 90), "Edit PDF did not go on with the chosen file")
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["tool-editText"])
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 40), .completed, "Edit Text is not on")
    }
}

/// Every tool the way a user goes: from the home screen to the finished file, with a picture of each step.
extension ShippingUITests {
    private func step(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1.5)
        snap(app, "T " + name)
    }

    private func begin(_ app: XCUIApplication, _ id: String) {
        XCTAssertTrue(app.buttons["toolsButton"].waitForExistence(timeout: 60))
        XCTAssertTrue(shown(app, id), "\(id) is not on the home screen")
        app.buttons[id].firstMatch.tap()
    }

    /// From a PDF in the app to other files.
    private func tourFromPDF(_ id: String, _ name: String, open: String, after: (XCUIApplication) -> Void) {
        let app = launch()
        begin(app, "home-" + id)
        XCTAssertTrue(hittable(app.buttons["toolDoc"].firstMatch))
        step(app, name + " 1 choose")
        app.buttons["toolDoc"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons[open], timeout: 90))
        step(app, name + " 2 ready")
        app.buttons[open].tap()
        after(app)
    }

    func testTourPDFToWord() {
        tourFromPDF("pdfToWord", "01 PDF to Word", open: "toolLook") { app in
            Thread.sleep(forTimeInterval: 5)
            step(app, "01 PDF to Word 3 open")
        }
    }

    func testTourPDFToJPG() {
        tourFromPDF("pdfToJPG", "03 PDF to JPG", open: "toolLook") { app in
            Thread.sleep(forTimeInterval: 4)
            step(app, "03 PDF to JPG 3 open")
        }
    }

    func testTourPDFToText() {
        tourFromPDF("pdfToText", "07 PDF to Text", open: "toolEditText") { app in
            let words = app.textViews["textFileEditor"]
            XCTAssertTrue(words.waitForExistence(timeout: 40))
            words.tap()
            step(app, "07 PDF to Text 3 edit")
        }
    }

    private func tourToPDF(_ id: String, _ name: String, file: String) throws {
        let parts = file as NSString
        guard let path = Bundle(for: Self.self).path(forResource: parts.deletingPathExtension, ofType: parts.pathExtension) else { throw XCTSkip("\(file) is only there on CI") }
        let app = XCUIApplication()
        app.launchEnvironment["QA_PICK"] = path
        app.launchArguments += ["-resetData", "-forcePro", "-longToasts", "-hangLog", "-sampleData"]
        app.launch()
        begin(app, "home-" + id)
        XCTAssertTrue(hittable(app.buttons["chooseFile"]))
        step(app, name + " 1 choose")
        app.buttons["chooseFile"].tap()
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 120))
        step(app, name + " 2 ready")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(hittable(app.buttons["tool-select"], timeout: 60))
        step(app, name + " 3 open")
    }

    func testTourWordToPDF() throws { try tourToPDF("wordToPDF", "02 Word to PDF", file: "Old letter.doc") }
    func testTourExcelToPDF() throws { try tourToPDF("excelToPDF", "05 Excel to PDF", file: "Workshop budget.xlsx") }
    func testTourPowerPointToPDF() throws { try tourToPDF("powerPointToPDF", "06 PPT to PDF", file: "Workshop plan.pptx") }

    func testTourPhotosToPDF() {
        let app = launch()
        begin(app, "home-picturesToPDF")
        XCTAssertTrue(hittable(app.buttons["choosePhotos"]))
        step(app, "04 JPG to PDF 1 choose")
        app.buttons["choosePhotos"].tap()
        pickPhoto(app, many: true, old: true)
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 120))
        step(app, "04 JPG to PDF 2 ready")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(hittable(app.buttons["tool-select"], timeout: 60))
        step(app, "04 JPG to PDF 3 open")
    }

    func testTourScan() {
        let app = launch(["-sampleData", "-sampleCamera"])
        begin(app, "home-scan")
        XCTAssertTrue(hittable(app.buttons["chooseCamera"]))
        step(app, "08 Scan to PDF 1 start")
        app.buttons["chooseCamera"].tap()
        XCTAssertTrue(hittable(app.buttons["scanShutter"], timeout: 60))
        app.buttons["scanShutter"].tap()
        XCTAssertTrue(app.buttons["scanEdit"].waitForExistence(timeout: 60))
        XCTAssertTrue(enabled(app.buttons["scanEdit"]))
        step(app, "08 Scan to PDF 2 after the photo")
        app.buttons["scanCrop"].tap()
        XCTAssertTrue(hittable(app.buttons["cropDone"]))
        step(app, "08 Scan to PDF 3 crop")
        app.buttons["cropDone"].tap()
        XCTAssertTrue(hittable(app.buttons["scanEdit"], timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        app.buttons["scanEdit"].tap()
        XCTAssertTrue(hittable(app.buttons["tool-editText"], timeout: 60))
        step(app, "08 Scan to PDF 4 edit")
        // A word on the photo: the app reads it and it can be changed.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.24, dy: 0.33)).tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 60), "the words of the scan cannot be changed")
        step(app, "08 Scan to PDF 5 change words")
    }

    /// Starts a job of the Edit part and chooses a PDF.
    private func tourPick(_ id: String, _ name: String, doc: String) -> XCUIApplication {
        let app = launch(["-sampleData", "-sampleSignature"])
        begin(app, "quick-" + id)
        let card = app.buttons.matching(identifier: "pickCard").matching(NSPredicate(format: "label CONTAINS %@", doc)).firstMatch
        XCTAssertTrue(hittable(card))
        step(app, name + " 1 choose")
        card.tap()
        return app
    }

    func testTourEdit() {
        let app = tourPick("edit", "11 Edit PDF", doc: "Invoice")
        XCTAssertTrue(hittable(app.buttons["tool-editText"], timeout: 60))
        step(app, "11 Edit PDF 2 ready")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.28)).tap()
        step(app, "11 Edit PDF 3 typing")
    }

    func testTourSign() {
        let app = tourPick("sign", "12 Sign PDF", doc: "Invoice")
        let placement = element(app, "signaturePlacement")
        XCTAssertTrue(placement.waitForExistence(timeout: 60))
        step(app, "12 Sign PDF 2 drag")
        let spot = placement.frame
        app.buttons["placeSignatureButton"].tap()
        XCTAssertTrue(placement.waitForNonExistence(timeout: 20))
        step(app, "12 Sign PDF 3 placed")
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: spot.midX, dy: spot.midY)).tap()
        XCTAssertTrue(placement.waitForExistence(timeout: 20), "a tap did not pick it up")
        step(app, "12 Sign PDF 4 tap to change")
        app.buttons["doneMarkButton"].tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
        app.buttons["footerExport"].tap()
        step(app, "12 Sign PDF 5 export")
    }

    func testTourFill() {
        let app = tourPick("fill", "13 Fill PDF Form", doc: "Service Agreement")
        let name = app.textFields["field-client_name"]
        XCTAssertTrue(name.waitForExistence(timeout: 60))
        name.tap()
        name.typeText("Jordan Lee")
        step(app, "13 Fill PDF Form 2 fill")
        app.buttons["saveFormButton"].tap()
        XCTAssertTrue(toast(app, "Form saved"))
        step(app, "13 Fill PDF Form 3 saved")
    }

    func testTourMerge() {
        let app = launch()
        begin(app, "quick-merge")
        let docs = app.buttons.matching(identifier: "toolDoc")
        XCTAssertTrue(hittable(docs.firstMatch))
        // In the order of the taps: the last of the list first.
        docs.element(boundBy: 2).tap()
        docs.element(boundBy: 0).tap()
        step(app, "14 Merge PDF 1 choose in order")
        app.buttons["mergeChosen"].tap()
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 60))
        step(app, "14 Merge PDF 2 ready")
        app.buttons["toolOpen"].tap()
        XCTAssertTrue(hittable(app.buttons["tool-editText"], timeout: 60))
        let on = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == true"), object: app.buttons["tool-editText"])
        XCTAssertEqual(XCTWaiter().wait(for: [on], timeout: 40), .completed, "Edit is not on")
        step(app, "14 Merge PDF 3 open")
    }

    func testTourCompress() {
        let app = tourPick("compress", "15 Compress PDF", doc: "Service Agreement")
        let action = app.buttons["compressAction"]
        XCTAssertTrue(hittable(action, timeout: 60))
        step(app, "15 Compress PDF 2 quality")
        action.tap()
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH 'Save' OR label BEGINSWITH 'Keep'"), object: action)
        XCTAssertEqual(XCTWaiter().wait(for: [ready], timeout: 60), .completed)
        step(app, "15 Compress PDF 3 size")
        let anyway = app.buttons["compressAnyway"]
        (anyway.exists ? anyway : action).tap()
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 60))
        step(app, "15 Compress PDF 4 ready")
    }

    func testTourSplit() {
        let app = tourPick("split", "16 Split PDF", doc: "Service Agreement")
        XCTAssertTrue(hittable(app.buttons["stripPage-1"], timeout: 60))
        app.buttons["stripPage-1"].tap()
        step(app, "16 Split PDF 2 choose pages")
        app.buttons["extractButton"].tap()
        XCTAssertTrue(hittable(app.buttons["toolOpen"], timeout: 60))
        step(app, "16 Split PDF 3 ready")
    }

    func testTourDraw() {
        let app = tourPick("draw", "17 Draw on PDF", doc: "Meeting Notes")
        let canvas = element(app, "drawingCanvas")
        XCTAssertTrue(canvas.waitForExistence(timeout: 60))
        Thread.sleep(forTimeInterval: 2)
        drag(canvas, from: CGVector(dx: 0.2, dy: 0.5), to: CGVector(dx: 0.7, dy: 0.6))
        step(app, "17 Draw on PDF 2 draw")
    }

    func testTourPages() {
        let app = tourPick("pages", "18 Organize PDF", doc: "Service Agreement")
        XCTAssertTrue(hittable(app.buttons["pageMenu-0"], timeout: 60))
        step(app, "18 Organize PDF 2 pages")
        app.buttons["pageMenu-0"].tap()
        step(app, "18 Organize PDF 3 page menu")
    }

    /// Password and watermark start inside the PDF; backup on the Tools screen.
    func testTourMenuTools() {
        let app = launch()
        open(app, "Service Agreement")
        app.buttons["moreMenu"].tap()
        step(app, "20 Editor menu")
        app.buttons["Add Password"].tap()
        XCTAssertTrue(app.buttons["protectButton"].waitForExistence(timeout: 40))
        step(app, "21 Protect PDF")
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(hittable(app.buttons["footerExport"]))
        moreMenu(app, "Watermark")
        XCTAssertTrue(app.buttons["applyWatermarkButton"].waitForExistence(timeout: 40))
        step(app, "22 Watermark 1 text")
        app.buttons["applyWatermarkButton"].tap()
        XCTAssertTrue(toast(app, "Watermark added"))
        step(app, "22 Watermark 2 done")
        goHome(app)
        step(app, "00 Home")
        app.buttons["toolsButton"].tap()
        XCTAssertTrue(shown(app, "convert-backup"))
        app.buttons["convert-backup"].tap()
        XCTAssertTrue(app.buttons["toolSave"].waitForExistence(timeout: 60))
        step(app, "23 Backup ready")
    }
}
