import XCTest

/// The Word editor's tools: font and size, pictures, find and replace.
final class WordToolsUITests: UITestBase {

    /// Opens the sample Word file in the editor.
    private func openEditor(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        openFromHome(app, "Welcome — Read me first.docx", file: file, line: line)
        tap(app, "docxEditButton", file: file, line: line)
        need(app, "para-0", timeout: 30, file: file, line: line)
    }

    // MARK: 19. Insert a picture

    func testInsertPictureIntoAWordFile() {
        let app = launch()
        openEditor(app)
        tap(app, "para-1")
        tap(app, "editorMore")
        tapButton(app, "Insert picture")
        let picture = need(app, "paraPicture-2-0", timeout: 30)
        XCTAssertGreaterThan(picture.frame.height, 60, "the picture is shown")
        snap(app, "153-word-picture-inserted")
        tap(app, "editorUndo")
        waitGone(el(app, "paraPicture-2-0"))
        tap(app, "editorRedo")
        need(app, "paraPicture-2-0", timeout: 30)
        tap(app, "editorSave")
        expectToast(app, "Saved")
        tap(app, "backButton")
        openFromHome(app, "Welcome — Read me first.docx")
        let shown = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "docxPicture-")).firstMatch
        reveal(app, shown)
        XCTAssertTrue(shown.exists, "the viewer shows the saved picture")
        snap(app, "154-word-picture-in-viewer")
    }

    // MARK: 20. Find and replace

    func testFindNextPreviousAndReplace() {
        let app = launch()
        openEditor(app)
        tap(app, "editorSearch")
        XCTAssertFalse(need(app, "findNext").isEnabled, "nothing to look for yet")
        typeInto(need(app, "editorSearchField"), "document")
        waitLabel(need(app, "findCount"), contains: "1 of 2")
        waitLabel(need(app, "findSnippet"), contains: "Word document")
        snap(app, "155-word-find")
        tap(app, "findNext")
        waitLabel(need(app, "findCount"), contains: "2 of 2")
        tap(app, "findNext")
        waitLabel(need(app, "findCount"), contains: "1 of 2")
        tap(app, "findPrevious")
        waitLabel(need(app, "findCount"), contains: "2 of 2")
        tap(app, "findNext")

        // One place, then all of them.
        typeInto(need(app, "replaceField"), "letter")
        tap(app, "replaceOne")
        waitLabel(need(app, "findCount"), contains: "1 of 1")
        tap(app, "editorUndo")
        waitLabel(need(app, "findCount"), contains: "of 2")
        tap(app, "replaceAll")
        expectToast(app, "Replaced 2 matches")
        waitLabel(need(app, "findCount"), contains: "No matches")
        snap(app, "156-word-replaced-all")
        tap(app, "editorSearchClose")
        waitGone(el(app, "editorSearchField"))
        tap(app, "editorSave")
        expectToast(app, "Saved")
        tap(app, "backButton")
        openFromHome(app, "Welcome — Read me first.docx")
        expectText(app, "This is a Word letter.")
    }

    // MARK: 18. Font and size

    func testFontAndSizeChoosers() {
        let app = launch()
        openEditor(app)
        tap(app, "para-1")
        waitLabel(need(app, "fmt-font"), contains: "Document font")
        tap(app, "fmt-font")
        XCTAssertTrue(app.buttons["Times New Roman"].soon(15))
        XCTAssertTrue(app.buttons["Calibri"].exists)
        snap(app, "150-word-font-list")
        tapButton(app, "Georgia")
        waitLabel(need(app, "fmt-font"), contains: "Georgia")
        tap(app, "fmt-size")
        XCTAssertTrue(app.buttons["72"].soon(15))
        snap(app, "151-word-size-list")
        tapButton(app, "24")
        waitLabel(need(app, "fmt-size"), contains: "24")
        snap(app, "152-word-georgia-24")
        tap(app, "editorSave")
        expectToast(app, "Saved")
        tap(app, "backButton")

        openEditor(app)
        tap(app, "para-1")
        waitLabel(need(app, "fmt-font"), contains: "Georgia")
        waitLabel(need(app, "fmt-size"), contains: "24")
    }
}
