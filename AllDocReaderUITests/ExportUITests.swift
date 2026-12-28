import XCTest

/// The "Share or export" list. Mail, the share list, the save screen and the print screen are not opened: the app
/// shows a note with what would open, and "Save to iPhone" saves into the app's Downloads. Conversions are real.
final class ExportUITests: UITestBase {

    /// The list is open and has exactly these rows.
    private func checkRows(_ app: XCUIApplication, _ ids: [String], file: StaticString = #filePath, line: UInt = #line) {
        waitLabel(need(app, "exportSheetTitle", file: file, line: line), contains: "Share or export", file: file, line: line)
        for id in ["email", "whatsapp", "save", "pdf", "word", "print"] {
            XCTAssertEqual(el(app, "export-\(id)").exists, ids.contains(id), "row \(id)", file: file, line: line)
        }
    }

    private func checkNote(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 20,
                           file: StaticString = #filePath, line: UInt = #line) {
        waitLabel(need(app, "mockExport", timeout: timeout, file: file, line: line), contains: words, file: file, line: line)
        tap(app, "mockExportClose", file: file, line: line)
        waitGone(el(app, "mockExport"), file: file, line: line)
    }

    // MARK: 21. A PDF

    func testExportListOfAPdf() {
        let app = launch()
        openFromHome(app, "B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        tap(app, "pdfShareButton")
        checkRows(app, ["email", "whatsapp", "save", "word", "print"])
        waitLabel(need(app, "exportFileName"), contains: "B2B Project Proposal.pdf")
        XCTAssertEqual(need(app, "export-email").label, "Email")
        XCTAssertEqual(need(app, "export-whatsapp").label, "WhatsApp or another app")
        XCTAssertEqual(need(app, "export-save").label, "Save to iPhone")
        snap(app, "160-export-list-pdf")
        tap(app, "exportClose")
        waitGone(el(app, "exportSheetTitle"))

        tap(app, "pdfShareButton")
        tap(app, "export-email")
        checkNote(app, "Email: B2B Project Proposal.pdf")
        tap(app, "pdfShareButton")
        tap(app, "export-print")
        checkNote(app, "Print: B2B Project Proposal.pdf")
        tap(app, "pdfShareButton")
        tap(app, "export-save")
        expectToast(app, "Saved to Downloads: B2B Project Proposal.pdf")
        tap(app, "pdfShareButton")
        tap(app, "export-word")
        expectToast(app, "B2B Project Proposal.docx", timeout: 120)
        snap(app, "161-export-pdf-as-word")
    }

    // MARK: 22. The Word editor, with unsaved text

    func testExportFromTheWordEditor() {
        let app = launch()
        openFromHome(app, "Marketing Plan 2026.docx")
        XCTAssertTrue(el(app, "docxShareButton").soon(30), "the Word viewer has the list too")
        tap(app, "docxEditButton")
        typeInto(need(app, "para-1", timeout: 30), "Zebra7 ")
        tap(app, "editorMore")
        tapButton(app, "Share")
        checkRows(app, ["email", "whatsapp", "save", "pdf", "print"])
        snap(app, "162-export-list-word")
        tap(app, "export-whatsapp")
        checkNote(app, "Share list: Marketing Plan 2026.docx")

        tap(app, "editorMore")
        tapButton(app, "Share")
        tap(app, "export-pdf")
        expectToast(app, "Saved to Downloads: Marketing Plan 2026.pdf", timeout: 180)
        tap(app, "editorMore")
        tapButton(app, "Share")
        tap(app, "export-print")
        checkNote(app, "Print: Marketing Plan 2026.pdf", timeout: 180)

        // The PDF has the text that was not saved.
        tap(app, "backButton")
        let made = findFile(app, "Marketing Plan 2026.pdf")
        made.tap()
        need(app, "pdfPages", timeout: 40)
        tap(app, "pdfSearchButton")
        typeInto(need(app, "pdfSearchField"), "Zebra7")
        tap(app, "pdfSearchGo")
        waitLabel(need(app, "pdfSearchStatus"), contains: "match(es)")
        snap(app, "163-exported-pdf-has-unsaved-text")
    }

    // MARK: 23. Excel, Slides and text

    func testExportListsOfOtherFiles() {
        let app = launch()
        openFromHome(app, "Monthly Budget.xlsx")
        tap(app, "xlsxShareButton", timeout: 30)
        checkRows(app, ["email", "whatsapp", "save", "pdf", "print"])
        snap(app, "164-export-list-excel")
        tap(app, "exportClose")
        tap(app, "backButton")
        openFromHome(app, "Pitch Deck.pptx")
        tap(app, "pptxShareButton", timeout: 30)
        checkRows(app, ["email", "whatsapp", "save", "pdf", "print"])
        tap(app, "exportClose")
        tap(app, "backButton")
        openFromHome(app, "Meeting Notes.txt")
        tap(app, "docxShareButton", timeout: 30)
        checkRows(app, ["email", "whatsapp", "save", "print"])
        snap(app, "165-export-list-text")
        tap(app, "export-save")
        expectToast(app, "Saved to Downloads: Meeting Notes")
    }
}
