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
        arguments.append(contentsOf: ["-mockServer", "-sampleScan", "-viewerText"])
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

    /// Looks at once, then five times a second: the built-in waits only look once a second.
    private func poll(_ timeout: TimeInterval, _ check: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if check() { return true }
            if Date() >= deadline { return false }
            usleep(200_000)
        }
    }

    /// Waits a moment for the share sheet of iOS, without failing when it has other names on this system.
    private func waitForShareSheet(_ app: XCUIApplication) {
        _ = poll(6) { app.otherElements["ActivityListView"].exists || app.buttons["Close"].exists || app.cells.firstMatch.exists }
    }

    /// Any element with this identifier.
    private func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @discardableResult
    private func need(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20,
                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, id)
        // A Word or PowerPoint file is drawn by iOS: 7 to 29 seconds on the test Macs. The app itself gives up after 60.
        let limit = id == "viewerText" ? max(timeout, 70) : timeout
        XCTAssertTrue(element.appears(limit), "missing \(id)", file: file, line: line)
        return element
    }

    private func tap(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) {
        need(app, id, file: file, line: line).tap()
    }

    private func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = poll(timeout) { element.exists && element.label.contains(text) }
        XCTAssertTrue(found,
                       "expected \"\(text)\" in \"\(element.exists ? element.label : "(missing)")\"", file: file, line: line)
    }

    private func waitValue(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        let found = poll(timeout) { element.exists && ((element.value as? String) ?? "").contains(text) }
        XCTAssertTrue(found,
                       "expected \"\(text)\" in the value \"\(element.exists ? String(describing: element.value) : "(missing)")\"",
                       file: file, line: line)
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(poll(timeout) { !element.exists }, "still on screen", file: file, line: line)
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
        XCTAssertTrue(found.appears(30), "the screen \"\(title)\" did not open", file: file, line: line)
    }

    /// From the login screen into the list, as a guest.
    private func enterAsGuest(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "loginSkip").appears(60), "the login screen did not open", file: file, line: line)
        el(app, "loginSkip").tap()
        waitTitle(app, "Documents", file: file, line: line)
    }

    /// The row of a file in the list; scrolls down, then back up, when it is not on screen.
    private func row(_ app: XCUIApplication, _ fileName: String, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, "fileRow-" + fileName)
        if !element.appears(8) {
            app.swipeUp()
            if !element.appears(3) {
                app.swipeDown()
                app.swipeDown()
            }
        }
        XCTAssertTrue(element.appears(15), "no row for \(fileName)", file: file, line: line)
        return element
    }

    private func openFileMenu(_ app: XCUIApplication, _ fileName: String, file: StaticString = #filePath, line: UInt = #line) {
        row(app, fileName, file: file, line: line).press(forDuration: 1.3)
        XCTAssertTrue(el(app, "fileMenuTitle").appears(20), "the file menu did not open", file: file, line: line)
    }

    /// Types a file name (or a part) into the search field of the list.
    private func search(_ app: XCUIApplication, _ text: String, file: StaticString = #filePath, line: UInt = #line) {
        clearSearch(app)
        typeInto(app, "searchField", text + "\n", file: file, line: line)
    }

    private func clearSearch(_ app: XCUIApplication) {
        let clear = el(app, "clearSearch")
        if clear.exists { clear.tap() }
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

    /// What other software read in the test documents (realdocs.json, copied next to these tests on CI).
    /// The same file names exist in two sets with different content, so nothing about their text is written here.
    private struct RealManifest: Decodable {
        struct Word: Decodable {
            let file: String
            let phrases: [String]
            let tables: Int
        }

        struct PageWords: Decodable {
            let page: Int
            let words: [String]
        }

        struct PDF: Decodable {
            let file: String
            let locked: Bool
            let pages: Int
            let words: [PageWords]
        }

        let docx: [Word]
        let pdf: [PDF]

        func word(_ file: String) throws -> Word {
            try XCTUnwrap(docx.first { $0.file == file }, "\(file) is not in realdocs.json")
        }

        func pdf(_ file: String) throws -> PDF {
            try XCTUnwrap(pdf.first { $0.file == file }, "\(file) is not in realdocs.json")
        }
    }

    private func realManifest() throws -> RealManifest {
        guard let url = Bundle(for: DocumentViewerUITests.self).url(forResource: "realdocs", withExtension: "json") else {
            throw XCTSkip("Real documents are only added on CI")
        }
        return try JSONDecoder().decode(RealManifest.self, from: Data(contentsOf: url))
    }

    /// The size of a test document as the list shows it ("77 KB").
    private func listSize(ofRealFile file: String) throws -> String {
        let name = file as NSString
        let url = try XCTUnwrap(Bundle(for: DocumentViewerUITests.self).url(forResource: name.deletingPathExtension, withExtension: name.pathExtension),
                                "\(file) is missing from the test bundle")
        let bytes = try Data(contentsOf: url).count
        return "\(bytes / 1024) KB"
    }

    /// Letters and digits only, in small letters: the form of the sentences in realdocs.json.
    private func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// The sentences of realdocs.json that the text on screen does not have.
    private func missing(_ phrases: [String], in text: String) -> [String] {
        let all = plain(text)
        return phrases.filter { !all.contains($0) }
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
        XCTAssertTrue(button.appears(15), "menu item \(item) missing", file: file, line: line)
        button.tap()
    }

    // MARK: Login

    func testLoginScreenAndItsChecks() {
        let app = launch()
        XCTAssertEqual(need(app, "loginTitle", timeout: 60).label, "DocumentViewer")
        XCTAssertEqual(need(app, "backendLabel").label, "Backend: http://178.105.240.223/api/")
        XCTAssertEqual(need(app, "loginSubmit").label, "Login")
        XCTAssertEqual(need(app, "loginToggleMode").label, "Don't have an account? Register")
        XCTAssertTrue(app.staticTexts["View, Edit & Convert Documents"].exists, "not on screen: View, Edit & Convert Documents")
        XCTAssertTrue(app.staticTexts["Use app offline without cloud features"].exists, "not on screen: Use app offline without cloud features")
        XCTAssertFalse(el(app, "loginUsername").exists, "loginUsername should not be there / enabled")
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
        XCTAssertFalse(el(app, "fileCount").exists, "fileCount should not be there / enabled")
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
        // Email and password first, the user name last: on the test Mac the simulator never came to rest
        // (60 s before every step) after the email field was used below a user name field.
        need(app, "loginEmail", timeout: 60)
        typeInto(app, "loginEmail", "taken@example.com\n")
        typeInto(app, "loginPassword", "secret1\n")
        tap(app, "loginToggleMode")
        typeInto(app, "loginUsername", "sam\n")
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
        XCTAssertTrue(app.buttons["Sync with server"].appears(15), "not on screen: Sync with server")
        XCTAssertTrue(app.buttons["Logout"].exists, "not on screen: Logout")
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
        XCTAssertTrue(app.staticTexts["Tap + to import a document"].exists, "not on screen: Tap + to import a document")
        XCTAssertEqual(need(app, "fileCount").label, "0 files")
        XCTAssertEqual(need(app, "modeBadge").label, "Offline")
        XCTAssertEqual(need(app, "sortMenu").label, "Sort: RECENT")
        snap(app, "08-documents-empty-guest")

        // A guest can go to the login screen and come back with "Skip".
        tap(app, "moreMenu")
        XCTAssertTrue(app.buttons["Login"].appears(15), "not on screen: Login")
        XCTAssertFalse(app.buttons["Logout"].exists, "should not be on screen: Logout")
        snap(app, "09-more-menu-guest")
        app.buttons["Login"].tap()
        enterAsGuest(app)

        XCTAssertFalse(app.buttons["Add File"].exists, "one button to add a file, at the bottom")
        tap(app, "addButton")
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
        XCTAssertTrue(app.staticTexts["Create a blank document"].exists, "not on screen: Create a blank document")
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
        XCTAssertTrue(need(app, "editorPlaceholder").exists, "editorPlaceholder")
        XCTAssertFalse(need(app, "editorUndo").isEnabled, "editorUndo should not be there / enabled")
        XCTAssertFalse(need(app, "editorRedo").isEnabled, "editorRedo should not be there / enabled")
        snap(app, "13-editor-empty")

        // An empty document cannot be converted: the error and Retry are shown.
        tap(app, "editorConvert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionSource").label, "Trip plan.txt")
        XCTAssertEqual(need(app, "conversionType").label, "Type: TXT")
        XCTAssertEqual(need(app, "convertButton").label, "Convert to PDF")
        tap(app, "convertButton")
        XCTAssertEqual(need(app, "conversionError").label, "Conversion failed: the document has no text")
        XCTAssertTrue(need(app, "conversionRetry").exists, "conversionRetry")
        snap(app, "14-conversion-error")
        tap(app, "conversionRetry")
        XCTAssertEqual(need(app, "conversionError").label, "Conversion failed: the document has no text")
        back(app)
        waitTitle(app, "Trip plan.txt")

        let text = app.textViews["editorText"]
        XCTAssertTrue(text.appears(20), "did not appear")
        text.tap()
        text.typeText("Hello world from the editor")
        waitLabel(el(app, "editorCounts"), contains: "Words: 5  ·  Chars: 27")
        XCTAssertFalse(el(app, "editorPlaceholder").exists, "editorPlaceholder should not be there / enabled")
        XCTAssertTrue(el(app, "editorUndo").isEnabled, "editorUndo")

        // The app goes to the background and comes back: the text that was not saved is still there.
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 20), "the app did not go to the background")
        app.activate()
        XCTAssertTrue(text.appears(30), "did not appear")
        waitValue(text, contains: "Hello world from the editor")
        waitLabel(need(app, "editorCounts"), contains: "Words: 5  ·  Chars: 27")
        waitTitle(app, "Trip plan.txt")
        XCTAssertTrue(el(app, "editorUndo").isEnabled, "editorUndo")

        tap(app, "editorUndo")
        waitLabel(el(app, "editorCounts"), contains: "Chars: 26")
        XCTAssertTrue(el(app, "editorRedo").isEnabled, "editorRedo")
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
        XCTAssertTrue(app.buttons["NAME"].appears(15), "not on screen: NAME")
        XCTAssertTrue(app.buttons["SIZE"].exists, "not on screen: SIZE")
        XCTAssertTrue(app.buttons["RECENT"].exists, "not on screen: RECENT")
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

        // Saving text over these would destroy them, so they have no Edit.
        for name in ["Workshop budget.xlsx", "User guide.pdf"] {
            openFileMenu(app, name)
            XCTAssertTrue(el(app, "fileMenu-Open").exists, name)
            XCTAssertFalse(el(app, "fileMenu-Edit").exists, "Edit on " + name)
            dismissSheet(app, titleId: "fileMenuTitle")
        }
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
        XCTAssertTrue(app.alerts["Rename file"].appears(15), "not on screen: Rename file")
        app.alerts["Rename file"].buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").appears(10), "fileMenuTitle")
        XCTAssertEqual(el(app, "fileMenuTitle").label, "README.md")

        tap(app, "fileMenu-Rename")
        let renameAlert = app.alerts["Rename file"]
        XCTAssertTrue(renameAlert.appears(15), "did not appear")
        let nameField = renameAlert.textFields.firstMatch
        XCTAssertTrue(nameField.appears(10), "did not appear")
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
        XCTAssertTrue(deleteAlert.appears(15), "did not appear")
        XCTAssertTrue(deleteAlert.staticTexts["\"README.mdx\" will be permanently deleted."].exists, "not on screen: 'README.mdx' will be permanently deleted.")
        snap(app, "23-delete-dialog")
        deleteAlert.buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").appears(10), "Cancel keeps the menu open")
        tap(app, "fileMenu-Delete")
        XCTAssertTrue(deleteAlert.appears(15), "did not appear")
        deleteAlert.buttons["Delete"].tap()
        waitLabel(need(app, "fileCount"), contains: "7 files")
        XCTAssertFalse(el(app, "fileRow-README.mdx").exists)

        // "Details" shows the name, kind, size, date and place of the file.
        openFileMenu(app, "sample_text.txt")
        tap(app, "fileMenu-Details")
        XCTAssertTrue(need(app, "detail-Name").label.contains("sample_text.txt"))
        tap(app, "detailsClose")
        waitGone(el(app, "detailsTitle"))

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
        waitForShareSheet(app)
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
        XCTAssertFalse(need(app, "viewerPrevPage").isEnabled, "viewerPrevPage should not be there / enabled")
        XCTAssertFalse(need(app, "viewerNextPage").isEnabled, "viewerNextPage should not be there / enabled")
        XCTAssertTrue(need(app, "viewerEdit").exists, "viewerEdit")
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
        XCTAssertFalse(el(app, "viewerZoomOut").isEnabled, "viewerZoomOut should not be there / enabled")
        XCTAssertTrue(el(app, "viewerZoomIn").isEnabled, "viewerZoomIn")
        back(app)

        row(app, "Workshop budget.xlsx").tap()
        waitTitle(app, "Workshop budget.xlsx")
        XCTAssertTrue(need(app, "sheetTab-Budget").exists, "sheetTab-Budget")
        for cell in ["A", "D", "Unit price", "Pine bench", "46.5"] {
            XCTAssertTrue(app.staticTexts[cell].appears(20), "not on screen: \(cell)")
        }
        XCTAssertFalse(el(app, "viewerText").exists, "a spreadsheet is a grid, not text")
        snap(app, "26-viewer-excel")
        tap(app, "viewerZoomIn")
        tap(app, "viewerZoomIn")
        waitLabel(el(app, "viewerZoomLabel"), contains: "150%")
        snap(app, "26b-viewer-excel-150")
        // The arrows go through the sheets.
        XCTAssertEqual(el(app, "viewerPageLabel").label, "1 / 2")
        tap(app, "viewerNextPage")
        waitLabel(el(app, "viewerPageLabel"), contains: "2 / 2")
        XCTAssertTrue(app.staticTexts["Grand total"].appears(20), "not on screen: Grand total")
        XCTAssertFalse(el(app, "viewerNextPage").isEnabled, "the last sheet has no next one")
        back(app)

        row(app, "Project plan.pptx").tap()
        waitTitle(app, "Project plan.pptx")
        // The sample file is a bare one: where iOS cannot draw it, the app's own slide view stands in.
        XCTAssertTrue(poll(40) { self.el(app, "viewerText").exists || self.el(app, "slideTitle").exists }, "no slides on screen")
        if el(app, "viewerText").exists {
            let slideText = el(app, "viewerText").label
            for words in ["Project plan", "Finish the pine bench", "Questions"] {
                XCTAssertTrue(slideText.contains(words), "\(words) is missing in \(slideText)")
            }
        } else {
            XCTAssertEqual(el(app, "slideTitle").label, "Project plan")
        }
        snap(app, "27-viewer-powerpoint")
        back(app)

        row(app, "sample_report.html").tap()
        waitTitle(app, "sample_report.html")
        XCTAssertTrue(need(app, "viewerText").label.contains("<h1>Q4 2024 Financial Report</h1>"), "the text on screen does not have: <h1>Q4 2024 Financial Report</h1>")
        snap(app, "28-viewer-html-source")
        back(app)

        row(app, "sample_data.csv").tap()
        waitTitle(app, "sample_data.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Name,Age,City,Department"), "the text on screen does not have: Name,Age,City,Department")
        XCTAssertTrue(el(app, "viewerText").label.contains("John Doe,30,New York,Engineering"), "the text on screen does not have: John Doe,30,New York,Engineering")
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
        waitForShareSheet(app)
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
        XCTAssertTrue(text.appears(20), "did not appear")
        waitValue(text, contains: "Bring the oak shelf drawings on Monday.")
        waitLabel(need(app, "editorCounts"), contains: "Words: 33")
        snap(app, "32-editor-word")

        text.tap()
        text.typeText(" EDITED")
        waitValue(text, contains: " EDITED")
        XCTAssertTrue(el(app, "editorUndo").isEnabled, "editorUndo")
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
        XCTAssertTrue(shown.label.contains("EDITED"), shown.label)
        XCTAssertTrue(shown.label.contains("The workshop opens at eight and closes at five."), shown.label)
        snap(app, "34-viewer-word-after-edit")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.appears(20), "did not appear")
        waitValue(text, contains: " EDITED")
        waitValue(text, contains: "Deadline: the pine bench is due on Friday.")

        // The editor's Convert button, then its Share button.
        tap(app, "editorConvert")
        waitTitle(app, "Convert document")
        XCTAssertEqual(need(app, "conversionType").label, "Type: DOCX")
        back(app)
        waitTitle(app, "Team notes.docx")
        tap(app, "editorShare")
        waitForShareSheet(app)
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
        XCTAssertTrue(app.staticTexts["Source document"].exists, "not on screen: Source document")
        XCTAssertEqual(need(app, "convertButton").label, "Convert to PDF")
        snap(app, "35-convert")
        tap(app, "formatMenu")
        XCTAssertTrue(app.buttons["DOCX"].appears(15), "not on screen: DOCX")
        XCTAssertTrue(app.buttons["PDF"].exists, "not on screen: PDF")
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
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"), "the text on screen does not have: Item,Quantity,Unit price,Total")
        XCTAssertTrue(el(app, "viewerText").label.contains("Oak shelf,2,12.5,25"), "the text on screen does not have: Oak shelf,2,12.5,25")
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
        XCTAssertTrue(scan.appears(15), "did not appear")
        XCTAssertTrue(scan.label.contains(".jpg"), scan.label)
        XCTAssertTrue(scan.label.contains("IMG"), scan.label)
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
        XCTAssertTrue(app.buttons["Dark"].appears(15), "not on screen: Dark")
        XCTAssertTrue(app.buttons["Light"].exists, "not on screen: Light")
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

    // MARK: Formatted viewers and the details box

    func testFormattedViewersAndFileDetails() {
        let app = launch(sample: true)
        enterAsGuest(app)

        row(app, "Team notes.docx").tap()
        waitTitle(app, "Team notes.docx")
        waitLabel(need(app, "viewerText"), contains: "Bring the oak shelf drawings on Monday.")
        snap(app, "45-word-viewer-formatted")
        back(app)

        row(app, "Workshop budget.xlsx").tap()
        waitTitle(app, "Workshop budget.xlsx")
        XCTAssertTrue(need(app, "sheetTab-Budget").exists, "sheetTab-Budget")
        XCTAssertTrue(app.staticTexts["Oak shelf"].appears(20), "not on screen: Oak shelf")
        XCTAssertTrue(app.staticTexts["Unit price"].exists, "not on screen: Unit price")
        snap(app, "46-excel-viewer-grid")
        tap(app, "sheetTab-Summary")
        XCTAssertTrue(app.staticTexts["Grand total"].appears(20), "not on screen: Grand total")
        XCTAssertFalse(app.staticTexts["Oak shelf"].exists, "should not be on screen: Oak shelf")
        snap(app, "47-excel-viewer-second-sheet")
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
        XCTAssertTrue(el(app, "detailsTitle").appears(20), "detailsTitle")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
        waitGone(el(app, "detailsTitle"))
    }

    // MARK: Real documents in the running app

    /// One real file of every kind, imported through the import code of the Files picker, opened on screen.
    /// (Every other real file is opened by the unit tests in RealDocumentTests.)
    func testRealDocumentsOpenInTheirViewers() throws {
        let manifest = try realManifest()
        let app = try launchWithRealDocuments()
        XCTAssertEqual(need(app, "fileCount").label, "31 files")
        snap(app, "real-list")

        // Word: a long article. Every sentence other software read in it is on screen, it starts with the
        // first one, and the arrows move through its pages.
        let article = try manifest.word("Worst colleges.docx")
        openBySearch(app, "Worst colleges.docx")
        let articleText = need(app, "viewerText").label
        XCTAssertEqual(missing(article.phrases, in: articleText), [], "sentences of Worst colleges.docx that are not on screen")
        let opening = try XCTUnwrap(article.phrases.first)
        XCTAssertTrue(plain(articleText).hasPrefix(opening), "the text does not start with \(opening): \(articleText.prefix(80))")
        let pageLabel = need(app, "viewerPageLabel").label
        XCTAssertTrue(pageLabel.hasPrefix("1 / "), "page label: \(pageLabel)")
        let pages = Int(pageLabel.dropFirst(4)) ?? 0
        XCTAssertGreaterThan(pages, 1, "Worst colleges.docx should be a long document")
        XCTAssertTrue(need(app, "viewerNextPage").isEnabled, "a long document has more than one page")
        tap(app, "viewerNextPage")
        waitLabel(el(app, "viewerPageLabel"), contains: "2 / \(pages)")
        snap(app, "real-docx-page-2")
        tap(app, "viewerPrevPage")
        waitLabel(el(app, "viewerPageLabel"), contains: "1 / \(pages)")
        snap(app, "real-docx")
        back(app)

        // Word in Hindi.
        let hindi = try manifest.word("Hindi sample.docx")
        openBySearch(app, "Hindi sample.docx")
        XCTAssertEqual(missing(hindi.phrases, in: need(app, "viewerText").label), [], "Hindi sentences that are not on screen")
        snap(app, "real-docx-hindi")
        back(app)

        // Word with tables and with a picture (the screenshots show whether they are there).
        for name in ["Table with notes.docx", "Coupons table.docx"] {
            openBySearch(app, name)
            XCTAssertGreaterThan(need(app, "viewerText", timeout: 40).label.count, 10, name)
            snap(app, "real-look-" + (name as NSString).deletingPathExtension)
            back(app)
        }

        // Excel and PowerPoint.
        openBySearch(app, "Workshop budget.xlsx")
        XCTAssertTrue(need(app, "sheetTab-Budget").exists, "sheetTab-Budget")
        XCTAssertTrue(app.staticTexts["Oak shelf"].appears(20), "not on screen: Oak shelf")
        XCTAssertTrue(app.staticTexts["Grand total"].appears(20), "not on screen: Grand total")
        snap(app, "real-xlsx")
        tap(app, "sheetTab-Summary")
        XCTAssertTrue(app.staticTexts["Workshop summary"].appears(20), "not on screen: Workshop summary")
        XCTAssertFalse(app.staticTexts["Oak shelf"].exists, "the first sheet is still on screen")
        snap(app, "real-xlsx-sheet-2")
        back(app)
        openBySearch(app, "Workshop plan.pptx")
        // A file made by PowerPoint's own kind of software has to be drawn by iOS, not by the stand-in.
        let slides = need(app, "viewerText", timeout: 40)
        XCTAssertTrue(slides.label.contains("Workshop plan, slide 1"), slides.label)
        XCTAssertTrue(slides.label.contains("Workshop plan, slide 6"), slides.label)
        XCTAssertTrue(slides.label.contains("Finish the bread board"), slides.label)
        snap(app, "real-pptx")
        XCTAssertEqual(need(app, "viewerPageLabel").label, "1 / 6")
        for number in 2...6 {
            tap(app, "viewerNextPage")
            waitLabel(el(app, "viewerPageLabel"), contains: "\(number) / 6")
            if number == 3 { sleep(1); snap(app, "real-pptx-slide-3") }
        }
        XCTAssertFalse(el(app, "viewerNextPage").isEnabled, "the last slide has no next one")
        tap(app, "viewerZoomIn")
        tap(app, "viewerZoomIn")
        waitLabel(el(app, "viewerZoomLabel"), contains: "150%")
        snap(app, "real-pptx-zoomed")
        back(app)

        // Text (a Windows "Unicode" file), CSV, a web page.
        openBySearch(app, "Windows note.txt")
        XCTAssertTrue(need(app, "viewerText").label.contains("Saved by Notepad as Unicode."), "the text on screen does not have: Saved by Notepad as Unicode.")
        snap(app, "real-txt")
        back(app)
        openBySearch(app, "Price list.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"), "the text on screen does not have: Item,Quantity,Unit price,Total")
        snap(app, "real-csv")
        back(app)
        openBySearch(app, "Garden page.html")
        XCTAssertTrue(need(app, "viewerText").label.contains("<h1>The community garden</h1>"), "the text on screen does not have: <h1>The community garden</h1>")
        snap(app, "real-html")
        back(app)

        // PDF: page count and paging; then the locked one.
        let handbook = try manifest.pdf("Trading handbook.pdf")
        XCTAssertFalse(handbook.locked, "Trading handbook.pdf should be an open file")
        openBySearch(app, "Trading handbook.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of \(handbook.pages)")
        XCTAssertFalse(el(app, "pdfLocked").exists, "an open PDF shows the locked line")
        tap(app, "pdfNextPage")
        waitLabel(el(app, "pdfPageLabel"), contains: "Page 2 of \(handbook.pages)")
        snap(app, "real-pdf")
        back(app)
        let longest = try manifest.pdf("Railway notice 99 pages.pdf")
        openBySearch(app, "Railway notice 99 pages.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of \(longest.pages)")
        snap(app, "real-pdf-long")
        back(app)
        XCTAssertTrue(try manifest.pdf("Locked.pdf").locked, "Locked.pdf should be a locked file")
        openBySearch(app, "Locked.pdf")
        XCTAssertEqual(need(app, "pdfLocked").label, "This PDF is password protected")
        // PDFKit knows how many pages a locked file has, but shows none of them before the password.
        XCTAssertTrue(need(app, "pdfPageLabel").label.hasPrefix("Page 1 of "))
        tap(app, "pdfZoomIn")
        tap(app, "pdfZoomOut")
        XCTAssertTrue(el(app, "pdfLocked").exists, "pdfLocked")
        snap(app, "real-pdf-locked")
        back(app)

        // An old Excel file is the same grid as a new one.
        openBySearch(app, "Old budget.xls")
        XCTAssertTrue(need(app, "sheetTab-Budget").exists)
        XCTAssertTrue(app.staticTexts["Oak shelf"].appears(10), "no cells of the old Excel file")
        snap(app, "real-old-xls")
        tap(app, "sheetTab-Summary")
        XCTAssertTrue(app.staticTexts["Workshop summary"].appears(10), "the second sheet of an old Excel file did not open")
        XCTAssertEqual(need(app, "viewerPageLabel").label, "2 / 2")
        snap(app, "real-old-xls-sheet-2")
        back(app)

        // Other old Office files are drawn by iOS.
        for name in ["Old letter.doc", "Old plan.ppt"] {
            openBySearch(app, name)
            XCTAssertGreaterThan(need(app, "viewerText", timeout: 40).label.count, 10, name)
            XCTAssertFalse(el(app, "viewerEmpty").exists, name)
            if name.hasSuffix("doc") { XCTAssertEqual(need(app, "viewerPageLabel").label, "1 / 1", "a letter of half a page") }
            snap(app, "real-old-" + (name as NSString).pathExtension)
            back(app)
        }
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "31 files")
    }

    /// A real photo: listed with its size, shown as a picture that can be zoomed, and turned into a PDF page.
    func testRealPictureIsListedShownAndConverted() throws {
        let size = try listSize(ofRealFile: "Wide photo.jpg")
        let app = try launchWithRealDocuments()
        // Every picture of the set is in the list with its own size.
        for name in ["Tall photo.jpg", "Form page.jpg", "Drawing.png"] {
            search(app, name)
            let other = row(app, name)
            XCTAssertTrue(other.label.contains("IMG"), "\(name): \(other.label)")
            XCTAssertTrue(other.label.contains(try listSize(ofRealFile: name)), "\(name): \(other.label)")
        }
        search(app, "Wide photo.jpg")
        let photo = row(app, "Wide photo.jpg")
        XCTAssertTrue(photo.label.contains("IMG"), photo.label)
        XCTAssertTrue(photo.label.contains(size), "expected \(size) in \(photo.label)")
        photo.tap()
        waitTitle(app, "Wide photo.jpg")
        let picture = need(app, "viewerPicture", timeout: 60)
        XCTAssertEqual(picture.label, "Photo Wide photo.jpg")
        XCTAssertFalse(el(app, "viewerText").exists, "a photo is not shown as text")
        XCTAssertEqual(need(app, "viewerPageLabel").label, "1 / 1")
        let fitted = picture.frame.width
        XCTAssertGreaterThan(picture.frame.width, picture.frame.height, "the wide photo is not squeezed")
        tap(app, "viewerZoomIn")
        tap(app, "viewerZoomIn")
        waitLabel(need(app, "viewerZoomLabel"), contains: "150%")
        XCTAssertEqual(picture.frame.width, fitted * 1.5, accuracy: 3)
        snap(app, "real-picture-zoomed")
        tap(app, "viewerZoomOut")
        tap(app, "viewerZoomOut")
        waitLabel(need(app, "viewerZoomLabel"), contains: "100%")
        XCTAssertFalse(el(app, "viewerEdit").exists, "a picture has no Edit button: saving would destroy it")
        snap(app, "real-picture")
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
        let article = try realManifest().word("Dogs article.docx")
        XCTAssertEqual(article.tables, 0, "this check needs a file without tables: the editor shows body text only")
        let app = try launchWithRealDocuments()

        // A Word file: edit, save, and the viewer shows the edit; the file is still a Word file.
        openBySearch(app, "Dogs article.docx")
        XCTAssertEqual(missing(article.phrases, in: need(app, "viewerText").label), [], "sentences that are not in the viewer")
        tap(app, "viewerEdit")
        let text = app.textViews["editorText"]
        XCTAssertTrue(text.appears(30), "the editor did not open")
        XCTAssertTrue(poll(20) { self.missing(article.phrases, in: (text.value as? String) ?? "").isEmpty },
                      "sentences that are not in the editor: \(missing(article.phrases, in: (text.value as? String) ?? ""))")
        text.tap()
        text.typeText(" EDITED ")
        waitValue(text, contains: " EDITED ")
        snap(app, "real-docx-editing")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Dogs article.docx")
        let shown = need(app, "viewerText")
        // Where the typed word lands depends on where the tap put the cursor: it can fall inside one sentence
        // at most. All the others are unchanged.
        waitLabel(shown, contains: "EDITED")
        let broken = missing(article.phrases, in: shown.label)
        XCTAssertLessThanOrEqual(broken.count, 1, "sentences lost by the save: \(broken)")
        snap(app, "real-docx-edited")
        back(app)

        // A text file.
        openBySearch(app, "Workshop log.txt")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.appears(30), "did not appear")
        waitValue(text, contains: "Workshop log for the spring season")
        text.tap()
        text.typeText(" EDITED-LOG ")
        waitValue(text, contains: " EDITED-LOG ")
        tap(app, "editorSave")
        back(app)
        waitTitle(app, "Workshop log.txt")
        waitLabel(need(app, "viewerText"), contains: " EDITED-LOG ")
        XCTAssertTrue(el(app, "viewerText").label.contains("Workshop log for the spring season"), "the text on screen does not have: Workshop log for the spring season")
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
        XCTAssertTrue(renameAlert.appears(15), "did not appear")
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
        XCTAssertTrue(deleteAlert.appears(15), "did not appear")
        deleteAlert.buttons["Cancel"].tap()
        XCTAssertTrue(el(app, "fileMenuTitle").appears(10), "fileMenuTitle")
        tap(app, "fileMenu-Delete")
        XCTAssertTrue(deleteAlert.appears(15), "did not appear")
        deleteAlert.buttons["Delete"].tap()
        waitGone(el(app, "fileRow-Dogs article.pdfx"))
        waitLabel(need(app, "fileCount"), contains: "1 files")
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "31 files")
    }

    /// Every target format of the Convert screen once, on real files, and the new files open.
    /// (Every pair of source and target is converted by the unit tests in RealDocumentTests.)
    func testRealDocumentsConvertToEveryFormat() throws {
        let app = try launchWithRealDocuments()
        convert(app, "Workshop budget.xlsx", to: [("PDF", "Workshop budget.pdf"), ("CSV", "Workshop budget.csv")])
        convert(app, "Workshop log.txt", to: [("DOCX", "Workshop log.docx")])
        convert(app, "Product datasheet.pdf", to: [("TXT", "Product datasheet.txt")])
        snap(app, "real-converted-list")

        // Files the app cannot convert show its error, with Retry.
        convertFails(app, "Locked.pdf", format: "TXT", message: "Conversion failed: the PDF is password protected")
        convertFails(app, "Old letter.doc", format: "PDF", message: "Conversion failed: the file could not be read")
        clearSearch(app)
        waitLabel(need(app, "fileCount"), contains: "35 files")

        // The new files are in the list, not empty, and open with the content of their source.
        search(app, "Workshop budget.pdf")
        let made = row(app, "Workshop budget.pdf")
        XCTAssertTrue(made.label.contains("PDF"), made.label)
        XCTAssertFalse(made.label.contains(" 0 KB"), "the new file is empty: \(made.label)")
        made.tap()
        waitTitle(app, "Workshop budget.pdf")
        waitLabel(need(app, "pdfPageLabel"), contains: "Page 1 of ")
        XCTAssertFalse(el(app, "pdfLocked").exists, "pdfLocked should not be there / enabled")
        snap(app, "real-xlsx-to-pdf")
        back(app)
        openBySearch(app, "Workshop budget.csv")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Item,Quantity,Unit price,Total"), "the text on screen does not have: Item,Quantity,Unit price,Total")
        XCTAssertTrue(el(app, "viewerText").label.contains("Oak shelf,2,12.5,25.0"), "the text on screen does not have: Oak shelf,2,12.5,25.0")
        snap(app, "real-xlsx-to-csv")
        back(app)
        openBySearch(app, "Workshop log.docx")
        XCTAssertTrue(need(app, "viewerText").label.hasPrefix("Workshop log for the spring season"), "the text on screen does not have: Workshop log for the spring season")
        snap(app, "real-txt-to-docx")
        back(app)
        openBySearch(app, "Product datasheet.txt")
        // The words other software read on the first page of the PDF are in the text file.
        let datasheet = try realManifest().pdf("Product datasheet.pdf")
        let firstPage = try XCTUnwrap(datasheet.words.first { $0.page == 0 }, "realdocs.json has no words for page 1").words
        let converted = plain(need(app, "viewerText").label)
        XCTAssertEqual(firstPage.filter { !converted.contains($0) }, [], "words of page 1 of Product datasheet.pdf that are not in the text file")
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
        XCTAssertTrue(text.appears(30), "did not appear")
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
        waitLabel(need(app, "fileCount"), contains: "10 files")
        search(app, "README")
        openFileMenu(app, "README.md")
        tap(app, "fileMenu-Rename")
        let renameAlert = app.alerts["Rename file"]
        XCTAssertTrue(renameAlert.appears(15), "did not appear")
        let nameField = renameAlert.textFields.firstMatch
        nameField.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        nameField.typeText("x")
        renameAlert.buttons["Rename"].tap()
        XCTAssertTrue(row(app, "README.mdx").exists)
        convert(app, "sample_text.txt", to: [("DOCX", "sample_text.docx")])
        openBySearch(app, "Team notes.docx")
        tap(app, "viewerEdit")
        XCTAssertTrue(text.appears(30), "did not appear")
        waitValue(text, contains: "Bring the oak shelf drawings on Monday.")
        text.tap()
        text.typeText(" EDITED ")
        waitValue(text, contains: " EDITED ")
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
        XCTAssertTrue(notes.label.contains("EDITED"), notes.label)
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
        XCTAssertTrue(scan.appears(15), "did not appear")
        XCTAssertFalse(scan.label.contains(" 0 KB"), scan.label)

        // Delete one document, close and open again: it stays deleted.
        search(second, "Diary")
        openFileMenu(second, "Diary.docx")
        tap(second, "fileMenu-Delete")
        XCTAssertTrue(second.alerts["Delete file?"].appears(15), "not on screen: Delete file?")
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

    // MARK: Notepad

    func testNotepadCreateAndFindANote() {
        let app = launch(extra: ["-fakeToday", "2026-12-28"])
        enterAsGuest(app)
        XCTAssertEqual(need(app, "notepadButton").label, "Notepad")
        snap(app, "55-documents-notepad-button")
        tap(app, "notepadButton")
        waitTitle(app, "Notepad")
        XCTAssertEqual(need(app, "notepadTabNotes").label, "Notes")
        XCTAssertEqual(need(app, "notepadTabJournal").label, "Daily journal")
        waitLabel(need(app, "notesEmpty"), contains: "No notes yet")
        snap(app, "56-notepad-empty")

        // Cancel makes nothing.
        tap(app, "noteNew")
        need(app, "noteDialogTitle")
        tap(app, "noteCancel")
        waitGone(el(app, "noteDialogTitle"))
        XCTAssertTrue(el(app, "notesEmpty").exists, "notesEmpty")

        createNote(app, title: "Shopping list", text: "Oats and apples")
        snap(app, "58-notepad-one-note")
        createNote(app, title: "Garden", text: "Water the beans")
        XCTAssertTrue(need(app, "noteRow-Shopping list").exists, "noteRow-Shopping list")
        waitLabel(need(app, "noteRow-Garden"), contains: "Water the beans")

        // By title, by a word of the text, and a word that is nowhere.
        typeInto(app, "noteSearch", "shop\n")
        waitGone(el(app, "noteRow-Garden"))
        XCTAssertTrue(need(app, "noteRow-Shopping list").exists, "noteRow-Shopping list")
        snap(app, "59-notepad-search")
        tap(app, "noteSearchClear")
        need(app, "noteRow-Garden")
        typeInto(app, "noteSearch", "beans\n")
        waitGone(el(app, "noteRow-Shopping list"))
        need(app, "noteRow-Garden")
        tap(app, "noteSearchClear")
        typeInto(app, "noteSearch", "zebra\n")
        waitLabel(need(app, "notesEmpty"), contains: "No note found")

        // The notes are files of the normal list.
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "2 files")
        row(app, "Note Shopping list.docx").tap()
        waitTitle(app, "Note Shopping list.docx")
        XCTAssertEqual(need(app, "viewerText").label, "Oats and apples")
    }

    /// Makes a note from the Notes tab, writes into it and comes back without the Save button.
    private func createNote(_ app: XCUIApplication, title: String, text: String,
                            file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "noteNew", file: file, line: line)
        typeInto(app, "noteTitle", title + "\n", file: file, line: line)
        snap(app, "57-new-note-" + title)
        tap(app, "noteCreate", file: file, line: line)
        waitTitle(app, "Note " + title + ".docx", file: file, line: line)
        typeInto(app, "editorText", text, file: file, line: line)
        waitValue(app.textViews["editorText"], contains: text, file: file, line: line)
        back(app, file: file, line: line)
        waitTitle(app, "Notepad", file: file, line: line)
        waitLabel(need(app, "noteRow-" + title, file: file, line: line), contains: text, file: file, line: line)
    }

    func testNotepadDailyJournalSavesByItself() {
        let app = launch(extra: ["-fakeToday", "2026-12-28"])
        enterAsGuest(app)
        tap(app, "notepadButton")
        waitTitle(app, "Notepad")
        tap(app, "notepadTabJournal")
        let today = need(app, "journalRow-2026-12-28")
        waitLabel(today, contains: "Today")
        waitLabel(today, contains: "Nothing written yet")
        snap(app, "60-journal-today-empty")

        today.tap()
        waitTitle(app, "2026-12-28 Journal.docx")
        typeInto(app, "editorText", "Planted two pear trees")
        // Saved a moment after typing, without the Save button and without leaving.
        waitLabel(need(app, "editorCounts"), contains: "Words: 4")
        let status = need(app, "editorSaveStatus")
        let saved = poll(20) { status.exists && status.label == "Saved" }
        XCTAssertTrue(saved, "the page did not save itself")
        snap(app, "61-journal-editor-saved")
        // Saved on leaving too: Back right after typing.
        app.textViews["editorText"].typeText(" today")
        back(app)
        waitTitle(app, "Notepad")
        waitLabel(need(app, "journalRow-2026-12-28"), contains: "Planted two pear trees today")
        snap(app, "62-journal-today-written")

        tap(app, "journalRow-2026-12-28")
        waitTitle(app, "2026-12-28 Journal.docx")
        waitValue(app.textViews["editorText"], contains: "Planted two pear trees today")
        back(app)
        waitTitle(app, "Notepad")
        back(app)
        waitTitle(app, "Documents")
        waitLabel(need(app, "fileCount"), contains: "1 files")
        XCTAssertTrue(row(app, "2026-12-28 Journal.docx").exists)
        snap(app, "63-journal-in-documents")

        // The next day, after a restart: today is a new first row, yesterday's page is below it.
        app.terminate()
        let second = launch(reset: false, extra: ["-fakeToday", "2026-12-29"])
        waitTitle(second, "Documents")
        tap(second, "notepadButton")
        waitTitle(second, "Notepad")
        tap(second, "notepadTabJournal")
        waitLabel(need(second, "journalRow-2026-12-29"), contains: "Today")
        waitLabel(need(second, "journalRow-2026-12-28"), contains: "Planted two pear trees today")
        XCTAssertLessThan(el(second, "journalRow-2026-12-29").frame.minY, el(second, "journalRow-2026-12-28").frame.minY)
        snap(second, "64-journal-next-day")
    }
}

private extension XCUIElement {
    /// Like `waitForExistence`, but an element that is already there is found at once.
    func appears(_ timeout: TimeInterval) -> Bool {
        if exists { return true }
        return waitForExistence(timeout: timeout)
    }
}
