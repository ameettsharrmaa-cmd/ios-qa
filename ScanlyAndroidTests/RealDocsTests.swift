import XCTest
import PDFKit
import UIKit
@testable import ScanlyAndroid

/// Real files, added to the test bundle on CI only (`ScanlyAndroidTests/RealDocs`): pictures in the usual formats
/// as scan pages, and PDFs from other programs. Every test skips cleanly when the files are not there.
///
/// The app (like the Android app) takes pictures only. It has no PDF import, so the PDFs are used to check
/// the watermark and password code on real pages and that a locked file is reported, not opened.
final class RealDocsTests: XCTestCase {
    private static let pictures = ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png",
                                   "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"]
    private static let openPdfs = ["Product datasheet.pdf", "Trading handbook.pdf", "Receipt photos.pdf", "Excel shortcuts.pdf"]
    private static let pageCounts = ["Product datasheet.pdf": 5, "Trading handbook.pdf": 13, "Receipt photos.pdf": 2, "Excel shortcuts.pdf": 17]
    /// The password of `Locked.pdf` in the shared test files.

    private func attach(_ url: URL, name: String) {
        // Very large files are not kept: the test report has to stay small.
        guard let data = try? Data(contentsOf: url), data.count < 25_000_000 else { return }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Import picture -> page -> every filter -> rotate -> PDF: page count and page sizes are checked.
    @MainActor
    func testPicturesOfEveryFormatBecomePagesFiltersAndPdf() throws {
        let datas: [Data] = try Self.pictures.map { try Data(contentsOf: try TestSupport.realDoc($0)) }
        let store = TestSupport.store()
        let repo = DocRepository(db: DocDatabase(), store: store)

        // Import: every picture becomes one JPEG page with the picture's size.
        var sizes: [CGSize] = []
        for (name, data) in zip(Self.pictures, datas) {
            let image = try XCTUnwrap(UIImage(data: data), "\(name) can't be opened as a picture")
            sizes.append(ImageFilters.pixelSize(of: image))
        }
        let docId = repo.createDoc(name: "Real pictures", images: datas)
        let pages = repo.pagesFor(docId)
        XCTAssertEqual(pages.count, Self.pictures.count, "one page for each picture")
        let files: [URL] = pages.map { repo.fileURL($0) }
        for (index, file) in files.enumerated() {
            let name = Self.pictures[index]
            let head = try Data(contentsOf: file).prefix(2)
            XCTAssertEqual(Array(head), [0xFF, 0xD8], "\(name) is stored as JPEG")
            let stored = try XCTUnwrap(UIImage(contentsOfFile: file.path), name)
            XCTAssertEqual(ImageFilters.pixelSize(of: stored).width, sizes[index].width, accuracy: 1, name)
            XCTAssertEqual(ImageFilters.pixelSize(of: stored).height, sizes[index].height, accuracy: 1, name)
        }

        // Every filter on every page, written back to the page file.
        for (index, file) in files.enumerated() {
            let name = Self.pictures[index]
            for filter in ScanFilter.allCases {
                ImageFilters.applyToFile(file, filter: filter)
                let after = try XCTUnwrap(UIImage(contentsOfFile: file.path), "\(name) after \(filter.label)")
                XCTAssertEqual(ImageFilters.pixelSize(of: after).width, sizes[index].width, accuracy: 1, "\(name) after \(filter.label)")
                XCTAssertEqual(ImageFilters.pixelSize(of: after).height, sizes[index].height, accuracy: 1, "\(name) after \(filter.label)")
                if filter == .grayscale || filter == .bwSharp || filter == .bwClean {
                    let x = Int(sizes[index].width / 2)
                    let y = Int(sizes[index].height / 3)
                    let pixel = TestSupport.rgb(of: after, x: x, y: y)
                    XCTAssertLessThanOrEqual(abs(pixel[0] - pixel[1]), 12, "\(name) after \(filter.label): \(pixel) should be grey")
                    XCTAssertLessThanOrEqual(abs(pixel[1] - pixel[2]), 12, "\(name) after \(filter.label): \(pixel) should be grey")
                }
            }
        }

        // Rotate the second page (the wide photo): width and height swap.
        ImageFilters.rotateFile(files[1], degrees: 90)
        sizes[1] = CGSize(width: sizes[1].height, height: sizes[1].width)
        repo.touchPage(pages[1].id)

        // PDF: one page per picture, each page as large as its picture in pixels.
        let out = try PdfService(store: store).exportDoc(imageFiles: files, baseName: "Real pictures")
        let pdf = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertFalse(pdf.isLocked)
        XCTAssertEqual(pdf.pageCount, Self.pictures.count, "one PDF page for each picture")
        for index in 0..<pdf.pageCount {
            let box = try XCTUnwrap(pdf.page(at: index)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, sizes[index].width, accuracy: 1.5, "page \(index + 1) (\(Self.pictures[index]))")
            XCTAssertEqual(box.height, sizes[index].height, accuracy: 1.5, "page \(index + 1) (\(Self.pictures[index]))")
        }
        attach(out, name: "scanly-android from 8 pictures.pdf")
    }

    /// The same pictures as a PDF with a watermark and a password: locked, and it opens with the password.
    func testPicturesBecomeAWatermarkedProtectedPdf() throws {
        let store = TestSupport.store()
        var files: [URL] = []
        for name in ["Wide photo.jpg", "Drawing.png", "Small picture.webp", "Fax.tiff"] {
            let data = try Data(contentsOf: try TestSupport.realDoc(name))
            let path = store.newPagePath(1)
            XCTAssertTrue(store.writePage(data, to: path), name)
            files.append(store.url(for: path))
        }
        let out = try PdfService(store: store).exportDoc(imageFiles: files, baseName: "Protected", watermarkText: "CONFIDENTIAL",
                                                         password: "s3cret")
        let pdf = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertTrue(pdf.isEncrypted)
        XCTAssertTrue(pdf.isLocked, "the file must not open without the password")
        XCTAssertFalse(pdf.unlock(withPassword: "wrong"))
        XCTAssertTrue(pdf.unlock(withPassword: "s3cret"))
        XCTAssertEqual(pdf.pageCount, files.count)
        for (index, file) in files.enumerated() {
            let size = ImageFilters.pixelSize(of: try XCTUnwrap(UIImage(contentsOfFile: file.path)))
            let box = try XCTUnwrap(pdf.page(at: index)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width, size.width, accuracy: 1.5, "page \(index + 1)")
            XCTAssertEqual(box.height, size.height, accuracy: 1.5, "page \(index + 1)")
        }
        attach(out, name: "scanly-android protected (password s3cret).pdf")
    }

    /// OCR of a real PDF page with printed text, drawn as a picture the way a scan page is.
    func testOcrFindsWordsOnARealPrintedPage() async throws {
        let pdf = try XCTUnwrap(PDFDocument(url: try TestSupport.realDoc("Product datasheet.pdf")))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        let picture = page.thumbnail(of: CGSize(width: box.width * 2, height: box.height * 2), for: .mediaBox)
        let jpeg = try XCTUnwrap(ImageFilters.jpegData(ImageFilters.upright(picture)))

        let text = try await OcrService.recognize(data: jpeg)
        let found = Set(Self.words(text))
        XCTAssertGreaterThan(found.count, 5, "OCR found too little: \(text)")
        let printed = Set(Self.words(page.string ?? ""))
        if !printed.isEmpty {
            let shared = found.intersection(printed)
            XCTAssertGreaterThan(shared.count, 3, "OCR words \(found.sorted().prefix(30)) do not match the page's text")
        }
        // Words that are printed on that page (from the list that comes with the shared test files).
        let known = ["folding", "gardener", "examples", "habits", "promises", "sharpening", "around", "timetable"]
        // Only when this copy of the file really prints them: the private copy of the file is a different document.
        let lower = text.lowercased()
        let onPage = (page.string ?? "").lowercased()
        if known.filter({ onPage.contains($0) }).count == known.count {
            let hits = known.filter { lower.contains($0) }
            XCTAssertGreaterThanOrEqual(hits.count, 5, "OCR found only \(hits) of \(known)")
        } else {
            XCTAssertGreaterThan(found.intersection(printed).count, min(12, printed.count / 3), "OCR read too few of the words printed on the page")
        }
        let note = XCTAttachment(string: text)
        note.name = "ocr of Product datasheet page 1.txt"
        note.lifetime = .keepAlways
        add(note)
    }

    /// OCR runs on every picture format without failing (photos may hold no text at all).
    func testOcrRunsOnEveryPictureFormat() async throws {
        for name in Self.pictures {
            let data = try Data(contentsOf: try TestSupport.realDoc(name))
            let jpeg = try XCTUnwrap(ImageStore.jpegBytes(from: data), name)
            let image = try XCTUnwrap(UIImage(data: jpeg), name)
            // Large photos are made smaller first, as the test Macs are slow.
            let small = Self.shrunk(image, longest: 1600)
            _ = try await OcrService.recognize(small)
        }
    }

    /// The locked PDF is reported as locked by the PDF code, never opened or crashed on.
    func testLockedPdfIsReportedAsLocked() throws {
        let url = try TestSupport.realDoc("Locked.pdf")
        let locked = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertTrue(locked.isLocked)

        let store = TestSupport.store()
        let service = PdfService(store: store)
        let out = store.exportDir().appendingPathComponent("out.pdf")
        XCTAssertThrowsError(try service.addWatermark(input: url, output: out, text: "DRAFT")) { error in
            XCTAssertEqual(error as? PdfError, .locked)
            XCTAssertEqual(error.localizedDescription, "The PDF is locked with a password")
        }
        XCTAssertThrowsError(try service.encrypt(input: url, output: out, password: "x")) { error in
            XCTAssertEqual(error as? PdfError, .locked)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "nothing is written for a locked file")
        XCTAssertFalse(locked.unlock(withPassword: "wrong"))
        // The test set does not say what the password is, so only a wrong one can be tried.
    }

    /// Watermark and password on PDFs made by other programs: same page count and page sizes, locked afterwards.
    func testWatermarkAndPasswordOnRealPdfs() throws {
        let store = TestSupport.store()
        let service = PdfService(store: store)
        for name in Self.openPdfs {
            let url = try TestSupport.realDoc(name)
            let source = try XCTUnwrap(PDFDocument(url: url), name)
            XCTAssertFalse(source.isLocked, name)
            XCTAssertEqual(source.pageCount, Self.pageCounts[name], name)

            let marked = store.exportDir().appendingPathComponent("marked-\(name)")
            try service.addWatermark(input: url, output: marked, text: "CONFIDENTIAL")
            let markedDoc = try XCTUnwrap(PDFDocument(url: marked), name)
            XCTAssertEqual(markedDoc.pageCount, source.pageCount, name)
            let before = try XCTUnwrap(source.page(at: 0)).bounds(for: .mediaBox)
            let after = try XCTUnwrap(markedDoc.page(at: 0)).bounds(for: .mediaBox)
            XCTAssertEqual(after.width, before.width, accuracy: 1, name)
            XCTAssertEqual(after.height, before.height, accuracy: 1, name)
            XCTAssertTrue(TestSupport.hasWatermark(markedDoc, at: marked, "CONFIDENTIAL"), name)
            let sourceWords = Self.words(source.page(at: 0)?.string ?? "")
            if sourceWords.count > 5 {
                let kept = Set(Self.words(markedDoc.page(at: 0)?.string ?? "")).intersection(Set(sourceWords))
                XCTAssertGreaterThan(kept.count, 3, "\(name): the page's own text is still there")
            }

            let locked = store.exportDir().appendingPathComponent("locked-\(name)")
            try service.encrypt(input: marked, output: locked, password: "s3cret")
            let lockedDoc = try XCTUnwrap(PDFDocument(url: locked), name)
            XCTAssertTrue(lockedDoc.isLocked, name)
            XCTAssertFalse(lockedDoc.unlock(withPassword: "nope"), name)
            XCTAssertTrue(lockedDoc.unlock(withPassword: "s3cret"), name)
            XCTAssertEqual(lockedDoc.pageCount, source.pageCount, name)
            if name == "Product datasheet.pdf" { attach(marked, name: "scanly-android watermark on Product datasheet.pdf") }
        }
    }

    // MARK: Helpers

    /// Lower-case words of four letters or more.
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { $0.count >= 4 }
    }

    private static func shrunk(_ image: UIImage, longest: CGFloat) -> UIImage {
        let size = ImageFilters.pixelSize(of: image)
        let side: CGFloat = max(size.width, size.height)
        guard side > longest else { return image }
        let ratio: CGFloat = longest / side
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
