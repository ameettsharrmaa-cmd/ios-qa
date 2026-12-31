import XCTest

/// Whole slides, templates for new presentations, and formulas, rows, columns and sheets in the Excel editor.
final class SlidesAndSheetsUITests: UITestBase {

    /// The text in an editor field.
    private func fieldText(_ app: XCUIApplication, _ id: String, file: StaticString = #filePath, line: UInt = #line) -> String {
        (need(app, id, file: file, line: line).value as? String) ?? ""
    }

    /// The whole slide is on the screen, in the middle, as wide as the screen or as high.
    private func checkSlideFits(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        need(app, "slideImage", timeout: 30, file: file, line: line)
        // Measured on the picture of the screen: the frame the test tool gives is that of the whole page, not of
        // the slide. Near both edges the slide's colour stands on the black screen, 3/4 as high as it is wide.
        guard let shot = app.screenshot().image.cgImage else { XCTFail("no picture", file: file, line: line); return }
        for part in [0.02, 0.98] {
            let run: (start: Int, length: Int) = colored(shot, column: Int(Double(shot.width) * part))
            XCTAssertEqual(Double(run.length) / Double(shot.width), 0.75, accuracy: 0.02, "height at \(part)", file: file, line: line)
            let middle = Double(run.start) + Double(run.length) / 2
            XCTAssertEqual(middle / Double(shot.height), 0.5, accuracy: 0.05, "in the middle at \(part)", file: file, line: line)
        }
    }

