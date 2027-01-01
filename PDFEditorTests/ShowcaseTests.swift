import PDFKit
import UIKit
import XCTest
@testable import PDFEditor

/// Runs every feature once on the sample PDFs and keeps the files it makes (test attachments), to look at
/// what a user really gets. Pictures are drawn from the saved file after opening it again.
final class ShowcaseTests: XCTestCase {

    private func keep(_ data: Data, _ name: String, _ type: String) {
        let file = XCTAttachment(data: data, uniformTypeIdentifier: type)
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }

    /// Saves, opens again, and keeps the file and a picture of each page.
    @discardableResult
    private func keepPDF(_ data: Data?, _ name: String, password: String? = nil) throws -> PDFDocument {
        let data = try XCTUnwrap(data, name)
        let opened = try XCTUnwrap(PDFDocument(data: data), name)
        if let password { XCTAssertTrue(opened.unlock(withPassword: password)) }
        XCTAssertGreaterThan(opened.pageCount, 0, name)
        keep(data, name, "com.adobe.pdf")
        for (index, picture) in Converters.pictures(of: opened, scale: 1.5).enumerated() where index < 4 {
            keep(picture, "\(name)-p\(index + 1)", "public.jpeg")
        }
        return opened
    }

    private func contract() throws -> PDFDocument { try XCTUnwrap(PDFDocument(data: SampleDocuments.contract().data)) }
    private func invoice() throws -> PDFDocument { try XCTUnwrap(PDFDocument(data: SampleDocuments.invoice().data)) }

    private func find(_ words: String, in doc: PDFDocument) throws -> PDFSelection {
        try XCTUnwrap(doc.findString(words, withOptions: []).first, words)
    }

    /// A made-up phone photo of a paper receipt on a grainy table.
    private func receiptPhoto() -> UIImage {
        let size = CGSize(width: 1500, height: 2000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(red: 0.45, green: 0.32, blue: 0.22, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            var seed: UInt32 = 7
            func next() -> CGFloat { seed = seed &* 1_664_525 &+ 1_013_904_223; return CGFloat(seed >> 16) / 65_535 }
            for _ in 0..<40_000 {
                UIColor(white: next(), alpha: 0.10).setFill()
                ctx.fill(CGRect(x: next() * size.width, y: next() * size.height, width: 4 + next() * 60, height: 3))
            }
            ctx.cgContext.translateBy(x: 250, y: 200)
            ctx.cgContext.rotate(by: 0.03)
            UIColor(white: 0.97, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1000, height: 1550))
            let rows = ["CORNER CAFE", "14 Lake Road", "", "2 x Flat white      $9.00", "1 x Banana bread    $4.50",
                        "1 x Orange juice    $5.00", "", "Total              $18.50", "Paid by card", "", "Thank you!"]
            for (index, row) in rows.enumerated() {
                (row as NSString).draw(at: CGPoint(x: 90, y: 110 + CGFloat(index) * 120), withAttributes: [
                    .font: UIFont.monospacedSystemFont(ofSize: index == 0 ? 72 : 50, weight: index == 0 ? .bold : .regular),
                    .foregroundColor: UIColor(white: 0.12, alpha: 1),
                ])
            }
        }
    }

    func testOriginals() throws {
        try keepPDF(SampleDocuments.contract().data, "00-agreement")
        try keepPDF(SampleDocuments.invoice().data, "00-invoice")
        try keepPDF(SampleDocuments.printedForm().data, "00-form")
    }

