import XCTest

/// Takes the App Store screenshots: real screens with the app's own invented documents.
/// Run with `SHOTS=1` (a big iPhone and a tidy status bar).
final class StoreScreenshotTests: UITestBase {

    /// Messages at the bottom go away after a few seconds.
    private func settle(_ app: XCUIApplication) {
        waitGone(el(app, "toast"))
        usleep(800_000)
    }

    func testStoreHomeAndTools() {
        let app = launch()
        home(app)
        settle(app)
        snap(app, "s4-home")
        tools(app)
        settle(app)
        snap(app, "s7-tools")
    }

    func testStoreConvert() {
        let app = launch()
        home(app)
        tools(app)
        tap(app, "tool-Word → PDF")
        pick(app, "Marketing Plan 2026.docx")
        converted(app, "Done — Marketing Plan 2026.pdf")
        settle(app)
        snap(app, "s1a-convert-done")
        tap(app, "convertOpen")
        XCTAssertTrue(el(app, "pdfPages").soon(40))
        settle(app)
        snap(app, "s1b-converted-pdf")
    }

    func testStoreWordEditor() {
        let app = launch()
        openFromHome(app, "Marketing Plan 2026.docx")
        XCTAssertTrue(text(app, containing: "Marketing Plan 2026").soon(40))
        settle(app)
        snap(app, "s2a-word-viewer")
        tap(app, "docxEditButton")
        need(app, "para-0", timeout: 30)
        tap(app, "para-1")
        need(app, "fmt-bold")
        tap(app, "fmt-bold")
        tap(app, "fmt-color-1A56DB")
        settle(app)
        snap(app, "s2b-word-editor")
    }

    func testStoreSign() {
        let app = launch()
        openFromHome(app, "B2B Project Proposal.pdf")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        slidePdf(app, toEnd: true, expect: "3 / 3")
        tap(app, "pdfSignButton")
        tap(app, "signatureImport")
        need(app, "signaturePhoto", timeout: 30)
        tap(app, "signatureDone")
        need(app, "placeSignature", timeout: 30)
        settle(app)
        snap(app, "s3a-place-signature")
        tap(app, "placeConfirm")
        title(app, "signed_")
        waitLabel(need(app, "pdfPageLabel", timeout: 40), contains: "/ 3")
        slidePdf(app, toEnd: true, expect: "3 / 3")
        settle(app)
        snap(app, "s3b-signed-pdf")
    }

    func testStoreExcelAndSlides() {
        let app = launch()
        openFromHome(app, "Monthly Budget.xlsx")
        need(app, "cell-B3", timeout: 30)
        tap(app, "xlsxEditButton")
        tap(app, "cell-D6", timeout: 30)
        need(app, "cellField")
        settle(app)
        snap(app, "s5-excel-editor")
    }

    func testStoreScan() {
        let app = launch()
        home(app)
        tap(app, "homeScan")
        tap(app, "cameraShutter", timeout: 30)
        XCTAssertTrue(el(app, "cropHandle-tl").soon(30))
        settle(app)
        snap(app, "s6-scan-crop")
    }
}
