import XCTest
import PDFKit
import UIKit
@testable import AllDocReader

/// Spreadsheets, presentations, PDF tools, pictures, signatures, the scanner's image work and the view models
/// that open and convert files. The cases follow the Android tests Phase1, Phase2, Phase4, F1 to F3 and G1.
final class OfficeAndPDFTests: RootedTestCase {

    // MARK: Fixtures

    private func budgetXlsx() -> Data {
        XlsxBuilder.build(sheets: [
            (name: "Budget", rows: [
                [.text("Item"), .text("Qty")],
                [.text("Pens"), .number(5)],
                [.text("Paper"), .number(3)],
                [.text("Total"), .formula("SUM(B2:B3)", cached: 8)],
            ]),
            (name: "Notes", rows: [[.text("Second sheet")]]),
        ])
    }

    private func deck() -> Data {
        PptxBuilder.build(slides: [
            (title: "Intro Slide", body: ["First bullet point", "Second bullet point"]),
            (title: "Second Slide", body: ["More text"]),
        ])
    }

    private func textPDF(_ pages: [[String]], name: String) throws -> URL {
        try TestSupport.write(SampleFiles.textPDF(pages: pages), name, in: AppPaths.openedDir)
    }

    private func solid(_ color: UIColor, _ size: CGSize = CGSize(width: 400, height: 300)) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// A picture that does not compress well: every pixel is a different random colour.
    private func noisy(width: Int, height: Int) throws -> UIImage {
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var seed: UInt32 = 12345
        var i = 0
        while i < bytes.count {
            seed = seed &* 1_664_525 &+ 1_013_904_223
            bytes[i] = UInt8(truncatingIfNeeded: seed >> 24)
            bytes[i + 1] = UInt8(truncatingIfNeeded: seed >> 16)
            bytes[i + 2] = UInt8(truncatingIfNeeded: seed >> 8)
            i += 4
        }
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.noneSkipLast.rawValue
        let made: CGImage? = bytes.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return nil }
            return context.makeImage()
        }
        return UIImage(cgImage: try XCTUnwrap(made))
    }

    // MARK: Number formats

    func testCellNumberFormats() {
        XCTAssertEqual(CellNumberFormat.general(5), "5")
        XCTAssertEqual(CellNumberFormat.general(12.5), "12.5")
        XCTAssertEqual(CellNumberFormat.general(0.1 + 0.2), "0.3")
        XCTAssertEqual(CellNumberFormat.general(-3), "-3")
        XCTAssertEqual(CellNumberFormat.format(12.5, formatID: 164, code: "\"$\"#,##0.00"), "$12.50")
        XCTAssertEqual(CellNumberFormat.format(1937.5, formatID: 164, code: "\"$\"#,##0.00"), "$1,937.50")
        XCTAssertEqual(CellNumberFormat.format(0.125, formatID: 165, code: "0.0%"), "12.5%")
        XCTAssertEqual(CellNumberFormat.format(0.5, formatID: 9, code: nil), "50%")
        XCTAssertEqual(CellNumberFormat.format(1234567, formatID: 3, code: nil), "1,234,567")
        XCTAssertEqual(CellNumberFormat.format(3.14159, formatID: 2, code: nil), "3.14")
        XCTAssertEqual(CellNumberFormat.format(7, formatID: 0, code: nil), "7")
        XCTAssertEqual(CellNumberFormat.format(-1234.5, formatID: 4, code: nil), "-1,234.50")
        XCTAssertEqual(CellNumberFormat.format(-20, formatID: 37, code: nil), "(20)")
        XCTAssertEqual(CellNumberFormat.format(46095, formatID: 14, code: nil), "3/14/26")
        XCTAssertEqual(CellNumberFormat.format(46095, formatID: 200, code: "yyyy-mm-dd"), "2026-03-14")
        XCTAssertEqual(CellNumberFormat.format(46095.75, formatID: 200, code: "d mmm yyyy h:mm"), "14 Mar 2026 18:00")
        XCTAssertEqual(CellNumberFormat.format(0.5, formatID: 18, code: nil), "12:00 PM")
        XCTAssertTrue(CellNumberFormat.isDate("m/d/yy"))
        XCTAssertFalse(CellNumberFormat.isDate("#,##0.00"))
        XCTAssertFalse(CellNumberFormat.isDate("\"day\" 0"))
        XCTAssertEqual(CellNumberFormat.group("1234567.5"), "1,234,567.5")
        XCTAssertEqual(CellNumberFormat.group("123"), "123")
    }

    func testCellReferencesAndSharedFormulas() {
        XCTAssertEqual(Xlsx.colName(0), "A")
        XCTAssertEqual(Xlsx.colName(25), "Z")
        XCTAssertEqual(Xlsx.colName(26), "AA")
        XCTAssertEqual(Xlsx.colName(27), "AB")
        XCTAssertEqual(Xlsx.colName(701), "ZZ")
        XCTAssertEqual(Xlsx.parseRef("B3").row, 2)
        XCTAssertEqual(Xlsx.parseRef("B3").col, 1)
        XCTAssertEqual(Xlsx.parseRef("AA10").col, 26)
        XCTAssertEqual(CellPos(row: 2, col: 1).name, "B3")
        XCTAssertEqual(XlsxReader.shiftFormula("B2*C2", rows: 1, cols: 0), "B3*C3")
        XCTAssertEqual(XlsxReader.shiftFormula("SUM($A$1:A5)+Sheet2!B$2", rows: 2, cols: 1), "SUM($A$1:B7)+Sheet2!C$2")
        XCTAssertEqual(XlsxReader.shiftFormula("LOG10(A1)&\"A1\"", rows: 1, cols: 0), "LOG10(A2)&\"A1\"")
    }

    // MARK: Spreadsheets

    func testXlsxRendersSheetsCellsAndFormulas() throws {
        let workbook = try XlsxReader.read(budgetXlsx())
        XCTAssertEqual(workbook.sheets.count, 2, "expected 2 sheets")
        let budget = workbook.sheets[0]
        XCTAssertEqual(budget.name, "Budget")
        XCTAssertEqual(budget.rows[0][0].value, "Item")
        XCTAssertEqual(budget.rows[1][1].value, "5")
        let total = budget.rows[3][1]
        XCTAssertEqual(total.value, "8", "the saved result of the formula")
        XCTAssertEqual(total.formula, "=SUM(B2:B3)")
        XCTAssertNil(budget.rows[1][1].formula)
        XCTAssertEqual(budget.maxCols, 2)
        XCTAssertFalse(budget.truncated)
        XCTAssertEqual(workbook.sheets[1].name, "Notes")
        XCTAssertTrue(XlsxReader.plainText(workbook).contains("Pens\t5"))
    }

    func testXlsxGapsAndLargeSheets() throws {
        // A cell far to the right in row 3 only: rows 1 and 2 stay, empty.
        let sparse = try XlsxReader.read(XlsxBuilder.build(sheets: [(name: "S", rows: [[], [], [.empty, .empty, .text("here")]])]))
        XCTAssertEqual(sparse.sheets[0].rows.count, 3)
        XCTAssertEqual(sparse.sheets[0].rows[0], [])
        XCTAssertEqual(sparse.sheets[0].rows[2].map { $0.value }, ["", "", "here"])
        XCTAssertEqual(sparse.sheets[0].maxCols, 3)

        var many: [[XlsxBuilder.Cell]] = []
        for i in 0..<620 { many.append([.number(Double(i))]) }
        let large = try XlsxReader.read(XlsxBuilder.build(sheets: [(name: "Big", rows: many)]))
        XCTAssertEqual(large.sheets[0].rows.count, 500, "the viewer shows the first 500 rows")
        XCTAssertTrue(large.sheets[0].truncated)
        XCTAssertEqual(large.sheets[0].rows[499][0].value, "499")

        XCTAssertEqual(try XlsxReader.read(XlsxBuilder.build(sheets: [(name: "Empty", rows: [])])).sheets[0].rows.count, 0)
        XCTAssertThrowsError(try XlsxReader.read(Data("not a workbook".utf8)))
    }

    func testEditValueCellProtectsFormulaAndSaves() throws {
        let edits: [XlsxEditor.CellKey: String] = [
            XlsxEditor.CellKey(sheet: 0, row: 1, col: 1): "10",          // a number
            XlsxEditor.CellKey(sheet: 0, row: 3, col: 1): "999",         // the formula cell: must stay
            XlsxEditor.CellKey(sheet: 0, row: 2, col: 0): "Paper & ink", // a text
            XlsxEditor.CellKey(sheet: 0, row: 6, col: 3): "far away",    // a new row and cell
            XlsxEditor.CellKey(sheet: 1, row: 0, col: 0): "",            // emptied
            XlsxEditor.CellKey(sheet: 9, row: 0, col: 0): "no such sheet",
        ]
        let saved = try XlsxEditor.apply(edits: edits, to: budgetXlsx())
        let workbook = try XlsxReader.read(saved)
        let sheet = workbook.sheets[0]
        XCTAssertEqual(sheet.rows[1][1].value, "10", "value cell not updated")
        XCTAssertEqual(sheet.rows[3][1].formula, "=SUM(B2:B3)", "formula cell was overwritten")
        XCTAssertEqual(sheet.rows[3][1].value, "8")
        XCTAssertEqual(sheet.rows[2][0].value, "Paper & ink")
        XCTAssertEqual(sheet.rows.count, 7)
        XCTAssertEqual(sheet.rows[6].map { $0.value }, ["", "", "", "far away"])
        XCTAssertEqual(sheet.rows[0][0].value, "Item", "untouched cells are kept")
        XCTAssertEqual(workbook.sheets[1].rows[0][0].value, "")
        // Excel is asked to work the formulas out again when it opens the file.
        let book = try XCTUnwrap(try OfficePackage(data: saved).tree("xl/workbook.xml"))
        XCTAssertEqual(book.child("calcPr")?.attr("fullCalcOnLoad"), "1")
    }

    @MainActor
    func testXlsxEditorViewModelSaves() throws {
        let url = try TestSupport.write(budgetXlsx(), "Budget.xlsx", in: AppPaths.openedDir)
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        let vm = XlsxEditorViewModel(recents: store)
        vm.load(url: url, name: "Budget.xlsx")
        XCTAssertEqual(vm.workbook?.sheets.count, 2)
        XCTAssertEqual(store.all().first?.format, .xlsx)
        vm.editCell(sheet: 0, row: 1, col: 1, value: "12")
        XCTAssertEqual(vm.edits.count, 1)
        vm.save(isSubscribed: true, asCopy: true)
        XCTAssertTrue((vm.lastMessage ?? "").hasPrefix("Saved a copy: edited_"), vm.lastMessage ?? "")
        XCTAssertEqual(try XlsxReader.read(try Data(contentsOf: url)).sheets[0].rows[1][1].value, "5", "a copy leaves the file alone")
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(vm.lastMessage, "Saved")
        XCTAssertEqual(try XlsxReader.read(try Data(contentsOf: url)).sheets[0].rows[1][1].value, "12")
        var asked = false
        vm.requireSubscription = { asked = true }
        vm.save(isSubscribed: false, asCopy: false)
        XCTAssertTrue(asked)
    }

    // MARK: Presentations

    func testPptxRendersSlidesAndText() throws {
        let slides = try PptxReader.read(deck())
        XCTAssertEqual(slides.slides.count, 2, "expected 2 slides")
        XCTAssertEqual(slides.slides[0].title, "Intro Slide")
        XCTAssertTrue(slides.slides[0].body.contains { $0.contains("First bullet") }, "body missing")
        XCTAssertEqual(slides.slides[0].body, ["First bullet point\nSecond bullet point"])
        XCTAssertEqual(slides.slides[1].title, "Second Slide")
        XCTAssertEqual(slides.slides[1].index, 1)
        XCTAssertTrue(PptxReader.plainText(slides).contains("Second Slide\nMore text"))
        let untitled = try PptxReader.read(PptxBuilder.build(slides: [(title: "", body: [])]))
        XCTAssertEqual(untitled.slides[0].title, "Slide 1")
        XCTAssertEqual(untitled.slides[0].body, [])
        XCTAssertThrowsError(try PptxReader.read(budgetXlsx()), "a workbook has no slides")
    }

    func testEditSlideTextAndSave() throws {
        let url = try TestSupport.write(deck(), "Deck.pptx", in: AppPaths.openedDir)
        let editor = PptxEditor()
        let items = try editor.load(url: url)
        XCTAssertEqual(items.map { $0.id }, ["0:0", "0:1", "1:0", "1:1"], "the text shapes of both slides")
        XCTAssertEqual(items[0].text, "Intro Slide")
        var title = items[0]
        title.text = "EDITED TITLE"
        editor.update(title)
        let copy = try editor.save(asCopy: true)
        XCTAssertFalse(copy.wroteToOriginal)
        XCTAssertFalse(copy.bytes.isEmpty, "empty save")
        let slides = try PptxReader.read(copy.bytes)
        XCTAssertEqual(slides.slides[0].title, "EDITED TITLE", "edit not saved")
        XCTAssertTrue(slides.slides[0].body[0].contains("First bullet point"), "untouched text lost")
        XCTAssertEqual(slides.slides[1].title, "Second Slide", "second slide lost")
        XCTAssertEqual(try PptxReader.read(try Data(contentsOf: url)).slides[0].title, "Intro Slide")
        // Changing a text box with two paragraphs: the new text is in the first, the second is emptied.
        var body = items[1]
        body.text = "One line now"
        editor.update(body)
        XCTAssertTrue(try editor.save(asCopy: false).wroteToOriginal)
        let saved = try PptxReader.read(try Data(contentsOf: url))
        XCTAssertEqual(saved.slides[0].body, ["One line now"])
        XCTAssertEqual(saved.slides[0].title, "EDITED TITLE")
        // Typing the old text back means there is nothing to save for that box.
        title.text = "Intro Slide"
        editor.update(title)
        XCTAssertEqual(try PptxReader.read(try editor.save(asCopy: true).bytes).slides[0].title, "Intro Slide")
    }

    @MainActor
    func testPptxEditorViewModelSaves() throws {
        let url = try TestSupport.write(deck(), "Deck.pptx", in: AppPaths.openedDir)
        let vm = PptxEditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url: url, name: "Deck.pptx")
        XCTAssertFalse(vm.loading)
        XCTAssertEqual(vm.items.count, 4)
        var item = vm.items[2]
        item.text = "Changed second title"
        vm.edit(item)
        XCTAssertEqual(vm.items[2].text, "Changed second title")
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(vm.lastMessage, "Saved")
        XCTAssertEqual(try PptxReader.read(try Data(contentsOf: url)).slides[1].title, "Changed second title")
        vm.save(isSubscribed: true, asCopy: true)
        XCTAssertTrue((vm.lastMessage ?? "").hasPrefix("Saved a copy: edited_"))
    }

    // MARK: PDF search and tools

    func testPdfTextSearchFindsTermsOnCorrectPages() throws {
        let url = try textPDF([["Invoice", "The invoice number is 42. Please pay this invoice."], ["Contract", "This contract starts today."]],
                              name: "search.pdf")
        let searcher = PDFTextSearcher()
        XCTAssertEqual(try searcher.open(url), 2)
        let invoice = searcher.search("INVOICE")
        XCTAssertEqual(invoice.count, 1, "invoice should be on one page")
        XCTAssertEqual(invoice[0].page, 0, "invoice on page 0")
        XCTAssertEqual(invoice[0].count, 3)
        XCTAssertTrue(invoice[0].snippet.lowercased().contains("invoice"))
        let contract = searcher.search("contract")
        XCTAssertEqual(contract.count, 1)
        XCTAssertEqual(contract[0].page, 1, "contract on page 1")
        XCTAssertTrue(searcher.search("zebra").isEmpty)
        XCTAssertTrue(searcher.search("   ").isEmpty)
        searcher.close()
        XCTAssertTrue(searcher.search("invoice").isEmpty, "nothing is found after closing")
    }

    func testMergeCombinesPagesAndSplitExtracts() throws {
        let two = try textPDF([["A1"], ["A2"]], name: "two.pdf")
        let three = try textPDF([["B1"], ["B2"], ["B3"]], name: "three.pdf")
        let merged = try PDFTools.merge([two, three], outName: "merged.pdf")
        XCTAssertEqual(merged.lastPathComponent, "merged.pdf")
        XCTAssertEqual(AppPaths.relativePath(of: merged), "DocOffice/merged.pdf")
        XCTAssertEqual(try PDFTools.pageCount(merged), 5, "merged page count")
        XCTAssertTrue((PDFDocument(url: merged)?.page(at: 2)?.string ?? "").contains("B1"), "the second file follows the first")
        XCTAssertThrowsError(try PDFTools.merge([two], outName: "merged.pdf"), "one file is not enough")

        let extracted = try PDFTools.split(merged, pageIndices: [4, 0, 2], outName: "extracted.pdf")
        XCTAssertEqual(try PDFTools.pageCount(extracted), 3, "extracted page count")
        XCTAssertTrue((PDFDocument(url: extracted)?.page(at: 0)?.string ?? "").contains("B3"), "pages keep the given order")
        XCTAssertThrowsError(try PDFTools.split(merged, pageIndices: [9, -1], outName: "extracted.pdf"), "no valid page")
    }

    func testCompressShrinksImagePdfAndKeepsTextPdf() throws {
        let picture = try noisy(width: 1000, height: 1300)
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let imagePDF = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            picture.draw(in: page)
        }
        let source = try TestSupport.write(imagePDF, "photo.pdf", in: AppPaths.openedDir)
        let result = try PDFTools.compress(source, outName: "compressed.pdf")
        XCTAssertEqual(try PDFTools.pageCount(result.file), 1, "compressed not valid")
        XCTAssertEqual(result.beforeBytes, Int64(imagePDF.count))
        XCTAssertLessThan(result.afterBytes, result.beforeBytes, "image PDF should shrink (\(result.beforeBytes) -> \(result.afterBytes))")
        let size = try XCTUnwrap(PDFDocument(url: result.file)?.page(at: 0)?.bounds(for: .mediaBox).size)
        XCTAssertEqual(size.width, 612, accuracy: 1)
        XCTAssertEqual(size.height, 792, accuracy: 1)

        // A page full of text: as a picture it would be much larger than the text itself.
        var lines: [String] = ["Small text file"]
        for n in 1...18 {
            lines.append("Line \(n): the workshop finished oak shelf number \(n) before the morning market opened its doors today.")
        }
        let text = try textPDF([lines], name: "text.pdf")
        let kept = try PDFTools.compress(text, outName: "compressed.pdf")
        XCTAssertEqual(kept.afterBytes, kept.beforeBytes, "a text PDF is kept as it is")
        XCTAssertTrue((PDFDocument(url: kept.file)?.string ?? "").contains("Small text file"), "the text is still text")
    }

    func testLockedPdfIsReportedAsLocked() throws {
        let plain = try textPDF([["Secret plan"]], name: "plain.pdf")
        let locked = AppPaths.openedDir.appendingPathComponent("locked.pdf")
        let document = try XCTUnwrap(PDFDocument(url: plain))
        XCTAssertTrue(document.write(to: locked, withOptions: [.userPasswordOption: "open-me", .ownerPasswordOption: "owner-me"]))
        XCTAssertThrowsError(try PDFOpen.document(locked)) { error in
            XCTAssertEqual(error as? PDFOpenError, .locked)
            XCTAssertEqual(error.localizedDescription, "This PDF is locked with a password.")
        }
        XCTAssertThrowsError(try PDFTools.pageCount(locked))
        XCTAssertThrowsError(try PDFTools.merge([plain, locked], outName: "merged.pdf"))
        XCTAssertThrowsError(try PDFTools.compress(locked, outName: "compressed.pdf"))
        XCTAssertThrowsError(try PDFOpen.document(Data("not a pdf".utf8)))
    }

    // MARK: Pictures and signatures

    func testImageToPdfCombinesImagesIntoValidPdf() throws {
        var files: [URL] = []
        for (index, color) in [UIColor.red, UIColor.green, UIColor.blue].enumerated() {
            let data = try XCTUnwrap(solid(color).jpegData(compressionQuality: 0.9))
            files.append(try TestSupport.write(data, "picture\(index).jpg", in: root))
        }
        let pdf = try ImageToPDF.create(imageURLs: files, outName: "images_1.pdf")
        XCTAssertEqual(pdf.lastPathComponent, "images_1.pdf")
        let document = try XCTUnwrap(PDFDocument(url: pdf), "output PDF missing")
        XCTAssertEqual(document.pageCount, 3, "page count should equal image count")
        let size = try XCTUnwrap(document.page(at: 0)?.bounds(for: .mediaBox).size)
        XCTAssertEqual(size.width, 595.28, accuracy: 1, "A4")
        XCTAssertEqual(size.height, 841.89, accuracy: 1, "A4")
        XCTAssertThrowsError(try ImageToPDF.create(imageURLs: [], outName: "x.pdf"))
        XCTAssertThrowsError(try ImageToPDF.create(imageURLs: [root.appendingPathComponent("missing.jpg")], outName: "x.pdf"))
    }

    func testPictureLayoutOnThePage() {
        let page = ImageToPDF.a4
        let wide = ImageToPDF.fitRect(imageSize: CGSize(width: 2000, height: 1000), page: page)
        XCTAssertEqual(wide.width, page.width, accuracy: 0.01)
        XCTAssertEqual(wide.height, page.width / 2, accuracy: 0.01)
        XCTAssertEqual(wide.midY, page.midY, accuracy: 0.01)
        let tall = ImageToPDF.fitRect(imageSize: CGSize(width: 100, height: 1000), page: page)
        XCTAssertEqual(tall.height, page.height, accuracy: 0.01)
        XCTAssertEqual(tall.midX, page.midX, accuracy: 0.01)
        let big = ImageToPDF.prepared(solid(.gray, CGSize(width: 4000, height: 1000)))
        XCTAssertEqual(big.size.width * big.scale, 2000, accuracy: 1, "large pictures are scaled down to 2000")
        XCTAssertEqual(big.size.height * big.scale, 500, accuracy: 1)
    }

    func testSignatureRasterAndPdfStamp() throws {
        let strokes = [[CGPoint(x: 10, y: 10), CGPoint(x: 150, y: 60)], [CGPoint(x: 5, y: 5)]]
        let image = SignatureRaster.image(strokes: strokes, width: 200, height: 80)
        XCTAssertEqual(image.size, CGSize(width: 200, height: 80))
        let png = SignatureRaster.toPNG(strokes: strokes, width: 200, height: 80)
        XCTAssertEqual(UIImage(data: png)?.size, CGSize(width: 200, height: 80))
        XCTAssertEqual(SignatureRaster.image(strokes: [], width: 0, height: 0).size, CGSize(width: 1, height: 1))

        let url = try textPDF([["Page one text"], ["Page two text"]], name: "contract.pdf")
        let signed = try SignatureStamper.stampFile(pdfURL: url, pageIndex: 1, strokes: strokes, canvas: CGSize(width: 200, height: 80),
                                                    xFrac: 0.3, yFrac: 0.2, widthFrac: 0.38)
        XCTAssertTrue(signed.lastPathComponent.hasPrefix("signed_"))
        XCTAssertTrue(signed.lastPathComponent.hasSuffix(".pdf"))
        let document = try XCTUnwrap(PDFDocument(url: signed))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.annotations.count, 0)
        let annotation = try XCTUnwrap(document.page(at: 1)?.annotations.first, "the signature is on the chosen page")
        XCTAssertEqual(annotation.type, "Ink")
        // 38% of the page wide, its left edge at 30% and its bottom edge at 20% of the page.
        let width: CGFloat = 612 * 0.38
        let expected = CGRect(x: 612 * 0.3, y: 792 * 0.2, width: width, height: width * 80 / 200)
        XCTAssertTrue(expected.insetBy(dx: -12, dy: -12).contains(annotation.bounds), "\(annotation.bounds) is not inside \(expected)")
        XCTAssertGreaterThan(annotation.bounds.width, width * 0.5)
        XCTAssertTrue((document.page(at: 1)?.string ?? "").contains("Page two text"), "the page text is still there")
        XCTAssertThrowsError(try SignatureStamper.stamp(pdf: try Data(contentsOf: url), pageIndex: 0, strokes: [], canvas: CGSize(width: 10, height: 10)))
        // A page number past the end signs the last page.
        let last = try SignatureStamper.stamp(pdf: try Data(contentsOf: url), pageIndex: 99, strokes: strokes, canvas: CGSize(width: 200, height: 80))
        XCTAssertEqual(PDFDocument(data: last)?.page(at: 1)?.annotations.count, 1)
    }

    /// The transparency (0...255) of every pixel, row by row.
    private func alphas(_ image: UIImage) throws -> [UInt8] {
        let cg = try XCTUnwrap(image.cgImage)
        let width: Int = cg.width
        let height: Int = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space, bitmapInfo: info) else { return }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        var out: [UInt8] = []
        out.reserveCapacity(width * height)
        var i = 3
        while i < bytes.count {
            out.append(bytes[i])
            i += 4
        }
        return out
    }

    func testSignatureFromPhotoKeepsOnlyTheInk() throws {
        let sample = SignatureRaster.samplePhoto()
        XCTAssertEqual(sample.size, CGSize(width: 900, height: 600))
        let ink = try XCTUnwrap(SignatureRaster.fromPhoto(sample), "the sample photo has a signature")
        XCTAssertLessThan(ink.size.width, sample.size.width, "cut to the ink")
        XCTAssertLessThan(ink.size.height, sample.size.height, "cut to the ink")
        let values = try alphas(ink)
        let clear: Int = values.filter { $0 == 0 }.count
        let solidInk: Int = values.filter { $0 > 200 }.count
        XCTAssertGreaterThan(clear, values.count / 2, "the paper is transparent")
        XCTAssertGreaterThan(solidInk, 500, "the ink is there")
        // A large photo is scaled down; paper without ink and a dark picture give no signature.
        let small = try XCTUnwrap(SignatureRaster.fromPhoto(sample, maxSide: 300))
        XCTAssertLessThan(small.size.width, 300)
        XCTAssertNil(SignatureRaster.fromPhoto(solid(.white)), "blank paper")
        XCTAssertNil(SignatureRaster.fromPhoto(solid(.black)), "dark all over")
    }

    /// The imported signature must be in the written PDF file, not only on the page in memory.
    func testPhotoSignatureIsStoredInThePdf() throws {
        let png = try XCTUnwrap(SignatureRaster.fromPhoto(SignatureRaster.samplePhoto())?.pngData())
        let url = try textPDF([["Page one text"], ["Page two text"]], name: "photo-contract.pdf")
        let signed = try SignatureStamper.stampPhotoFile(pdfURL: url, pageIndex: 1, png: png, xFrac: 0.3, yFrac: 0.2, widthFrac: 0.38)
        XCTAssertTrue(signed.lastPathComponent.hasPrefix("signed_"))
        let document = try XCTUnwrap(PDFDocument(url: signed))
        XCTAssertEqual(document.pageCount, 2)
        XCTAssertEqual(document.page(at: 0)?.annotations.count, 0)
        let page = try XCTUnwrap(document.page(at: 1))
        XCTAssertEqual(page.annotations.count, 1, "the signature is on the chosen page")
        XCTAssertTrue((page.string ?? "").contains("Page two text"), "the page text is still there")

        // One pixel per point: dark ink where the signature was put. The text of the page is far above it.
        let drawn = try XCTUnwrap(PDFOpen.image(of: page, width: 612).cgImage)
        var dark = 0
        for y in stride(from: 500, to: 634, by: 4) {
            for x in stride(from: 184, to: 416, by: 4) {
                if pixel(drawn, x: x, y: y) < 128 { dark += 1 }
            }
        }
        XCTAssertGreaterThan(dark, 20, "the signature is drawn from the saved file")
        XCTAssertThrowsError(try SignatureStamper.stampPhoto(pdf: try Data(contentsOf: url), pageIndex: 0, png: Data()))
    }

    // MARK: New documents

    @MainActor
    func testNewDocumentsAreBlankAndCanBeEdited() throws {
        let store = RecentFilesStore(defaults: TestSupport.defaults())

        let docx = try NewDocument.create(.word)
        XCTAssertEqual(docx.lastPathComponent, "New document.docx")
        XCTAssertEqual(try NewDocument.create(.word).lastPathComponent, "New document (1).docx", "an existing file is not replaced")
        let word = EditorViewModel(recents: store)
        word.load(docx)
        XCTAssertEqual(word.paras.count, 1)
        var first = try XCTUnwrap(word.paras.first)
        XCTAssertEqual(first.text, "")
        first.text = "Hello"
        word.edit(first)
        word.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(try DocxEditor().load(url: docx).first?.text, "Hello")

        let xlsx = try NewDocument.create(.excel)
        let sheet = XlsxEditorViewModel(recents: store)
        sheet.load(url: xlsx, name: xlsx.lastPathComponent)
        let blank = try XCTUnwrap(sheet.workbook?.sheets.first)
        XCTAssertEqual(blank.rows.count, 0)
        let shown = blank.padded(rows: 30, cols: 8)
        XCTAssertEqual(shown.rows.count, 30, "an empty sheet still has cells to type in")
        XCTAssertEqual(shown.maxCols, 8)
        sheet.editCell(sheet: 0, row: 2, col: 1, value: "12")
        sheet.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(try XlsxReader.read(try Data(contentsOf: xlsx)).sheets[0].rows[2][1].value, "12")

        let pptx = try NewDocument.create(.slides)
        let deck = PptxEditorViewModel(recents: store)
        deck.load(url: pptx, name: pptx.lastPathComponent)
        XCTAssertEqual(deck.items.count, 2, "a title and a text box")
        var body = deck.items[1]
        body.text = "First point"
        deck.edit(body)
        var heading = deck.items[0]
        heading.text = "My deck"
        deck.edit(heading)
        deck.save(isSubscribed: true, asCopy: false)
        let slides = try PptxReader.read(try Data(contentsOf: pptx)).slides
        XCTAssertEqual(slides.count, 1)
        XCTAssertEqual(slides[0].title, "My deck")
        XCTAssertEqual(slides[0].body, ["First point"])
    }

    // MARK: Scanner images

    func testScanFiltersAndCrop() throws {
        let page = ScanEngine.samplePage(1)
        XCTAssertEqual(page.size, CGSize(width: 900, height: 1200))
        XCTAssertTrue(ScanEngine.applyFilter(page, .original) === page)
        for filter in [ScanEngine.Filter.grayscale, .bw, .auto] {
            let out = ScanEngine.applyFilter(page, filter)
            XCTAssertEqual(out.size.width * out.scale, 900, accuracy: 1, filter.rawValue)
            XCTAssertEqual(out.size.height * out.scale, 1200, accuracy: 1, filter.rawValue)
        }
        // Black and white leaves only black and white pixels: the dark desk becomes black, the paper white.
        let bw = try XCTUnwrap(ScanEngine.applyFilter(page, .bw).cgImage)
        XCTAssertEqual(pixel(bw, x: 10, y: 10), 0)
        XCTAssertEqual(pixel(bw, x: 450, y: 900), 255)
        let gray = try XCTUnwrap(ScanEngine.applyFilter(solid(.red, CGSize(width: 20, height: 20)), .grayscale).cgImage)
        XCTAssertEqual(Double(pixel(gray, x: 5, y: 5)), 0.213 * 255, accuracy: 3)

        let cropped = ScanEngine.cropQuad(page, tl: CGPoint(x: 80, y: 100), tr: CGPoint(x: 820, y: 100),
                                          br: CGPoint(x: 820, y: 1100), bl: CGPoint(x: 80, y: 1100), outW: 740, outH: 1000)
        XCTAssertEqual(cropped.size.width * cropped.scale, 740, accuracy: 1)
        XCTAssertEqual(cropped.size.height * cropped.scale, 1000, accuracy: 1)
        let corner = try XCTUnwrap(cropped.cgImage)
        XCTAssertGreaterThan(pixel(corner, x: 20, y: 20), 200, "the crop holds the paper, not the desk")

        let small = ScanEngine.normalized(solid(.white, CGSize(width: 3000, height: 1500)), maxDimension: 2000)
        XCTAssertEqual(small.size, CGSize(width: 2000, height: 1000))
        let saved = try XCTUnwrap(ScanEngine.saveJPEG(page))
        XCTAssertNotNil(UIImage(contentsOfFile: saved.path))
        XCTAssertEqual(ScanEngine.Filter.bw.label, "B&W")
    }

    /// The red value (0...255) of one pixel.
    private func pixel(_ image: CGImage, x: Int, y: Int) -> Int {
        var bytes = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.noneSkipLast.rawValue
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: space, bitmapInfo: info) else { return }
            // Draw the image so that the wanted pixel lands on the one pixel of the context.
            context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        return Int(bytes[0])
    }

    func testTextRecognitionDoesNotFail() async {
        let text = await ScanEngine.ocr(ScanEngine.samplePage(3))
        // The simulator's recogniser may read nothing; what it reads must come from the page.
        if !text.isEmpty {
            XCTAssertTrue(TestSupport.plain(text).contains("workshop") || TestSupport.plain(text).contains("shelf"), text)
        }
    }

    // MARK: Opening files

    func testLoaderPicksTheReaderByKind() throws {
        let pdf = try textPDF([["One"], ["Two"]], name: "a.pdf")
        let docx = try TestSupport.write(DocxBuilder.build([DocxBuilder.text("Hello Word")]), "b.docx", in: root)
        let xlsx = try TestSupport.write(budgetXlsx(), "c.xlsx", in: root)
        let pptx = try TestSupport.write(deck(), "d.pptx", in: root)
        let txt = try TestSupport.write(Data("Line\n\nMore".utf8), "e.txt", in: root)
        let csv = try TestSupport.write(Data("a,b\n1,2".utf8), "f.csv", in: root)

        let loadedPDF = try DocumentLoader.load(pdf)
        XCTAssertEqual(loadedPDF.format, .pdf)
        XCTAssertEqual(loadedPDF.pageCount, 2)
        if case .pdf = loadedPDF.document {} else { XCTFail("pdf") }
        if case .content(let content) = try DocumentLoader.load(docx).document { XCTAssertEqual(content.blocks.count, 1) } else { XCTFail("docx") }
        let loadedXlsx = try DocumentLoader.load(xlsx)
        XCTAssertEqual(loadedXlsx.pageCount, 2)
        if case .workbook = loadedXlsx.document {} else { XCTFail("xlsx") }
        if case .slides(let slides) = try DocumentLoader.load(pptx).document { XCTAssertEqual(slides.slides.count, 2) } else { XCTFail("pptx") }
        if case .content(let content) = try DocumentLoader.load(txt).document { XCTAssertEqual(content.blocks.count, 2) } else { XCTFail("txt") }
        XCTAssertEqual(try DocumentLoader.load(csv).format, .txt)

        // Old binary Office files are recognised by their first bytes.
        let ole = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1] + [UInt8](repeating: 0, count: 600))
        XCTAssertTrue(DocumentLoader.isLegacyOffice(ole))
        XCTAssertFalse(DocumentLoader.isLegacyOffice(budgetXlsx()))
        for name in ["old.doc", "old.xls", "old.ppt"] {
            let url = try TestSupport.write(ole, name, in: root)
            if case .legacy = try DocumentLoader.load(url).document {} else { XCTFail(name) }
        }

        // Kinds the app does not claim, and damaged files, are errors with a message.
        for name in ["letter.rtf", "page.html", "settings.json", "photo.jpg"] {
            let url = try TestSupport.write(Data("x".utf8), name, in: root)
            XCTAssertThrowsError(try DocumentLoader.load(url), name) { error in
                XCTAssertEqual(error.localizedDescription, "No renderer for UNKNOWN yet")
            }
        }
        let broken = try TestSupport.write(Data("this is not a zip".utf8), "broken.docx", in: root)
        XCTAssertThrowsError(try DocumentLoader.load(broken))
        XCTAssertThrowsError(try DocumentLoader.load(root.appendingPathComponent("missing.pdf")))
    }

    @MainActor
    func testDocumentViewModelOpensSearchesAndBookmarks() async throws {
        let defaults = TestSupport.defaults()
        let store = RecentFilesStore(defaults: defaults)
        let vm = DocumentViewModel(recents: store, bookmarks: BookmarkStore(defaults: defaults))
        let pdf = try textPDF([["Invoice page"], ["Contract page"], ["Last page"]], name: "three.pdf")
        await vm.open(pdf)
        guard case .ready(let doc) = vm.state else { return XCTFail("the PDF did not open: \(vm.state)") }
        XCTAssertEqual(doc.pageCount, 3)
        XCTAssertEqual(doc.displayName, "three.pdf")
        XCTAssertNotNil(vm.pdfDocument)
        XCTAssertEqual(store.all().first?.name, "three.pdf", "an opened file is recorded")

        vm.searchPdf("contract")
        XCTAssertEqual(vm.searchResults.map { $0.page }, [1])
        vm.clearSearch()
        XCTAssertTrue(vm.searchResults.isEmpty)
        vm.toggleBookmark(2)
        XCTAssertEqual(vm.bookmarks, [2])

        let docx = try TestSupport.write(DocxBuilder.build([DocxBuilder.text("Hello Word")]), "b.docx", in: AppPaths.openedDir)
        await vm.open(docx)
        guard case .readyContent(_, let content) = vm.state else { return XCTFail("the Word file did not open") }
        XCTAssertEqual(content.blocks.count, 1)
        XCTAssertNil(vm.pdfDocument)
        XCTAssertEqual(vm.bookmarks, [])

        await vm.open(pdf)
        XCTAssertEqual(vm.bookmarks, [2], "bookmarks come back with the document")
        XCTAssertEqual(store.all().map { $0.name }, ["three.pdf", "b.docx"])

        let unknown = try TestSupport.write(Data("x".utf8), "letter.rtf", in: AppPaths.openedDir)
        await vm.open(unknown)
        XCTAssertEqual(vm.state, .error("No renderer for UNKNOWN yet"))
        XCTAssertEqual(store.all().count, 2, "a file that did not open is not recorded")

        let plain = try XCTUnwrap(PDFDocument(url: pdf))
        let locked = AppPaths.openedDir.appendingPathComponent("locked.pdf")
        XCTAssertTrue(plain.write(to: locked, withOptions: [.userPasswordOption: "a", .ownerPasswordOption: "b"]))
        await vm.open(locked)
        XCTAssertEqual(vm.state, .error("This PDF is locked with a password."))
    }

    // MARK: Conversions on the device

    @MainActor
    func testPdfToWordKeepsTheText() async throws {
        let pdf = try textPDF([["Project proposal", "Our vision is simple."], ["Second page", "Signed by both parties."]], name: "Proposal.pdf")
        let result = await ConversionEngine.convert(url: pdf, displayName: "Proposal.pdf", target: .docx)
        guard case .success(let file) = result else { return XCTFail("PDF → Word failed: \(result)") }
        XCTAssertEqual(file.lastPathComponent, "Proposal.docx")
        let text = TestSupport.plain(DocxReader.plainText(try DocxReader.read(try Data(contentsOf: file))))
        XCTAssertTrue(text.contains("projectproposal"), text)
        XCTAssertTrue(text.contains("signedbybothparties"), text)
        // The result opens in the editor as well.
        XCTAssertFalse(try DocxEditor().load(url: file).isEmpty)

        let missing = await ConversionEngine.convert(url: root.appendingPathComponent("none.pdf"), displayName: "none.pdf", target: .docx)
        guard case .failure(let message) = missing else { return XCTFail("a missing file must fail") }
        XCTAssertFalse(message.isEmpty)
    }

    func testPdfTextBecomesParagraphs() {
        let text = "First line of a para-\ngraph that goes on\nand ends here.\n\nA heading\nNext para: done"
        XCTAssertEqual(ConversionEngine.paragraphs(from: text),
                       ["First line of a paragraph that goes on and ends here.", "A heading Next para: done"])
        XCTAssertEqual(ConversionEngine.paragraphs(from: " \n \n"), [])
        XCTAssertEqual(OfficePDFConverter.sliceCount(contentHeight: 792, sliceHeight: 792), 1)
        XCTAssertEqual(OfficePDFConverter.sliceCount(contentHeight: 800, sliceHeight: 792), 1, "a sliver does not make a page")
        XCTAssertEqual(OfficePDFConverter.sliceCount(contentHeight: 1700, sliceHeight: 792), 3)
        XCTAssertEqual(OfficePDFConverter.sliceCount(contentHeight: 0, sliceHeight: 792), 1)
    }

    @MainActor
    func testOfficeFilesConvertToPdfOnTheDevice() async throws {
        let docx = try TestSupport.write(SampleFiles.marketingDocx(), "Marketing Plan 2026.docx", in: AppPaths.openedDir)
        let xlsx = try TestSupport.write(SampleFiles.budgetXlsx(), "Monthly Budget.xlsx", in: AppPaths.openedDir)
        let pptx = try TestSupport.write(SampleFiles.pitchDeck(), "Pitch Deck.pptx", in: AppPaths.openedDir)
        for (url, word, pages) in [(docx, "marketing", 0), (xlsx, "groceries", 0), (pptx, "pitch", 3)] {
            let name = url.lastPathComponent
            let result = await ConversionEngine.convert(url: url, displayName: name, target: .pdf)
            guard case .success(let file) = result else { XCTFail("\(name) → PDF failed: \(result)"); continue }
            XCTAssertEqual(file.lastPathComponent, PDFTools.baseName(name) + ".pdf")
            let document = try XCTUnwrap(PDFDocument(url: file), name)
            XCTAssertGreaterThan(document.pageCount, 0, name)
            if pages > 0 { XCTAssertEqual(document.pageCount, pages, "\(name): one page per slide") }
            XCTAssertTrue(TestSupport.plain(document.string ?? "").contains(word), "\(name): text of the PDF")
        }
    }

    @MainActor
    func testConversionAndPresentationViewModels() async throws {
        let pdf = try textPDF([["Agreement", "Both parties agree."]], name: "Agreement.pdf")
        let conversion = ConversionViewModel()
        XCTAssertEqual(conversion.state, .idle)
        await conversion.run(url: pdf, displayName: "Agreement.pdf", target: .docx)
        guard case .done(let file, let target) = conversion.state else { return XCTFail("\(conversion.state)") }
        XCTAssertEqual(target, .docx)
        XCTAssertEqual(file.lastPathComponent, "Agreement.docx")
        conversion.reset()
        XCTAssertEqual(conversion.state, .idle)
        await conversion.run(url: root.appendingPathComponent("gone.pdf"), displayName: "gone.pdf", target: .docx)
        if case .failed = conversion.state {} else { XCTFail("a missing file must fail") }

        let pptx = try TestSupport.write(SampleFiles.pitchDeck(), "Pitch Deck.pptx", in: AppPaths.openedDir)
        let show = PresentationViewModel()
        XCTAssertEqual(show.state, .converting)
        await show.present(url: pptx, name: "Pitch Deck.pptx")
        XCTAssertEqual(show.state, .ready(3), "one picture per slide")
        let first = try XCTUnwrap(show.page(0, width: 600))
        XCTAssertGreaterThan(first.size.width, first.size.height, "slides are landscape")
        XCTAssertNil(show.page(7, width: 600))
        show.reset()
        XCTAssertEqual(show.state, .converting)
    }

    @MainActor
    func testScannerViewModelExports() async throws {
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        let vm = ScannerViewModel(recents: store)
        vm.saveAsPdf("Scan 1")
        XCTAssertEqual(vm.lastMessage, "No pages to save")
        vm.startSession()
        let one = try XCTUnwrap(ScanEngine.saveJPEG(ScanEngine.samplePage(1)))
        let two = try XCTUnwrap(ScanEngine.saveJPEG(ScanEngine.samplePage(2)))
        vm.onCaptured(one)
        XCTAssertEqual(vm.pendingCapture, one)
        vm.addCroppedPage(one)
        XCTAssertNil(vm.pendingCapture)
        vm.addCroppedPage(two)
        vm.moveDown(0)
        XCTAssertEqual(vm.pages, [two, one])
        vm.moveUp(1)
        XCTAssertEqual(vm.pages, [one, two])
        vm.moveUp(0)
        XCTAssertEqual(vm.pages, [one, two], "the first page cannot move up")

        vm.saveAsPdf("Scan 1")
        XCTAssertEqual(vm.lastMessage, "Saved to Downloads: Scan 1.pdf")
        let pdf = AppPaths.downloadsDir.appendingPathComponent("Scan 1.pdf")
        XCTAssertEqual(PDFDocument(url: pdf)?.pageCount, 2)
        XCTAssertEqual(store.all().first?.name, "Scan 1.pdf")

        let savedWord = await vm.saveAsWord("Scan 1")
        let word = try XCTUnwrap(savedWord)
        XCTAssertEqual(word.lastPathComponent, "Scan 1.docx")
        XCTAssertEqual(vm.lastMessage, "Saved to Downloads (OCR is approximate)")
        XCTAssertFalse(try DocxEditor().load(url: word).isEmpty, "the Word file opens in the editor")
        XCTAssertFalse(vm.busy)

        let shared = try XCTUnwrap(vm.pdfForShare("Scan 1"))
        XCTAssertEqual(shared.lastPathComponent, "Scan_1.pdf")
        vm.removePage(one)
        XCTAssertEqual(vm.pages, [two])
        vm.startSession()
        XCTAssertTrue(vm.pages.isEmpty)
        XCTAssertNil(vm.pdfForShare("x"))
    }

    // MARK: Sample files

    @MainActor
    func testSampleFilesAreRealDocuments() throws {
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        SampleFiles.install(recents: store)
        let recents = store.all()
        XCTAssertEqual(recents.map { $0.name }, SampleData.sampleFiles.map { $0.name }, "the sample list in its order")
        XCTAssertEqual(Set(FileStore.scan().map { $0.name }), Set(SampleData.sampleFiles.map { $0.name }))
        for file in recents {
            let loaded = try DocumentLoader.load(file.url)
            switch loaded.document {
            case .pdf(let document): XCTAssertGreaterThan(document.pageCount, 0, file.name)
            case .content(let content): XCTAssertFalse(content.blocks.isEmpty, file.name)
            case .workbook(let workbook): XCTAssertFalse(workbook.sheets.isEmpty, file.name)
            case .slides(let slides): XCTAssertEqual(slides.slides.count, 3, file.name)
            case .legacy: XCTFail(file.name)
            }
        }
        let welcome = try DocxReader.read(SampleFiles.welcomeDocx())
        XCTAssertEqual(welcome.blocks.first, .paragraph(text: SampleData.welcomeDocTitle, level: 1, bold: true, italic: false))
        XCTAssertEqual(welcome.blocks.count, 5)
        let budget = try XlsxReader.read(SampleFiles.budgetXlsx()).sheets[0]
        XCTAssertEqual(budget.rows[0].map { $0.value }, SampleData.sampleSheetHeader)
        XCTAssertEqual(budget.rows[1].map { $0.value }, ["Rent", "1", "1200", "1200"])
        XCTAssertEqual(budget.rows[1][3].formula, "=B2*C2")
        XCTAssertEqual(budget.rows[5][3].value, "1600")
        XCTAssertEqual(try PDFOpen.document(SampleFiles.proposalPDF()).pageCount, 3)
        XCTAssertEqual(try XlsxReader.read(SampleFiles.salesXlsx()).sheets.map { $0.name }, ["Sales", "Regions"])
    }
}