    func testEditText() throws {
        let doc = try invoice()
        func change(_ old: String, to new: String, color: UIColor?, bold: Bool?) throws {
            let found = try find(old, in: doc)
            let page = try XCTUnwrap(found.pages.first)
            let box = found.bounds(for: page)
            let block = try XCTUnwrap(TextEditing.block(at: CGPoint(x: box.midX, y: box.midY), on: page))
            let text = NSMutableAttributedString(attributedString: block.text)
            text.mutableString.replaceOccurrences(of: old, with: new, options: [], range: NSRange(location: 0, length: text.length))
            XCTAssertTrue(text.string.contains(new), text.string)
            let all = NSRange(location: 0, length: text.length)
            if let color { text.addAttribute(.foregroundColor, value: color, range: all) }
            if let bold, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
                text.addAttribute(.font, value: TextEditing.with(font, bold: bold, italic: false), range: all)
            }
            TextEditing.replace(block, with: text, on: page, paper: Annotations.paperColor(near: block.bounds, on: page))
        }
        try change("88 Market Street, Portland, OR", to: "12 Harbor Lane, Seattle, WA", color: nil, bold: nil)
        try change("Thank you for your business.", to: "Please pay on time.", color: .systemBlue, bold: true)
        try keepPDF(doc.dataRepresentation(), "01-edit-text")
    }

    func testMarksShapesTextAndNote() throws {
        let doc = try contract()
        let page = try XCTUnwrap(doc.page(at: 0))
        for (words, tool) in [("delivered within six weeks", EditTool.highlight), ("two rounds of revisions", .underline),
                              ("paid 50% on signing", .strikeout)] {
            let type = try XCTUnwrap(Annotations.markupSubtype(for: tool))
            XCTAssertFalse(Annotations.markup(try find(words, in: doc), subtype: type, color: Annotations.markupColor(for: tool)).isEmpty)
        }
        let wave = (0...60).map { CGPoint(x: 330 + CGFloat($0) * 3, y: 250 + 14 * sin(CGFloat($0) / 4)) }
        XCTAssertNotNil(Annotations.addInk(points: wave, to: page, color: .systemPurple, width: 3))
        Annotations.addShape(.rectangle, from: CGPoint(x: 60, y: 210), to: CGPoint(x: 160, y: 270), on: page, color: .systemRed, width: 3)
        Annotations.addShape(.oval, from: CGPoint(x: 190, y: 210), to: CGPoint(x: 290, y: 270), on: page, color: .systemGreen, width: 3)
        Annotations.addShape(.arrow, from: CGPoint(x: 80, y: 130), to: CGPoint(x: 220, y: 180), on: page, color: .systemBlue, width: 3)
        XCTAssertNotNil(Annotations.addTextBox("Approved by Jordan", at: CGPoint(x: 260, y: 170), on: page, color: .systemRed, fontSize: 18, bold: true))
        XCTAssertNotNil(Annotations.addNote("Ask about the start date", at: CGPoint(x: 540, y: 350), on: page))
        try keepPDF(doc.dataRepresentation(), "02-marks")
    }

    func testSignatures() throws {
        let drawn = SavedSignature.sample
        let doc = try contract()
        XCTAssertNotNil(Annotations.addSignature(drawn, to: try XCTUnwrap(doc.page(at: 1)), in: CGRect(x: 66, y: 552, width: 210, height: 72)))
        try keepPDF(doc.dataRepresentation(), "03-sign-finger")

        // The same strokes with a pen on paper, as a photo.
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 900, height: 420), format: format).image { ctx in
            UIColor(red: 0.90, green: 0.88, blue: 0.84, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 900, height: 420))
            UIColor(red: 0.10, green: 0.14, blue: 0.45, alpha: 1).setStroke()
            for stroke in drawn.strokes {
                let path = UIBezierPath()
                path.lineWidth = 7
                path.lineCapStyle = .round
                for (index, point) in stroke.enumerated() {
                    let place = CGPoint(x: 90 + point.x * 2.4, y: 80 + point.y * 2.4)
                    if index == 0 { path.move(to: place) } else { path.addLine(to: place) }
                }
                path.stroke()
            }
        }
        let jpeg = try XCTUnwrap(photo.jpegData(compressionQuality: 0.8))
        keep(jpeg, "04-signature-photo", "public.jpeg")
        let read = try XCTUnwrap(SignatureImport.signature(fromImageData: jpeg))
        let other = try contract()
        XCTAssertNotNil(Annotations.addSignature(read, to: try XCTUnwrap(other.page(at: 1)), in: CGRect(x: 66, y: 552, width: 210, height: 72)))
        try keepPDF(other.dataRepresentation(), "04-sign-photo")
    }

    func testForms() async throws {
        let me = MyDetails(firstName: "Jordan", lastName: "Lee", email: "jordan@example.com", phone: "555 0100",
                           street: "12 Oak Road", city: "Springfield", state: "IL", zip: "62701", country: "USA",
                           birthDate: "04/12/1990", company: "Lee Design")
        let doc = try contract()
        for field in FormFields.all(in: doc) {
            if field.isCheckbox {
                field.annotation.buttonWidgetState = .onState
            } else {
                // Auto Fill knows the name; what is not in the saved details, such as a start date, the user types.
                let known = AutoFill.value(forField: field.name, details: me)
                XCTAssertEqual(known, field.name == "client_name" ? "Jordan Lee" : nil)
                field.annotation.widgetStringValue = known ?? "01/15/2027"
            }
        }
        try keepPDF(doc.dataRepresentation(), "05-fill-form")

        let printed = try XCTUnwrap(PDFDocument(data: SampleDocuments.printedForm().data))
        var answers: [(blank: FormBlank, text: String)] = []
        for blank in await SmartFill.blanks(in: printed) {
            if let value = AutoFill.value(forField: blank.label, details: me) { answers.append((blank: blank, text: value)) }
        }
        XCTAssertEqual(SmartFill.write(answers, into: printed), 9)
        try keepPDF(printed.dataRepresentation(), "06-fill-printed")
    }

    func testPagesMergeSplit() throws {
        let doc = try contract()
        PDFOps.rotate(doc, page: 1)
        PDFOps.insertBlank(doc, after: 1)
        PDFOps.move(doc, from: 1, to: 0)
        XCTAssertEqual(try keepPDF(doc.dataRepresentation(), "07-pages").pageCount, 3)
        XCTAssertEqual(try keepPDF(PDFOps.merge([try contract(), try invoice()]).dataRepresentation(), "08-merge").pageCount, 3)
        XCTAssertEqual(try keepPDF(PDFOps.extract(try contract(), pages: [1]).dataRepresentation(), "09-extract").pageCount, 1)
        let (first, second) = PDFOps.split(try contract(), after: 1)
        XCTAssertEqual(try keepPDF(first.dataRepresentation(), "10-split-a").pageCount, 1)
        XCTAssertEqual(try keepPDF(second.dataRepresentation(), "10-split-b").pageCount, 1)
    }

    func testPasswordAndWatermark() throws {
        let locked = try XCTUnwrap(PDFOps.data(of: try invoice(), password: "maple42"))
        let closed = try XCTUnwrap(PDFDocument(data: locked))
        XCTAssertTrue(closed.isLocked)
        XCTAssertFalse(closed.unlock(withPassword: "wrong"))
        try keepPDF(locked, "11-password", password: "maple42")
        let doc = try invoice()
        PDFOps.addWatermark("Confidential", to: doc)
        try keepPDF(doc.dataRepresentation(), "12-watermark")
    }

    func testPhotosAndCompress() throws {
        let photo = receiptPhoto()
        keep(try XCTUnwrap(photo.jpegData(compressionQuality: 0.9)), "13-photo", "public.jpeg")
        let made = try XCTUnwrap(Converters.pdf(fromPictures: [photo]))
        let doc = try keepPDF(made, "13-photo-to-pdf")
        for quality in PDFOps.Quality.allCases {
            let small = PDFOps.compressed(doc, quality: quality)
            XCTAssertLessThan(small.count, made.count, quality.rawValue)
            try keepPDF(small, "14-compress-\(quality.rawValue.lowercased())")
        }
    }

    func testPDFToOthers() throws {
        let doc = try invoice()
        keep(try XCTUnwrap(Converters.wordFile(from: doc)), "15-pdf-to-word", "org.openxmlformats.wordprocessingml.document")
        let text = Converters.text(of: doc)
        XCTAssertTrue(text.contains("Harbor & Pine Bakery"))
        keep(Data(text.utf8), "16-pdf-to-text", "public.plain-text")
        let pictures = Converters.pictures(of: doc)
        XCTAssertEqual(pictures.count, 1)
        keep(try XCTUnwrap(pictures.first), "17-pdf-to-jpg", "public.jpeg")
        let backup = Converters.zip([(name: "Invoice.pdf", data: SampleDocuments.invoice().data), (name: "Agreement.pdf", data: SampleDocuments.contract().data)])
        XCTAssertEqual(try XCTUnwrap(Converters.unzipStored(backup)).map(\.name), ["Invoice.pdf", "Agreement.pdf"])
        keep(backup, "18-backup", "public.zip-archive")
    }

    @MainActor
    func testOthersToPDF() async throws {
        for (file, name) in [("Healthy lifestyle.docx", "19-word-to-pdf"), ("Workshop budget.xlsx", "20-excel-to-pdf"),
                             ("Workshop plan.pptx", "21-powerpoint-to-pdf")] {
            _ = try RealDocs.manifest() // skipped where the documents are not there
            let data = await Converters.pdf(fromDocument: try RealDocs.url(file))
            try keepPDF(data, name)
        }
    }
}
