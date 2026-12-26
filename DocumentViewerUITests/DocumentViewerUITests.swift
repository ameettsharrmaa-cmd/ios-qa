import XCTest

/// End-to-end QA on the simulator, with a screenshot of every screen, sheet and dialog.
/// `-mockServer` answers the backend calls inside the app (the real server was never used by these tests),
/// `-sampleScan` feeds a drawn page instead of the camera, `-sampleData` loads eight invented documents.
/// The Files picker and the photo picker are system screens and are not opened here.
final class DocumentViewerUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    // MARK: Helpers

    /// `reset: false` is a second start of the app: nothing is wiped and nothing is loaded.
    private func launch(reset: Bool = true, sample: Bool = false, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments: [String] = []
        if reset { arguments.append("-resetData") }
        arguments.append(contentsOf: ["-mockServer", "-sampleScan"])
        if sample { arguments.append("-sampleData") }
        arguments.append(contentsOf: extra)
        app.launchArguments += arguments
        app.launch()
        return app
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
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected \"\(text)\" in \"\(element.exists ? element.label : "(missing)")\"", file: file, line: line)
    }

    private func waitValue(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected \"\(text)\" in the value \"\(element.exists ? String(describing: element.value) : "(missing)")\"",
                       file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, "still on screen", file: file, line: line)
    }

    /// Types into a field. A line break at the end closes the keyboard of a one-line field.
    private func typeInto(_ app: XCUIApplication, _ id: String, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let field = need(app, id, file: file, line: line)
        field.tap()
        field.typeText(text)
    }

    /// The title in the top bar of the screen in front.
    private func waitTitle(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label == %@", "screenTitle", title)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 30), "the screen \"\(title)\" did not open", file: file, line: line)
    }

    /// From the login screen into the list, as a guest.
    private func enterAsGuest(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "loginSkip").waitForExistence(timeout: 60), "the login screen did not open", file: file, line: line)
        el(app, "loginSkip").tap()
        waitTitle(app, "Documents", file: file, line: line)
    }

    /// The row of a file in the list; scrolls down, then back up, when it is not on screen.
    private func row(_ app: XCUIApplication, _ fileName: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, "fileRow-" + fileName)
        if !element.waitForExistence(timeout: 15) {
            app.swipeUp()
            if !element.waitForExistence(timeout: 5) {
                app.swipeDown()
                app.swipeDown()
            }
        }
        XCTAssertTrue(element.waitForExistence(timeout: 15), "no row for \(fileName)", file: file, line: line)
        return element
    }

    private func openFileMenu(_ app: XCUIApplication, _ fileName: String, file: StaticString = #filePath, line: UInt = #line) {
        row(app, fileName, file: file, line: line).press(forDuration: 1.3)
        XCTAssertTrue(el(app, "fileMenuTitle").waitForExistence(timeout: 20), "the file menu did not open", file: file, line: line)
    }

    /// Types a file name (or a part) into the search field of the list.
    private func search(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        clearSearch(app)
        typeInto(app, "searchField", text + "\n", file: file, line: line)
    }

    private func clearSearch(_ app: XCUIApplication) {
        let clear = el(app, "clearSearch")
        if clear.waitForExistence(timeout: 2) { clear.tap() }
    }

    /// Finds a file through the search field and opens it.
    private func openBySearch(_ app: XCUIApplication, _ fileName: String, file: StaticString = #filePath, line: UInt = #line) {
        search(app, fileName, file: file, line: line)
        row(app, fileName, file: file, line: line).tap()
        waitTitle(app, fileName, file: file, line: line)
    }

    /// Pulls a sheet down by its title until it closes.
    private func dismissSheet(_ app: XCUIApplication, titleId: String, file: StaticString = #filePath, line: UInt = #line) {
        let title = need(app, titleId, file: file, line: line)
        let start = title.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98))
        start.press(forDuration: 0.1, thenDragTo: end)
        waitGone(el(app, titleId), file: file, line: line)
    }

    /// The real test documents are only in the app on CI.
    private func launchWithRealDocuments() throws -> XCUIApplication {
        let app = launch(extra: ["-realDocs"])
        enterAsGuest(app)
        if need(app, "fileCount").label == "0 files" {
            throw XCTSkip("Real documents are only added on CI")
        }
        return app
    }

    /// Opens the Convert screen of a file from its menu and converts it to each format in turn.
    private func convert(_ app: XCUIApplication, _ fileName: String, to formats: [(format: String, result: String)],
                         file: StaticString = #filePath, line: UInt = #line) {
        search(app, (fileName as NSString).deletingPathExtension, file: file, line: line)
        openFileMenu(app, fileName, file: file, line: line)
        tap(app, "fileMenu-Convert", file: file, line: line)
        waitTitle(app, "Convert document", file: file, line: line)
        XCTAssertEqual(need(app, "conversionSource").label, fileName, file: file, line: line)
        for (index, step) in formats.enumerated() {
            if index > 0 { tap(app, "convertAnother", file: file, line: line) }
            chooseMenuItem(app, menu: "formatMenu", item: step.format, file: file, line: line)
            waitLabel(need(app, "convertButton"), contains: "Convert to " + step.format, file: file, line: line)
            tap(app, "convertButton", file: file, line: line)
            XCTAssertEqual(need(app, "conversionResult", timeout: 180, file: file, line: line).label, "Result: " + step.result, file: file, line: line)
            XCTAssertEqual(el(app, "conversionDone").label, "Conversion complete", file: file, line: line)
        }
        back(app, file: file, line: line)
        waitTitle(app, "Documents", file: file, line: line)
    }

    /// The same, for a file the app cannot convert: its error text is shown.
    private func convertFails(_ app: XCUIApplication, _ fileName: String, format: String, message: String,
                              file: StaticString = #filePath, line: UInt = #line) {
        search(app, fileName, file: file, line: line)
        openFileMenu(app, fileName, file: file, line: line)
        tap(app, "fileMenu-Convert", file: file, line: line)
        waitTitle(app, "Convert document", file: file, line: line)
        chooseMenuItem(app, menu: "formatMenu", item: format, file: file, line: line)
        tap(app, "convertButton", file: file, line: line)
        XCTAssertEqual(need(app, "conversionError", timeout: 120, file: file, line: line).label, message, file: file, line: line)
        XCTAssertTrue(el(app, "conversionRetry").exists, file: file, line: line)
        back(app, file: file, line: line)
        waitTitle(app, "Documents", file: file, line: line)
    }

    private func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "backButton", file: file, line: line)
    }

    private func chooseMenuItem(_ app: XCUIApplication, menu: String, item: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, menu, file: file, line: line)
        let button = app.buttons[item].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "menu item \(item) missing", file: file, line: line)
        button.tap()
    }

    // MARK: Login

    func testLoginScreenAndItsChecks() {
        let app = launch()
        XCTAssertEqual(need(app, "loginTitle", timeout: 60).label, "DocumentViewer")
        XCTAssertEqual(need(app, "backendLabel").label, "Backend: http://192.0.2.10/api/")
        XCTAssertEqual(need(app, "loginSubmit").label, "Login")
        XCTAssertEqual(need(app, "loginToggleMode").label, "Don't have an account? Register")
        XCTAssertTrue(app.staticTexts["View, Edit & Convert Documents"].exists)
        XCTAssertTrue(app.staticTexts["Use app offline without cloud features"].exists)
        XCTAssertFalse(el(app, "loginUsername").exists)
        snap(app, "01-login")

        tap(app, "loginSubmit")
        XCTAssertEqual(need(app, "loginError").label, "Email and password are required")
        snap(app, "02-login-error")

        // A login the (mock) server refuses.
        typeInto(app, "loginEmail", "wrong@example.com\n")
        XCTAssertEqual(need(app, "passwordVisibility").label, "Show password")
        tap(app, "passwordVisibility")
        XCTAssertEqual(el(app, "passwordVisibility").label, "Hide password")
        typeInto(app, "loginPassword", "12345\n")
        tap(app, "passwordVisibility")
        XCTAssertEqual(el(app, "passwordVisibility").label, "Show password")
        tap(app, "loginSubmit")
        waitLabel(need(app, "loginError"), contains: "Invalid email or password")
        XCTAssertFalse(el(app, "fileCount").exists)
        snap(app, "02b-login-wrong-password")

        tap(app, "loginToggleMode")
        XCTAssertEqual(need(app, "loginSubmit").label, "Register")
        XCTAssertEqual(el(app, "loginToggleMode").label, "Already have an account? Login")
        XCTAssertFalse(el(app, "loginError").exists, "changing the mode clears the error")
        tap(app, "loginSubmit")
        waitLabel(need(app, "loginError"), contains: "All fields are required")
        typeInto(app, "loginUsername", "sam\n")
        tap(app, "loginSubmit")
        waitLabel(need(app, "loginError"), contains: "Password must be at least 6 characters")
        snap(app, "03-register-error")
    }

    func testRegisterLoginSyncAndLogoutWithTheMockServer() {
        let app = launch(sample: true)
        need(app, "loginToggleMode", timeout: 60).tap()
        typeInto(app, "loginUsername", "sam\n")
        typeInto(app, "loginEmail", "taken@example.com\n")
        typeInto(app, "loginPassword", "secret1\n")
        tap(app, "loginSubmit")
        waitLabel(need(app, "loginError"), contains: "Email already registered or invalid input")

        // The same fields, now as a login: the mock server accepts it.
        tap(app, "loginToggleMode")
        XCTAssertEqual(need(app, "loginSubmit").label, "Login")
        tap(app, "loginSubmit")
        waitTitle(app, "Documents")
        XCTAssertEqual(need(app, "modeBadge").label, "Synced")
        XCTAssertEqual(need(app, "fileCount").label, "8 files")
        snap(app, "04-documents-logged-in")

        tap(app, "moreMenu")
        XCTAssertTrue(app.buttons["Sync with server"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Logout"].exists)
        XCTAssertFalse(app.buttons["Login"].exists, "a logged-in user has no Login entry")
        snap(app, "05-more-menu-logged-in")
        app.buttons["Sync with server"].tap()
        waitLabel(need(app, "snackbar"), contains: "Server reports 3 documents")
        snap(app, "06-sync-message")

        // Close the app and start it again: still logged in, the documents are still there.
        app.terminate()
        let second = launch(reset: false)
        waitTitle(second, "Documents")
        XCTAssertEqual(need(second, "modeBadge").label, "Synced")
        XCTAssertEqual(need(second, "fileCount").label, "8 files")
        XCTAssertFalse(el(second, "loginSkip").exists)
        snap(second, "06b-still-logged-in-after-restart")

        chooseMenuItem(second, menu: "moreMenu", item: "Logout")
        XCTAssertEqual(need(second, "loginTitle").label, "DocumentViewer")
        XCTAssertFalse(el(second, "fileCount").exists)
        snap(second, "07-after-logout")

        // The logout is saved too.
        second.terminate()
        let third = launch(reset: false)
        XCTAssertEqual(need(third, "loginTitle", timeout: 60).label, "DocumentViewer")
        XCTAssertFalse(el(third, "fileCount").exists)
    }

    // MARK: Guest, empty list, create, editor

    func testGuestEmptyListImportSheetCreateAndEdit() {
        let app = launch()
        enterAsGuest(app)
        XCTAssertEqual(need(app, "emptyTitle").label, "No files yet")
        XCTAssertTrue(app.staticTexts["Tap + to import a document"].exists)
        XCTAssertEqual(need(app, "fileCount").label, "0 files")
        XCTAssertEqual(need(app, "modeBadge").label, "Offline")
        XCTAssertEqual(need(app, "sortMenu").label, "Sort: RECENT")
        snap(app, "08-documents-empty-guest")

        // A guest can go to the login screen and come back with "Skip".
        tap(app, "moreMenu")
        XCTAssertTrue(app.buttons["Login"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Logout"].exists)
        snap(app, "09-more-menu-guest")
        app.buttons["Login"].tap()
        enterAsGuest(app)

        tap(app, "emptyAddButton")
        XCTAssertEqual(need(app, "importSheetTitle").label, "Import Document")
        for choice in ["browseFiles", "selectMultiple", "cloudStorage", "fromGallery", "scanDocument", "createNew"] {
            XCTAssertTrue(el(app, "import-" + choice).exists, choice)
        }
        XCTAssertTrue(el(app, "import-cloudStorage").label.contains("Google Drive, OneDrive, Dropbox (via system picker)"))
        snap(app, "10-import-sheet")
        // Pulling the sheet down closes it without doing anything.
        dismissSheet(app, titleId: "importSheetTitle")
        XCTAssertEqual(need(app, "fileCount").label, "0 files")
        tap(app, "addButton")

        tap(app, "import-createNew")
        waitTitle(app, "New document")
        XCTAssertTrue(app.staticTexts["Create a blank document"].exists)
        tap(app, "createButton")
        XCTAssertEqual(need(app, "createError").label, "Please enter a document name")
        snap(app, "11-new-document-error")
        typeInto(app, "createName", "Trip plan\n")
        chooseMenuItem(app, menu: "createTypeMenu", item: "TXT")
        snap(app, "12-new-document")
        tap(app, "createButton")

        // The editor opens on the new, empty file.
        waitTitle(app, "Trip plan.txt")
        XCTAssertEqual(need(app, "editorCounts").label, "Words: 0  ·  Chars: 0")
        XCTAssertTrue(need(app, "editorPlaceholder").exists)
        XCTAssertFalse(need(app, "editorUndo").isEnabled)
        XCTAssertFalse(need(app, "editorRedo").isEnabled)
        snap(app, "13-editor-empty")

        // An empty document cannot be converted: the error and Retry are shown.
        tap(app, "editorConvert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionSource").label, "Trip plan.txt")
        XCTAssertEqual(need(app, "conversionType").label, "Type: TXT")
        XCTAssertEqual(need(app, "convertButton").label, "Convert to PDF")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionError").label, "Conversion failed: the document has no text")
        XCTAssertTrue(need(app, "conversionRetry").exists)
        snap(app, "14-conversion-error")
        tap(app, "conversionRetry")
        XCTAssertEqual(need(app, "conversionError").label, "Conversion failed: the document has no text")
        back(app)
        waitTitle(app, "Trip plan.txt")

        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        text.tap()
        text.typeText("Hello world from the editor")
        waitLabel(el(app, "editorCounts"), contains: "Words: 5  ·  Chars: 27")
        XCTAssertFalse(el(app, "editorPlaceholder").exists)
        XCTAssertTrue(el(app, "editorUndo").isEnabled)

        // The app goes to the background and comes back: the text that was not saved is still there.
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        waitValue(text, contains: "Hello world from the editor")
        waitLabel(need(app, "editorCounts"), contains: "Words: 5  ·  Chars: 27")
        waitTitle(app, "Trip plan.txt")
        XCTAssertTrue(el(app, "editorUndo").isEnabled)

        tap(app, "editorUndo")
        waitLabel(el(app, "editorCounts"), contains: "Chars: 26")
        XCTAssertTrue(el(app, "editorRedo").isEnabled)
        tap(app, "editorRedo")
        waitLabel(el(app, "editorCounts"), contains: "Chars: 27")

        tap(app, "formatBold")
        waitValue(el(app, "formatBold"), contains: "on")
        tap(app, "formatBold")
        waitValue(el(app, "formatBold"), contains: "off")
        tap(app, "formatBold")
        tap(app, "formatItalic")
        waitValue(el(app, "formatItalic"), contains: "on")
        tap(app, "formatUnderline")
        waitValue(el(app, "formatUnderline"), contains: "on")
        tap(app, "alignRight")
        waitValue(el(app, "alignRight"), contains: "on")
        tap(app, "alignLeft")
        waitValue(el(app, "alignLeft"), contains: "on")
        XCTAssertEqual(el(app, "alignRight").value as? String, "off")
        chooseMenuItem(app, menu: "fontSizeMenu", item: "20 pt")
        waitLabel(el(app, "fontSizeMenu"), contains: "20 pt")
        tap(app, "alignCenter")
        waitValue(el(app, "alignCenter"), contains: "on")
        XCTAssertEqual(el(app, "alignLeft").value as? String, "off")
        snap(app, "15-editor-formatted")

        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "1 files")
        row(app, "Trip plan.txt").tap()
        waitTitle(app, "Trip plan.txt")
        XCTAssertEqual(need(app, "viewerText").label, "Hello world from the editor")
        snap(app, "16-viewer-saved-text")
    }

    // MARK: List

    func testSampleListSearchSortRenameAndDelete() {
        let app = launch(sample: true)
        enterAsGuest(app)
        XCTAssertEqual(need(app, "fileCount").label, "8 files")
        let first = row(app, "Team notes.docx")
        XCTAssertTrue(first.label.contains("DOC"), first.label)
        XCTAssertTrue(first.label.contains("KB • "), first.label)
        XCTAssertTrue(row(app, "sample_data.csv").label.contains("UNK"))
        XCTAssertTrue(row(app, "User guide.pdf").label.contains("PDF"))
        snap(app, "17-documents-sample")

        tap(app, "sortMenu")
        XCTAssertTrue(app.buttons["NAME"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["SIZE"].exists)
        XCTAssertTrue(app.buttons["RECENT"].exists)
        snap(app, "18-sort-menu")
        app.buttons["NAME"].tap()
        waitLabel(need(app, "sortMenu"), contains: "Sort: NAME")
        // Capital letters first: "Project plan.pptx" is above "sample_text.txt".
        XCTAssertLessThan(row(app, "Project plan.pptx").frame.minY, row(app, "sample_text.txt").frame.minY)
        snap(app, "19-sorted-by-name")

        chooseMenuItem(app, menu: "sortMenu", item: "SIZE")
        waitLabel(need(app, "sortMenu"), contains: "Sort: SIZE")
        chooseMenuItem(app, menu: "sortMenu", item: "RECENT")
        waitLabel(need(app, "sortMenu"), contains: "Sort: RECENT")
        XCTAssertLessThan(row(app, "Team notes.docx").frame.minY, row(app, "Workshop budget.xlsx").frame.minY)
        chooseMenuItem(app, menu: "sortMenu", item: "NAME")

        typeInto(app, "searchField", "nothing like this\n")
        waitLabel(need(app, "fileCount"), contains: "0 files")
        XCTAssertEqual(need(app, "emptyTitle").label, "No files yet")
        snap(app, "19b-search-without-result")
        tap(app, "clearSearch")
        waitLabel(need(app, "fileCount"), contains: "8 files")

        typeInto(app, "searchField", "budget\n")
        waitLabel(need(app, "fileCount"), contains: "1 files")
        XCTAssertTrue(row(app, "Workshop budget.xlsx").exists)
        XCTAssertFalse(el(app, "fileRow-Team notes.docx").exists)
        snap(app, "20-search")
        tap(app, "clearSearch")
        waitLabel(need(app, "fileCount"), contains: "8 files")

        openFileMenu(app, "README.md")
        XCTAssertEqual(el(app, "fileMenuTitle").label, "README.md")
        for option in ["Open", "Edit", "Rename", "Share", "Convert", "Details", "Delete"] {
            XCTAssertTrue(el(app, "fileMenu-" + option).exists, option)
        }
        snap(app, "21-file-menu")
        // Pulling the menu down closes it; nothing happens to the file.
        dismissSheet(app, titleId: "fileMenuTitle")
        XCTAssertEqual(need(app, "fileCount").label, "8 files")

        // Rename, then Cancel: the name stays and the menu stays open.
        openFileMenu(app, "README.md")
        tap(app, "fileMenu-Rename")
        XCTAssertTrue(app.alerts["Rename file"].waitForExistence(timeout: 15))
        app.alerts["Rename file"].buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").waitForExistence(timeout: 10))
        XCTAssertEqual(el(app, "fileMenuTitle").label, "README.md")

        tap(app, "fileMenu-Rename")
        let renameAlert = app.alerts["Rename file"]
        XCTAssertTrue(renameAlert.waitForExistence(timeout: 15))
        let nameField = renameAlert.textFields.firstMatch
        XCTAssertTrue(nameField.waitForExistence(timeout: 10))
        XCTAssertEqual(nameField.value as? String, "README.md")
        snap(app, "22-rename-dialog")
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        nameField.typeText("x")
        renameAlert.buttons["Rename"].tap()
        XCTAssertTrue(row(app, "README.mdx").exists)
        XCTAssertFalse(el(app, "fileRow-README.md").exists)
        waitLabel(need(app, "fileCount"), contains: "8 files")

        openFileMenu(app, "README.mdx")
        tap(app, "fileMenu-Delete")
        let deleteAlert = app.alerts["Delete file?"]
        XCTAssertTrue(deleteAlert.waitForExistence(timeout: 15))
        XCTAssertTrue(deleteAlert.staticTexts["\"README.mdx\" will be permanently deleted."].exists)
        snap(app, "23-delete-dialog")
        deleteAlert.buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").waitForExistence(timeout: 10), "Cancel keeps the menu open")
        tap(app, "fileMenu-Delete")
        XCTAssertTrue(deleteAlert.waitForExistence(timeout: 15))
        deleteAlert.buttons["Delete"].tap()
        waitLabel(need(app, "fileCount"), contains: "7 files")
        XCTAssertFalse(el(app, "fileRow-README.mdx").exists)

        // "Details" opens the viewer, as in the Android app.
        openFileMenu(app, "sample_text.txt")
        tap(app, "fileMenu-Details")
        waitTitle(app, "sample_text.txt")
        waitLabel(need(app, "viewerText"), contains: "Welcome to DocumentViewer!")
        back(app)

        // "Open" and "Edit" from the menu.
        openFileMenu(app, "sample_data.csv")
        tap(app, "fileMenu-Open")
        waitTitle(app, "sample_data.csv")
        back(app)
        openFileMenu(app, "sample_data.csv")
        tap(app, "fileMenu-Edit")
        waitTitle(app, "sample_data.csv")
        waitValue(app.textViews["editorText"], contains: "John Doe,30,New York,Engineering")
        back(app)

        // "Share" opens the share sheet of iOS.
        openFileMenu(app, "sample_data.csv")
        tap(app, "fileMenu-Share")
        sleep(5)
        snap(app, "23b-share-from-file-menu")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: Viewers

    func testViewerOfEveryKindOfDocument() {
        let app = launch(sample: true)
        enterAsGuest(app)

        row(app, "Team notes.docx").tap()
        waitTitle(app, "Team notes.docx")
        let wordText = need(app, "viewerText")
        XCTAssertTrue(wordText.label.hasPrefix("Team notes"), wordText.label)
        XCTAssertTrue(wordText.label.contains("The workshop opens at eight and closes at five."), wordText.label)
        XCTAssertTrue(wordText.label.contains("Thank you for keeping the benches clear."), wordText.label)
        XCTAssertEqual(need(app, "viewerPageLabel").label, "1 / 1")
        XCTAssertEqual(need(app, "viewerZoomLabel").label, "100%")
        XCTAssertFalse(need(app, "viewerPrevPage").isEnabled)
        XCTAssertFalse(need(app, "viewerNextPage").isEnabled)
        XCTAssertTrue(need(app, "viewerEdit").exists)
        snap(app, "24-viewer-word")
        tap(app, "viewerZoomIn")
        tap(app, "viewerZoomIn")
        waitLabel(el(app, "viewerZoomLabel"), contains: "150%")
        snap(app, "25-viewer-zoom-150")
        tap(app, "viewerZoomOut")
        tap(app, "viewerZoomOut")
        tap(app, "viewerZoomOut")
        tap(app, "viewerZoomOut")
        XCTAssertEqual(el(app, "viewerZoomLabel").label, "50%")
        XCTAssertFalse(el(app, "viewerZoomOut").isEnabled)
        XCTAssertTrue(el(app, "viewerZoomIn").isEnabled)
        back(app)

        row(app, "Workshop budget.xlsx").tap()
        waitTitle(app, "Workshop budget.xlsx")
        let sheetText = need(app, "viewerText")
        XCTAssertTrue(sheetText.label.hasPrefix("=== Budget ==="), sheetText.label)
        XCTAssertTrue(sheetText.label.contains("Unit price"), sheetText.label)
        XCTAssertTrue(sheetText.label.contains("Pine bench"), sheetText.label)
        XCTAssertTrue(sheetText.label.contains("=== Summary ==="), sheetText.label)
        snap(app, "26-viewer-excel")
        back(app)

        row(app, "Project plan.pptx").tap()
        waitTitle(app, "Project plan.pptx")
        let slideText = need(app, "viewerText")
        XCTAssertTrue(slideText.label.hasPrefix("--- Slide 1 ---"), slideText.label)
        XCTAssertTrue(slideText.label.contains("• Finish the pine bench"), slideText.label)
        XCTAssertTrue(slideText.label.contains("--- Slide 3 ---"), slideText.label)
        XCTAssertTrue(slideText.label.contains("Questions"), slideText.label)
        snap(app, "27-viewer-powerpoint")
        back(app)

        row(app, "sample_report.html").tap()
        waitTitle(app, "sample_report.html")
        XCTAssertTrue(need(app, "viewerText").label.contains("<h1>Q4 2024 Financial Report</h1>"))
        snap(app, "28-viewer-html-source")
        back(app)

        row(app, "sample_data.csv").tap()
        waitTitle(app, "sample_data.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Name,Age,City,Department"))
        XCTAssertTrue(el(app, "viewerText").label.contains("John Doe,30,New York,Engineering"))
        back(app)

        // A PDF opens in the PDF viewer.
        row(app, "User guide.pdf").tap()
        waitTitle(app, "User guide.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 3")
        XCTAssertFalse(el(app, "viewerEdit").exists, "a PDF has no Edit button")
        snap(app, "29-pdf-viewer")
        tap(app, "pdfZoomIn")
        tap(app, "pdfZoomIn")
        snap(app, "30-pdf-zoomed")
        tap(app, "pdfZoomOut")
        tap(app, "pdfZoomOut")
        tap(app, "pdfNextPage")
        waitLabel(el(app, "pdfPageLabel"), contains: "Page 2 of 3")
        snap(app, "30b-pdf-page-2")
        tap(app, "pdfPrevPage")
        waitLabel(el(app, "pdfPageLabel"), contains: "Page 1 of 3")
        back(app)
        waitTitle(app, "Documents")

        // The share sheet of iOS, opened from the viewer.
        row(app, "sample_text.txt").tap()
        waitTitle(app, "sample_text.txt")
        tap(app, "viewerShare")
        sleep(4)
        snap(app, "31-share-sheet")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: Editing a Word file

    func testEditAWordDocumentSaveAndReopen() {
        let app = launch(sample: true)
        enterAsGuest(app)
        openFileMenu(app, "Team notes.docx")
        tap(app, "fileMenu-Edit")
        waitTitle(app, "Team notes.docx")
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        waitValue(text, contains: "Bring the oak shelf drawings on Monday.")
        waitLabel(need(app, "editorCounts"), contains: "Words: 33")
        snap(app, "32-editor-word")

        text.tap()
        text.typeText(" EDITED")
        waitValue(text, contains: " EDITED")
        XCTAssertTrue(el(app, "editorUndo").isEnabled)
        tap(app, "formatUnderline")
        waitValue(el(app, "formatUnderline"), contains: "on")
        chooseMenuItem(app, menu: "fontSizeMenu", item: "18 pt")
        tap(app, "alignRight")
        snap(app, "33-editor-word-edited")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Documents")

        // The saved file is still a Word file: the viewer and the editor show the new text.
        row(app, "Team notes.docx").tap()
        waitTitle(app, "Team notes.docx")
        let shown = need(app, "viewerText")
        XCTAssertTrue(shown.label.contains(" EDITED"), shown.label)
        XCTAssertTrue(shown.label.contains("The workshop opens at eight and closes at five."), shown.label)
        snap(app, "34-viewer-word-after-edit")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.waitForExistence(timeout: 20))
        waitValue(text, contains: " EDITED")
        waitValue(text, contains: "Deadline: the pine bench is due on Friday.")

        // The editor's Convert button, then its Share button.
        tap(app, "editorConvert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionType").label, "Type: DOCX")
        back(app)
        waitTitle(app, "Team notes.docx")
        tap(app, "editorShare")
        sleep(5)
        snap(app, "34b-share-from-editor")
        XCTAssertEqual(app.state, .runningForeground)
    }

    // MARK: Converting

    func testConvertTextWordExcelAndPDF() {
        let app = launch(sample: true)
        enterAsGuest(app)

        // Text to Word.
        openFileMenu(app, "sample_text.txt")
        tap(app, "fileMenu-Convert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionSource").label, "sample_text.txt")
        XCTAssertEqual(need(app, "conversionType").label, "Type: TXT")
        XCTAssertTrue(app.staticTexts["Source document"].exists)
        XCTAssertEqual(need(app, "convertButton").label, "Convert to PDF")
        snap(app, "35-convert")
        tap(app, "formatMenu")
        XCTAssertTrue(app.buttons["DOCX"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["PDF"].exists)
        snap(app, "36-convert-format-menu")
        app.buttons["DOCX"].tap()
        waitLabel(need(app, "convertButton"), contains: "Convert to DOCX")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionDone", timeout: 60).label, "Conversion complete")
        XCTAssertEqual(need(app, "conversionResult").label, "Result: sample_text.docx")
        snap(app, "37-convert-done")
        tap(app, "convertAnother")
        waitLabel(need(app, "convertButton"), contains: "Convert to DOCX")
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "9 files")
        row(app, "sample_text.docx").tap()
        waitTitle(app, "sample_text.docx")
        waitLabel(need(app, "viewerText"), contains: "Welcome to DocumentViewer!")
        snap(app, "38-converted-word-file")

        // That Word file to PDF, from the viewer's Convert button.
        tap(app, "viewerConvert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionType").label, "Type: DOCX")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionResult", timeout: 60).label, "Result: sample_text.pdf")
        back(app)
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "10 files")
        row(app, "sample_text.pdf").tap()
        waitTitle(app, "sample_text.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 1")
        snap(app, "39-converted-pdf")
        back(app)

        // Excel to CSV.
        openFileMenu(app, "Workshop budget.xlsx")
        tap(app, "fileMenu-Convert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionType").label, "Type: XLSX")
        chooseMenuItem(app, menu: "formatMenu", item: "CSV")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionResult", timeout: 60).label, "Result: Workshop budget.csv")
        back(app)
        row(app, "Workshop budget.csv").tap()
        waitTitle(app, "Workshop budget.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"))
        XCTAssertTrue(el(app, "viewerText").label.contains("Oak shelf,2,12.5,25"))
        snap(app, "40-converted-csv")
        back(app)

        // PDF to text.
        openFileMenu(app, "User guide.pdf")
        tap(app, "fileMenu-Convert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "convertButton").label, "Convert to DOCX")
        chooseMenuItem(app, menu: "formatMenu", item: "TXT")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionResult", timeout: 60).label, "Result: User guide.txt")
        back(app)
        row(app, "User guide.txt").tap()
        waitTitle(app, "User guide.txt")
        waitLabel(need(app, "viewerText"), contains: "page three")
    }

    // MARK: Scan, settings

    func testScanDocumentAndSettings() {
        let app = launch()
        enterAsGuest(app)
        tap(app, "addButton")
        tap(app, "import-scanDocument")
        waitLabel(need(app, "snackbar", timeout: 30), contains: "Added scan_")
        waitLabel(need(app, "fileCount"), contains: "1 files")
        let scan = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "fileRow-scan_")).firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 15))
        XCTAssertTrue(scan.label.contains(".jpg"), scan.label)
        XCTAssertTrue(scan.label.contains("UNK"), scan.label)
        snap(app, "41-scan-added")

        tap(app, "settingsButton")
        waitTitle(app, "Settings")
        for text in ["Auto-save", "Save automatically", "Cloud Sync", "Sync to Google Drive", "Theme", "App Version"] {
            XCTAssertTrue(app.staticTexts[text].exists, text)
        }
        XCTAssertEqual(need(app, "appVersion").label, "1.0.0")
        let autoSave = need(app, "autoSaveSwitch")
        XCTAssertEqual(autoSave.value as? String, "1")
        XCTAssertEqual(need(app, "cloudSyncSwitch").value as? String, "1")
        XCTAssertTrue(need(app, "themeMenu").label.contains("System"))
        snap(app, "42-settings")

        autoSave.tap()
        waitValue(autoSave, contains: "0")
        autoSave.tap()
        waitValue(autoSave, contains: "1")
        autoSave.tap()
        waitValue(autoSave, contains: "0")
        let cloudSync = need(app, "cloudSyncSwitch")
        cloudSync.tap()
        waitValue(cloudSync, contains: "0")
        chooseMenuItem(app, menu: "themeMenu", item: "Light")
        waitLabel(need(app, "themeMenu"), contains: "Light")
        chooseMenuItem(app, menu: "themeMenu", item: "System")
        waitLabel(need(app, "themeMenu"), contains: "System")
        tap(app, "themeMenu")
        XCTAssertTrue(app.buttons["Dark"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Light"].exists)
        snap(app, "43-theme-menu")
        app.buttons["Dark"].tap()
        waitLabel(need(app, "themeMenu"), contains: "Dark")
        snap(app, "44-settings-changed")

        // As in the Android app, the settings are not stored: they start again when the screen opens again.
        back(app)
        waitTitle(app, "Documents")
        tap(app, "settingsButton")
        waitTitle(app, "Settings")
        XCTAssertEqual(need(app, "autoSaveSwitch").value as? String, "1")
        XCTAssertEqual(need(app, "cloudSyncSwitch").value as? String, "1")
        XCTAssertTrue(need(app, "themeMenu").label.contains("System"))
    }

    // MARK: The viewers Android contains but does not show

    func testFormattedViewersAndFileDetails() {
        let app = launch(sample: true, extra: ["-richViewers"])
        enterAsGuest(app)

        row(app, "Team notes.docx").tap()
        waitTitle(app, "Team notes.docx")
        XCTAssertTrue(app.staticTexts["Team notes"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Bring the oak shelf drawings on Monday."].exists)
        XCTAssertFalse(el(app, "viewerText").exists)
        snap(app, "45-word-viewer-formatted")
        back(app)

        row(app, "Workshop budget.xlsx").tap()
        waitTitle(app, "Workshop budget.xlsx")
        XCTAssertTrue(need(app, "sheetTab-Budget").exists)
        XCTAssertTrue(app.staticTexts["Oak shelf"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Unit price"].exists)
        snap(app, "46-excel-viewer-grid")
        tap(app, "sheetTab-Summary")
        XCTAssertTrue(app.staticTexts["Grand total"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Oak shelf"].exists)
        snap(app, "47-excel-viewer-second-sheet")
        back(app)

        row(app, "Project plan.pptx").tap()
        waitTitle(app, "Project plan.pptx")
        XCTAssertEqual(need(app, "slideTitle").label, "Project plan")
        XCTAssertEqual(need(app, "slideLabel").label, "Slide 1 of 3")
        XCTAssertFalse(need(app, "prevSlide").isEnabled)
        snap(app, "48-powerpoint-viewer-slide")
        tap(app, "nextSlide")
        waitLabel(el(app, "slideLabel"), contains: "Slide 2 of 3")
        XCTAssertEqual(el(app, "slideTitle").label, "Next steps")
        tap(app, "nextSlide")
        waitLabel(el(app, "slideLabel"), contains: "Slide 3 of 3")
        XCTAssertFalse(el(app, "nextSlide").isEnabled)
        back(app)

        openFileMenu(app, "User guide.pdf")
        tap(app, "fileMenu-Details")
        XCTAssertEqual(need(app, "detailsTitle").label, "File details")
        XCTAssertTrue(need(app, "detail-Name").label.contains("User guide.pdf"))
        XCTAssertTrue(need(app, "detail-Type").label.contains("PDF"))
        XCTAssertTrue(need(app, "detail-Size").label.contains("KB"))
        XCTAssertTrue(need(app, "detailsPath").label.hasSuffix("documents/User guide.pdf"))
        tap(app, "copyPath")
        snap(app, "49-file-details")
        tap(app, "detailsClose")
        waitGone(el(app, "detailsTitle"))
        XCTAssertEqual(need(app, "fileCount").label, "8 files")

        // A tap beside the dialog closes it too.
        openFileMenu(app, "User guide.pdf")
        tap(app, "fileMenu-Details")
        XCTAssertTrue(el(app, "detailsTitle").waitForExistence(timeout: 20))
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        waitGone(el(app, "detailsTitle"))
    }

    // MARK: Real documents in the running app

    /// Every kind of real file, imported through the import code of the Files picker, opened on screen.
    func testRealDocumentsOpenInTheirViewers() throws {
        let app = try launchWithRealDocuments()
        XCTAssertEqual(need(app, "fileCount").label, "31 files")
        snap(app, "real-list")

        // Word.
        openBySearch(app, "Dogs article.docx")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Why do people enjoy walking with dogs?"))
        XCTAssertEqual(need(app, "viewerPageLabel").label, "1 / 1")
        snap(app, "real-docx")
        back(app)
        openBySearch(app, "Worst colleges.docx")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("A long year in the workshop"))
        XCTAssertTrue(need(app, "viewerPageLabel").label.hasPrefix("1 / "))
        XCTAssertTrue(need(app, "viewerNextPage").isEnabled, "a long document has more than one page")
        tap(app, "viewerNextPage")
        waitLabel(el(app, "viewerPageLabel"), contains: "2 / ")
        XCTAssertTrue(el(app, "viewerPrevPage").isEnabled)
        tap(app, "viewerPrevPage")
        waitLabel(el(app, "viewerPageLabel"), contains: "1 / ")
        snap(app, "real-docx-long")
        back(app)
        openBySearch(app, "Hindi sample.docx")
        XCTAssertTrue(need(app, "viewerText").label.contains("अल्फा हेडिंग 1"))
        snap(app, "real-docx-hindi")
        back(app)
        openBySearch(app, "Notes and comments.docx")
        XCTAssertTrue(need(app, "viewerText").label.contains("Garden planning notes"))
        XCTAssertTrue(el(app, "viewerText").label.contains("Water the beds early in the morning"))
        back(app)

        // Excel and PowerPoint.
        openBySearch(app, "Workshop budget.xlsx")
        let sheet = need(app, "viewerText")
        XCTAssertTrue(sheet.label.hasPrefix("=== Budget ==="), sheet.label)
        XCTAssertTrue(sheet.label.contains("Oak shelf"), sheet.label)
        XCTAssertTrue(sheet.label.contains("=== Summary ==="), sheet.label)
        XCTAssertTrue(sheet.label.contains("Grand total"), sheet.label)
        snap(app, "real-xlsx")
        back(app)
        openBySearch(app, "Workshop plan.pptx")
        let slides = need(app, "viewerText")
        XCTAssertTrue(slides.label.contains("Workshop plan, slide 1"), slides.label)
        XCTAssertTrue(slides.label.contains("--- Slide 6 ---"), slides.label)
        XCTAssertTrue(slides.label.contains("Finish the bread board"), slides.label)
        snap(app, "real-pptx")
        back(app)

        // Text, CSV, a web page.
        openBySearch(app, "Workshop log.txt")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Workshop log for the spring season"))
        snap(app, "real-txt")
        back(app)
        openBySearch(app, "Windows note.txt")
        XCTAssertTrue(need(app, "viewerText").label.contains("Saved by Notepad as Unicode."))
        snap(app, "real-txt-utf16")
        back(app)
        openBySearch(app, "Price list.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"))
        snap(app, "real-csv")
        back(app)
        openBySearch(app, "Garden page.html")
        XCTAssertTrue(need(app, "viewerText").label.contains("<h1>The community garden</h1>"))
        snap(app, "real-html")
        back(app)

        // PDF: page counts, paging, and the locked one.
        openBySearch(app, "Trading handbook.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 13")
        XCTAssertFalse(el(app, "pdfLocked").exists)
        tap(app, "pdfNextPage")
        waitLabel(el(app, "pdfPageLabel"), contains: "Page 2 of 13")
        snap(app, "real-pdf")
        back(app)
        openBySearch(app, "Railway notice 99 pages.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 99")
        snap(app, "real-pdf-99-pages")
        back(app)
        openBySearch(app, "Receipt photos.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 2")
        snap(app, "real-pdf-photos")
        back(app)
        openBySearch(app, "Locked.pdf")
        XCTAssertEqual(need(app, "pdfLocked").label, "This PDF is password protected")
        XCTAssertEqual(need(app, "pdfPageLabel").label, "Page 1 of 1")
        tap(app, "pdfNextPage")
        tap(app, "pdfZoomIn")
        tap(app, "pdfZoomOut")
        XCTAssertTrue(el(app, "pdfLocked").exists)
        snap(app, "real-pdf-locked")
        back(app)

        // Old Office files: listed, but the readers do not know them. The viewer says so, nothing crashes.
        for name in ["Old letter.doc", "Old budget.xls", "Old plan.ppt"] {
            openBySearch(app, name)
            XCTAssertEqual(need(app, "viewerEmpty").label, "No content to display", name)
            XCTAssertFalse(el(app, "viewerText").exists, name)
            snap(app, "real-old-" + (name as NSString).pathExtension)
            back(app)
        }
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "31 files")
    }

    /// A real photo: listed as UNKNOWN with its size, shown as text (as on Android), and turned into a PDF page.
    func testRealPictureIsListedShownAndConverted() throws {
        let app = try launchWithRealDocuments()
        search(app, "Wide photo.jpg")
        let photo = row(app, "Wide photo.jpg")
        XCTAssertTrue(photo.label.contains("UNK"), photo.label)
        XCTAssertTrue(photo.label.contains("77 KB"), photo.label)
        photo.tap()
        waitTitle(app, "Wide photo.jpg")
        XCTAssertTrue(need(app, "viewerPageLabel", timeout: 60).label.hasPrefix("1 / "))
        XCTAssertTrue(need(app, "viewerEdit").exists)
        snap(app, "real-picture-as-text")
        back(app)

        convert(app, "Wide photo.jpg", to: [("PDF", "Wide photo.pdf")])
        search(app, "Wide photo.pdf")
        let made = row(app, "Wide photo.pdf")
        XCTAssertTrue(made.label.contains("PDF"), made.label)
        XCTAssertFalse(made.label.contains(" 0 KB"), "the new file is empty: \(made.label)")
        made.tap()
        waitTitle(app, "Wide photo.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of 1")
        snap(app, "real-picture-pdf")
    }

    /// Edit and save real files, then rename and delete one, all through the screens.
    func testRealDocumentsEditSaveRenameDelete() throws {
        let app = try launchWithRealDocuments()

        // A Word file: edit, save, and the viewer shows the edit; the file is still a Word file.
        openBySearch(app, "Dogs article.docx")
        tap(app, "viewerEdit")
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        waitValue(text, contains: "Why do people enjoy walking with dogs?")
        text.tap()
        text.typeText(" EDITED")
        waitValue(text, contains: " EDITED")
        snap(app, "real-docx-editing")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Dogs article.docx")
        let shown = need(app, "viewerText")
        waitLabel(shown, contains: " EDITED")
        XCTAssertTrue(shown.label.hasPrefix("Why do people enjoy walking with dogs?"), shown.label)
        snap(app, "real-docx-edited")
        back(app)

        // A text file.
        openBySearch(app, "Workshop log.txt")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        waitValue(text, contains: "Workshop log for the spring season")
        text.tap()
        text.typeText("EDITED-LOG ")
        waitValue(text, contains: "EDITED-LOG ")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Workshop log.txt")
        waitLabel(need(app, "viewerText"), contains: "EDITED-LOG ")
        snap(app, "real-txt-edited")
        back(app)

        // The edited Word file converts to a PDF: proof that the save left a readable Word file.
        convert(app, "Dogs article.docx", to: [("PDF", "Dogs article.pdf")])
        search(app, "Dogs article")
        let made = row(app, "Dogs article.pdf")
        XCTAssertFalse(made.label.contains(" 0 KB"), "the new file is empty: \(made.label)")
        waitLabel(need(app, "fileCount"), contains: "2 files")

        // Rename the PDF.
        openFileMenu(app, "Dogs article.pdf")
        tap(app, "fileMenu-Rename")
        let renameAlert = app.alerts["Rename file"]
        XCTAssertTrue(renameAlert.waitForExistence(timeout: 15))
        let nameField = renameAlert.textFields.firstMatch
        XCTAssertEqual(nameField.value as? String, "Dogs article.pdf")
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        nameField.typeText("x")
        renameAlert.buttons["Rename"].tap()
        XCTAssertTrue(row(app, "Dogs article.pdfx").exists)
        XCTAssertFalse(el(app, "fileRow-Dogs article.pdf").exists)
        snap(app, "real-renamed")

        // Delete: Cancel keeps it, Delete removes it.
        openFileMenu(app, "Dogs article.pdfx")
        tap(app, "fileMenu-Delete")
        let deleteAlert = app.alerts["Delete file?"]
        XCTAssertTrue(deleteAlert.waitForExistence(timeout: 15))
        deleteAlert.buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").waitForExistence(timeout: 10))
        tap(app, "fileMenu-Delete")
        XCTAssertTrue(deleteAlert.waitForExistence(timeout: 15))
        deleteAlert.buttons["Delete"].tap()
        waitGone(el(app, "fileRow-Dogs article.pdfx"))
        waitLabel(need(app, "fileCount"), contains: "1 files")
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "31 files")
    }

    /// Every conversion the Convert screen offers, on real files, and the new files open.
    func testRealDocumentsConvertToEveryFormat() throws {
        let app = try launchWithRealDocuments()
        convert(app, "Healthy lifestyle.docx", to: [("PDF", "Healthy lifestyle.pdf"), ("TXT", "Healthy lifestyle.txt")])
        convert(app, "Workshop budget.xlsx", to: [("PDF", "Workshop budget.pdf"), ("CSV", "Workshop budget.csv")])
        convert(app, "Workshop plan.pptx", to: [("PDF", "Workshop plan.pdf")])
        convert(app, "Workshop log.txt", to: [("PDF", "Workshop log.pdf"), ("DOCX", "Workshop log.docx")])
        convert(app, "Product datasheet.pdf", to: [("DOCX", "Product datasheet.docx"), ("TXT", "Product datasheet.txt")])
        convert(app, "Price list.csv", to: [("PDF", "Price list.pdf")])
        snap(app, "real-converted-list")

        // Files the app cannot convert show its error, with Retry.
        convertFails(app, "Locked.pdf", format: "TXT", message: "Conversion failed: the PDF is password protected")
        convertFails(app, "Old letter.doc", format: "PDF", message: "Conversion failed: the file could not be read")
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "41 files")

        // The new files are in the list, not empty, and open with the content of their source.
        for name in ["Healthy lifestyle.pdf", "Workshop budget.pdf", "Workshop plan.pdf", "Workshop log.pdf", "Price list.pdf"] {
            search(app, name)
            let made = row(app, name)
            XCTAssertTrue(made.label.contains("PDF"), made.label)
            XCTAssertFalse(made.label.contains(" 0 KB"), "\(name) is empty: \(made.label)")
            made.tap()
            waitTitle(app, name)
            waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of ")
            XCTAssertFalse(el(app, "pdfLocked").exists)
            if name == "Workshop budget.pdf" { snap(app, "real-xlsx-to-pdf") }
            back(app)
        }
        openBySearch(app, "Healthy lifestyle.txt")
        XCTAssertTrue(need(app, "viewerText").label.lowercased().contains("calm morning"))
        back(app)
        openBySearch(app, "Workshop budget.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"))
        XCTAssertTrue(el(app, "viewerText").label.contains("Oak shelf,2,12.5,25.0"))
        snap(app, "real-xlsx-to-csv")
        back(app)
        openBySearch(app, "Workshop log.docx")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Workshop log for the spring season"))
        snap(app, "real-txt-to-docx")
        back(app)
        openBySearch(app, "Product datasheet.docx")
        XCTAssertTrue(need(app, "viewerText").label.lowercased().contains("folding"))
        snap(app, "real-pdf-to-docx")
        back(app)
        openBySearch(app, "Product datasheet.txt")
        XCTAssertTrue(need(app, "viewerText").label.lowercased().contains("folding"))
        snap(app, "real-pdf-to-txt")
    }

    // MARK: Saved on the phone

    /// Work, close the app, open it again without any reset: everything is still there and opens with the same content.
    func testWorkIsStillThereAfterClosingTheApp() {
        let app = launch(sample: true)
        enterAsGuest(app)

        // Create a Word document and write into it.
        tap(app, "addButton")
        tap(app, "import-createNew")
        waitTitle(app, "New document")
        typeInto(app, "createName", "Diary\n")
        XCTAssertTrue(need(app, "createTypeMenu").label.contains("DOCX"))
        tap(app, "createButton")
        waitTitle(app, "Diary.docx")
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        text.tap()
        text.typeText("Monday we planed the oak shelf")
        waitLabel(need(app, "editorCounts"), contains: "Words: 6")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "9 files")

        // The same name again is refused.
        tap(app, "addButton")
        tap(app, "import-createNew")
        waitTitle(app, "New document")
        typeInto(app, "createName", "Diary\n")
        tap(app, "createButton")
        XCTAssertEqual(need(app, "createError").label, "A document with that name already exists")
        snap(app, "50-create-name-taken")
        back(app)
        waitTitle(app, "Documents")

        // Scan, rename, convert, edit.
        tap(app, "addButton")
        tap(app, "import-scanDocument")
        waitLabel(need(app, "snackbar", timeout: 30), contains: "Added scan_")
        search(app, "README")
        openFileMenu(app, "README.md")
        tap(app, "fileMenu-Rename")
        let renameAlert = app.alerts["Rename file"]
        XCTAssertTrue(renameAlert.waitForExistence(timeout: 15))
        let nameField = renameAlert.textFields.firstMatch
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        nameField.typeText("x")
        renameAlert.buttons["Rename"].tap()
        XCTAssertTrue(row(app, "README.mdx").exists)
        convert(app, "sample_text.txt", to: [("DOCX", "sample_text.docx")])
        openBySearch(app, "Team notes.docx")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.waitForExistence(timeout: 30))
        waitValue(text, contains: "Bring the oak shelf drawings on Monday.")
        text.tap()
        text.typeText(" EDITED")
        tap(app, "editorSave")
        back(app)
        back(app)
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "11 files")
        snap(app, "51-before-closing")

        // Close the app. Start it again: no reset, no sample documents.
        app.terminate()
        let second = launch(reset: false)
        waitTitle(second, "Documents")
        XCTAssertFalse(el(second, "loginSkip").exists, "the guest choice is saved")
        XCTAssertEqual(need(second, "modeBadge").label, "Offline")
        XCTAssertEqual(need(second, "fileCount").label, "11 files")
        snap(second, "52-after-restart")
        openBySearch(second, "Diary.docx")
        XCTAssertEqual(need(second, "viewerText").label, "Monday we planed the oak shelf")
        snap(second, "53-created-document-after-restart")
        back(second)
        openBySearch(second, "Team notes.docx")
        let notes = need(second, "viewerText")
        XCTAssertTrue(notes.label.contains(" EDITED"), notes.label)
        XCTAssertTrue(notes.label.contains("The workshop opens at eight and closes at five."), notes.label)
        back(second)
        openBySearch(second, "sample_text.docx")
        waitLabel(need(second, "viewerText"), contains: "Welcome to DocumentViewer!")
        back(second)
        search(second, "README")
        XCTAssertTrue(row(second, "README.mdx").exists)
        XCTAssertFalse(el(second, "fileRow-README.md").exists)
        search(second, "scan_")
        let scan = second.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "fileRow-scan_")).firstMatch
        XCTAssertTrue(scan.waitForExistence(timeout: 15))
        XCTAssertFalse(scan.label.contains(" 0 KB"), scan.label)
        search(second, "User guide.pdf")
        row(second, "User guide.pdf").tap()
        waitLabel(need(second, "pdfPageLabel"), contains: "Page 1 of 3")
        back(second)

        // Delete one document, close and open again: it stays deleted.
        search(second, "Diary")
        openFileMenu(second, "Diary.docx")
        tap(second, "fileMenu-Delete")
        XCTAssertTrue(second.alerts["Delete file?"].waitForExistence(timeout: 15))
        second.alerts["Delete file?"].buttons["Delete"].tap()
        waitGone(el(second, "fileRow-Diary.docx"))
        clearSearch(second)
        waitLabel(need(second, "fileCount"), contains: "10 files")
        second.terminate()
        let third = launch(reset: false)
        waitTitle(third, "Documents")
        XCTAssertEqual(need(third, "fileCount").label, "10 files")
        search(third, "Diary")
        waitLabel(need(third, "fileCount"), contains: "0 files")
        XCTAssertFalse(el(third, "fileRow-Diary.docx").exists)
        search(third, "README")
        XCTAssertTrue(row(third, "README.mdx").exists)
        snap(third, "54-after-delete-and-restart")
    }
}