    /// The longest run of rows that are not black in one column of the picture.
    private func colored(_ image: CGImage, column: Int) -> (start: Int, length: Int) {
        let height: Int = image.height
        var pixels = [UInt8](repeating: 0, count: height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: -column, y: 0, width: image.width, height: height))
        }
        var best: (start: Int, length: Int) = (start: 0, length: 0)
        var start = 0
        for row in 0...height {
            var light = 0
            if row < height { for c in 0..<3 { light += Int(pixels[row * 4 + c]) } }
            if light > 24 { continue }
            if row - start > best.length { best = (start: start, length: row - start) }
            start = row + 1
        }
        return best
    }

    // MARK: 15. Add, duplicate, move, delete and play slides

    func testArrangeSlidesSaveAndPlay() {
        let app = launch(sample: false)
        home(app)
        tap(app, "fabOpen")
        tap(app, "addNewSlides")
        tap(app, "template-dark")
        title(app, "Edit Presentation")
        // The boxes are named by a slide's own number, which stays when it moves: 0 is the first slide made.
        retype(need(app, "pptxField-0:0", timeout: 30), "First")
        XCTAssertFalse(need(app, "slideDelete-1").isEnabled, "the last slide cannot be deleted")
        XCTAssertFalse(need(app, "slideUp-1").isEnabled)

        tap(app, "slideDuplicate-1")
        need(app, "slideNumber-2")
        XCTAssertEqual(fieldText(app, "pptxField-1:0"), "First", "the copy has the typed text")
        retype(need(app, "pptxField-1:0"), "Second")
        tap(app, "slideUp-2")
        XCTAssertLessThan(need(app, "pptxField-1:0").frame.minY, need(app, "pptxField-0:0").frame.minY, "the copy is first now")
        snap(app, "75-slides-moved")
        tap(app, "slideDown-1")
        XCTAssertGreaterThan(need(app, "pptxField-1:0").frame.minY, need(app, "pptxField-0:0").frame.minY, "and second again")

        tap(app, "pptxAddSlide")
        need(app, "slideNumber-3")
        retype(need(app, "pptxField-2:0"), "Third")
        tap(app, "pptxSave")
        expectToast(app, "Saved")

        // Delete: Cancel keeps the slide, Delete removes it.
        reveal(app, need(app, "slideDelete-3"))
        tap(app, "slideDelete-3")
        XCTAssertTrue(app.alerts["Delete slide?"].soon(15))
        snap(app, "76-slides-delete-dialog")
        alertButton(app, "Cancel")
        need(app, "slideNumber-3")
        tap(app, "slideDelete-3")
        alertButton(app, "Delete")
        waitGone(el(app, "slideNumber-3"))
        tap(app, "slideDown-1")

        // Play shows the new order before it is saved, and comes back to the editor.
        tap(app, "pptxPlay")
        waitLabel(need(app, "slideShowCounter", timeout: 180), contains: "1 / 2")
        need(app, "slideImage", timeout: 30)
        snap(app, "77-slides-play-from-editor")
        checkSlideFits(app)
        tap(app, "slideShowExit")
        title(app, "Edit Presentation")
        tap(app, "pptxSave")
        expectToast(app, "Saved")

        // The viewer reads the saved file: Second, First.
        tap(app, "backButton")
        title(app, "New presentation.pptx")
        waitLabel(need(app, "slideCounter", timeout: 30), contains: "Slide 1 of 2")
        waitLabel(need(app, "slideTitle"), contains: "Second")
        tap(app, "slideNext")
        waitLabel(need(app, "slideTitle"), contains: "First")
    }

    // MARK: 17. Formulas, rows, columns and sheets

    func testFormulasRowsColumnsAndSheets() {
        let app = launch(sample: false)
        home(app)
        tap(app, "fabOpen")
        tap(app, "addNewExcel")
        title(app, "Edit Spreadsheet")
        tap(app, "cell-B2", timeout: 30)
        retype(need(app, "cellField"), "4")
        tap(app, "cell-C2")
        retype(need(app, "cellField"), "30")
        tap(app, "cell-A2")
        retype(need(app, "cellField"), "=C2/B2")
        waitLabel(need(app, "cell-A2"), contains: "7.5")
        snap(app, "66-excel-typed-formula")

        // Another value: the result follows. Nothing to divide by: the error, as in Excel.
        tap(app, "cell-B2")
        retype(need(app, "cellField"), "0")
        waitLabel(need(app, "cell-A2"), contains: "#DIV/0!")
        retype(need(app, "cellField"), "5")
        waitLabel(need(app, "cell-A2"), contains: "6")
        tap(app, "cell-A3")
        retype(need(app, "cellField"), "=SUM(A2:C2)")
        waitLabel(need(app, "cell-A3"), contains: "41")

        // A row and a column at the end of the grid of 30 x 8.
        tap(app, "xlsxAddRow")
        waitLabel(need(app, "cellRef"), contains: "A31")
        need(app, "cell-A31")
        tap(app, "xlsxAddColumn")
        waitLabel(need(app, "cellRef"), contains: "I1")
        need(app, "cell-I31")
        snap(app, "67-excel-added-row-and-column")

        // A second sheet with a formula that reads the first.
        tap(app, "xlsxAddSheet")
        need(app, "sheetTab-Sheet2")
        tap(app, "cell-A1")
        retype(need(app, "cellField"), "=Sheet1!A2*2")
        waitLabel(need(app, "cell-A1"), contains: "12")
        snap(app, "68-excel-second-sheet-formula")
        tap(app, "xlsxSave")
        expectToast(app, "Saved")

        // The viewer reads the saved file.
        tap(app, "backButton")
        title(app, "New spreadsheet.xlsx")
        waitLabel(need(app, "cell-A2", timeout: 30), contains: "6")
        tap(app, "cell-A2")
        waitLabel(need(app, "formulaBar"), contains: "=C2/B2")
        tap(app, "sheetTab-Sheet2")
        waitLabel(need(app, "cell-A1"), contains: "12")
    }

    // MARK: 16. Templates

    func testSlideTemplates() {
        let app = launch(sample: false)
        home(app)
        tap(app, "fabOpen")
        tap(app, "addNewSlides")
        waitLabel(need(app, "templateTitle"), contains: "Choose a template")
        let themes: [(String, String)] = [("plain", "Plain white"), ("blue", "Blue"), ("dark", "Dark"), ("warm", "Warm")]
        for (id, name) in themes { XCTAssertEqual(need(app, "template-\(id)").label, name) }
        snap(app, "78-slide-templates")
        tap(app, "templateClose")
        waitGone(el(app, "templateTitle"))

        tap(app, "fabOpen")
        tap(app, "addNewSlides")
        tap(app, "template-warm")
        title(app, "Edit Presentation")
        retype(need(app, "pptxField-0:0", timeout: 30), "Warm deck")
        // The picture of the played slide shows the colours.
        tap(app, "pptxPlay")
        waitLabel(need(app, "slideShowCounter", timeout: 180), contains: "1 / 1")
        need(app, "slideImage", timeout: 30)
        snap(app, "79-warm-template-played")
        checkSlideFits(app)
        tap(app, "slideShowExit")
        XCTAssertEqual(fieldText(app, "pptxField-0:0"), "Warm deck", "the unsaved text is still there")
    }
}
