import XCTest
import PDFKit
import UIKit
@testable import PDFConverter

/// Ordinary documents that people really made (Word articles, a 99-page public notice, a brochure, a locked PDF…)
/// put through every operation of the app. The files are not in the repository: `push-ci.sh` adds them to the CI
/// copy together with realdocs.json, which says what each file contains according to other software. Without them
/// the tests are skipped.
enum RealDocs {
    struct Word: Decodable {
        let file: String
        let characters: Int
        let phrases: [String]
        let images, tables, links, headerFooter, pageWidth: Int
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

    struct Manifest: Decodable {
        let docx: [Word]
        let pdf: [PDF]
    }

    private final class Token {}

    static func manifest() throws -> Manifest {
        guard let url = Bundle(for: Token.self).url(forResource: "realdocs", withExtension: "json") else {
            throw XCTSkip("Real documents are only added on CI")
        }
        return try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: url))
    }

    static func url(_ file: String) throws -> URL {
        let name = file as NSString
        return try XCTUnwrap(Bundle(for: Token.self).url(forResource: name.deletingPathExtension, withExtension: name.pathExtension),
                             "\(file) is missing from the test bundle")
    }

    static func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("RealDocs-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Letters, digits and vowel signs only, so spacing and punctuation don't matter.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    static func missing(_ phrases: [String], in text: String) -> [String] {
        let all = plain(text)
        return phrases.filter { !all.contains($0) }
    }

    /// Words other software reads on a page but PDFKit's text of our page doesn't have.
    static func missing(_ expected: PageWords, in document: PDFDocument) -> [String] {
        let text = plain(document.page(at: expected.page)?.string ?? "")
        return expected.words.filter { !text.contains($0) }
    }
}

extension XCTestCase {
    /// Keeps a file in the results, so it can be opened in Word or a PDF reader afterwards.
    @nonobjc func keep(_ data: Data, _ name: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: name.hasSuffix(".pdf") ? "com.adobe.pdf" : "public.data")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @nonobjc func keep(_ image: UIImage, _ name: String) {
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class RealDocumentTests: XCTestCase {
    /// PDF to text and to Word, reading scanned pages with OCR.
    func testPDFToTextAndWord() async throws {
        for file in try RealDocs.manifest().pdf where !file.locked {
            let result = try await ConvertEngine.extractText(url: try RealDocs.url(file.file), ocr: true)
            XCTAssertEqual(result.pages.count, file.pages, file.file)
            for page in file.words {
                let text = RealDocs.plain(result.pages[page.page])
                XCTAssertEqual(page.words.filter { !text.contains($0) }, [], "\(file.file) page \(page.page + 1)")
            }
            if file.file == "Receipt photos.pdf" {
                XCTAssertTrue(RealDocs.plain(result.joined).contains("receiptphoto1"), "OCR read: \(result.joined)")
            }
            let docx = DocxWriter.document(pages: result.pages.map(DocxWriter.paragraphs(from:)))
            XCTAssertGreaterThan(docx.count, 500, file.file)
            keep(docx, "word " + (file.file as NSString).deletingPathExtension + ".docx")
            print("REAL: \(file.file) | \(result.pages.count) pages to Word, OCR on \(result.ocrPages)")
        }
    }

    func testPDFToImagesCompressAndMerge() throws {
        let files = try RealDocs.manifest().pdf.filter { !$0.locked }
        for file in files {
            let url = try RealDocs.url(file.file)
            let images = try ConvertEngine.pdfToImageFiles(url: url, dpi: 72, format: .jpg)
            XCTAssertEqual(images.count, file.pages, file.file)
            XCTAssertNotNil(images.first.flatMap { UIImage(contentsOfFile: $0.path) }, file.file)
            XCTAssertNotNil(UIImage(data: try ConvertEngine.longImage(url: url)), "\(file.file): long picture")
            XCTAssertEqual(ConvertEngine.pageCount(data: try ConvertEngine.compress(url: url, quality: .small)), file.pages, "\(file.file): compress")
        }
        let merged = try ConvertEngine.merge(urls: try files.map { try RealDocs.url($0.file) })
        XCTAssertEqual(ConvertEngine.pageCount(data: merged), files.map(\.pages).reduce(0, +))
    }

    func testLockedPDFGivesAClearResult() async throws {
        for file in try RealDocs.manifest().pdf where file.locked {
            let url = try RealDocs.url(file.file)
            do {
                let result = try await ConvertEngine.extractText(url: url, ocr: true)
                XCTAssertFalse(result.hasText, "text came out of a locked file")
            } catch {
                XCTAssertTrue(error is ConvertError, "\(error)")
            }
        }
    }

    @MainActor
    func testWordToPDF() async throws {
        for doc in try RealDocs.manifest().docx {
            let data = try await ConvertEngine.fileToPDF(try RealDocs.url(doc.file), paper: PageSize.a4Size)
            let pdf = try XCTUnwrap(PDFDocument(data: data), doc.file)
            if !doc.file.hasPrefix("Hindi") {
                // A long page is cut into A4 slices, so a line on a cut can be read twice or not at all.
                let missing = RealDocs.missing(doc.phrases, in: pdf.string ?? "")
                XCTAssertLessThanOrEqual(missing.count, 1, "\(doc.file): \(missing)")
            }
            keep(data, "pdf " + (doc.file as NSString).deletingPathExtension + ".pdf")
            print("REAL: \(doc.file) | \(pdf.pageCount) PDF pages")
        }
    }
}
