import XCTest
import PDFKit
import UIKit
@testable import PDFConverter

/// Every way into and out of a PDF, with ordinary files of each kind: Excel, PowerPoint, old Office files,
/// text, CSV, RTF, a web page, and photos in the usual picture formats. The files are added on CI only.
final class SampleFileTests: XCTestCase {
    private static let pictures = ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png",
                                   "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"]

    private func pictures() throws -> [UIImage] {
        _ = try RealDocs.manifest()
        return try Self.pictures.map { name in
            try XCTUnwrap(UIImage(contentsOfFile: try RealDocs.url(name).path), "\(name) can't be opened as a picture")
        }
    }

    /// Documents to PDF: each kind of file, and a phrase that must be readable in the PDF.
    @MainActor
    func testEveryKindOfDocumentBecomesAPDF() async throws {
        _ = try RealDocs.manifest()
        let files: [(String, String)] = [
            ("Workshop log.txt", "morning market"), ("Windows note.txt", "saved by notepad"),
            ("Price list.csv", "oak shelf"), ("Semicolon list.csv", "town 3"), ("Reading notes.md", "chapter one"),
            ("Settings.json", "spring"), ("Open letter.rtf", "an open letter"), ("Garden page.html", "community garden"),
            ("Workshop budget.xlsx", "oak shelf"), ("Old budget.xls", "oak shelf"),
            ("Workshop plan.pptx", "workshop plan"), ("Old plan.ppt", "workshop plan"),
            ("Old letter.doc", "old word format"),
        ]
        for (name, phrase) in files {
            do {
                let data = try await ConvertEngine.fileToPDF(try RealDocs.url(name), paper: PageSize.a4Size)
                let pdf = try XCTUnwrap(PDFDocument(data: data), name)
                XCTAssertGreaterThan(pdf.pageCount, 0, name)
                XCTAssertEqual(RealDocs.missing([RealDocs.plain(phrase)], in: pdf.string ?? ""), [], "\(name): text of the PDF")
                keep(data, "pdf " + (name as NSString).deletingPathExtension + " " + (name as NSString).pathExtension + ".pdf")
                print("SAMPLE: \(name) | \(pdf.pageCount) PDF pages, \(data.count / 1024) KB")
            } catch {
                XCTFail("\(name): \(error)")
            }
        }
    }

    /// Photos to PDF with every page size, then that PDF through every tool.
    func testPhotosOfEveryFormatBecomeAPDFAndBack() async throws {
        let images = try pictures().map { ConvertEngine.prepared($0) }
        for size in PageSize.allCases {
            let data = ConvertEngine.imagesToPDF(images, pageSize: size, margin: 12, watermark: false)
            let pdf = try XCTUnwrap(PDFDocument(data: data), size.rawValue)
            XCTAssertEqual(pdf.pageCount, images.count, size.rawValue)
            for (i, image) in images.enumerated() {
                let box = try XCTUnwrap(pdf.page(at: i)).bounds(for: .mediaBox).size
                if let fixed = size.fixedSize {
                    // A wide photo may turn the page on its side.
                    XCTAssertEqual(min(box.width, box.height), min(fixed.width, fixed.height), accuracy: 1, "\(size.rawValue) page \(i + 1)")
                } else {
                    XCTAssertEqual(box.width / box.height, image.size.width / image.size.height, accuracy: 0.05, "fit page \(i + 1)")
                }
            }
            if size == .a4 { keep(data, "pdf from 8 pictures.pdf") }
        }

        let folder = try RealDocs.folder()
        let url = folder.appendingPathComponent("Pictures.pdf")
        try ConvertEngine.imagesToPDF(images, pageSize: .a4, margin: 12, watermark: true).write(to: url)
        for format in ImageFormat.allCases {
            let back = try ConvertEngine.pdfToImageFiles(url: url, dpi: 72, format: format)
            XCTAssertEqual(back.count, images.count, "\(format)")
            for file in back { XCTAssertNotNil(UIImage(contentsOfFile: file.path), file.lastPathComponent) }
        }
        XCTAssertFalse(try ConvertEngine.longImageFiles(url: url).isEmpty, "long picture")
        for quality in CompressQuality.allCases {
            XCTAssertEqual(ConvertEngine.pageCount(data: try ConvertEngine.compress(url: url, quality: quality)), images.count, "\(quality)")
        }
        XCTAssertEqual(ConvertEngine.pageCount(data: try ConvertEngine.merge(urls: [url, url])), images.count * 2)
        // Pictures hold no letters: the result must say so instead of failing.
        let text = try await ConvertEngine.extractText(url: url, ocr: false)
        XCTAssertEqual(text.pages.count, images.count)
    }

    /// Typed text to PDF, and the PDF made from an Excel file back to text and Word.
    @MainActor
    func testTextToPDFAndOfficePDFBackToText() async throws {
        _ = try RealDocs.manifest()
        let body = (1...400).map { "Line \($0) of a long typed note about the workshop." }.joined(separator: "\n")
        let typed = ConvertEngine.textToPDF(ConvertEngine.note(title: "Typed note", body: body, fontSize: 12), paper: PageSize.letterSize)
        let typedPDF = try XCTUnwrap(PDFDocument(data: typed))
        XCTAssertGreaterThan(typedPDF.pageCount, 5)
        XCTAssertEqual(RealDocs.missing(["typednote", "line1ofalong", "line400ofalong"], in: typedPDF.string ?? ""), [])

        let folder = try RealDocs.folder()
        let url = folder.appendingPathComponent("Budget.pdf")
        try await ConvertEngine.fileToPDF(try RealDocs.url("Workshop budget.xlsx"), paper: PageSize.a4Size).write(to: url)
        let result = try await ConvertEngine.extractText(url: url, ocr: true)
        XCTAssertEqual(RealDocs.missing(["oakshelf", "stepladder", "grandtotal"], in: result.joined), [], "text of the Excel PDF")
        let docx = DocxWriter.document(pages: result.pages.map(DocxWriter.paragraphs(from:)))
        XCTAssertGreaterThan(docx.count, 500)
        keep(docx, "word from Excel PDF.docx")
    }
}
