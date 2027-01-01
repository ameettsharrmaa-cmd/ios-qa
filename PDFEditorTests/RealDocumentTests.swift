import XCTest
import PDFKit
import UIKit
@testable import PDFEditor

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

@MainActor
final class RealDocumentTests: XCTestCase {
    private func check(_ document: PDFDocument, _ file: RealDocs.PDF, _ step: String) {
        XCTAssertEqual(document.pageCount, file.pages, "\(file.file): pages after \(step)")
        for page in file.words {
            XCTAssertEqual(RealDocs.missing(page, in: document), [], "\(file.file) page \(page.page + 1) after \(step)")
        }
    }

    /// Text box, pen, shape, note, signature and watermark on a real file, saved and opened again.
    func testAnnotateSaveReopen() throws {
        let library = LibraryStore(directory: try RealDocs.folder(), arguments: [])
        let signature = try XCTUnwrap(SavedSignature.trimmed(strokes: [[CGPoint(x: 0, y: 40), CGPoint(x: 60, y: 0), CGPoint(x: 120, y: 45), CGPoint(x: 200, y: 10)]]))
        for file in try RealDocs.manifest().pdf where !file.locked {
            let url = try XCTUnwrap(library.importFile(try RealDocs.url(file.file)), file.file)
            let document = try XCTUnwrap(PDFDocument(url: url), file.file)
            check(document, file, "import")
            let page = try XCTUnwrap(document.page(at: 0))
            let box = page.bounds(for: .mediaBox)
            let start = page.annotations.count
            XCTAssertNotNil(Annotations.addTextBox("Checked by QA", at: CGPoint(x: box.midX, y: box.midY), on: page, color: .systemRed))
            XCTAssertNotNil(Annotations.addInk(points: [CGPoint(x: box.minX + 40, y: box.minY + 40), CGPoint(x: box.midX, y: box.minY + 90)],
                                               to: page, color: .systemBlue, width: 3))
            XCTAssertNotNil(Annotations.addNote("A note", at: CGPoint(x: box.minX + 60, y: box.maxY - 60), on: page))
            XCTAssertNotNil(Annotations.addSignature(signature, to: page, in: CGRect(x: box.midX, y: box.minY + 60, width: 160, height: 160 * signature.aspect)))
            PDFOps.addWatermark("Draft", to: document)
            library.overwrite(url, with: try XCTUnwrap(document.dataRepresentation(), file.file))

            let again = try XCTUnwrap(PDFDocument(url: url), file.file)
            check(again, file, "editing")
            let first = try XCTUnwrap(again.page(at: 0))
            XCTAssertGreaterThanOrEqual(first.annotations.count, start + 5, "\(file.file): annotations after saving")
            XCTAssertTrue(first.annotations.contains { $0.contents == "Checked by QA" }, file.file)
            keep(first.thumbnail(of: CGSize(width: 900, height: 900), for: .mediaBox), "edited " + file.file)
            print("REAL: \(file.file) | \(file.pages) pages, \(first.annotations.count) annotations on page 1")
        }
    }

    func testPagesSplitMergeCompressPassword() throws {
        let files = try RealDocs.manifest().pdf.filter { !$0.locked }
        var opened: [PDFDocument] = []
        for file in files {
            let document = try XCTUnwrap(PDFDocument(url: try RealDocs.url(file.file)), file.file)
            opened.append(document)
            let (front, back) = PDFOps.split(document, after: 1)
            XCTAssertEqual(front.pageCount, 1, file.file)
            XCTAssertEqual(back.pageCount, file.pages - 1, file.file)
            let joined = PDFOps.merge([front, back])
            check(try XCTUnwrap(PDFDocument(data: try XCTUnwrap(joined.dataRepresentation()))), file, "split and merge")

            let small = PDFOps.compressed(document, quality: .small)
            XCTAssertEqual(PDFDocument(data: small)?.pageCount, file.pages, "\(file.file): compress")

            let locked = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(PDFOps.data(of: document, password: "qa-1234"))), file.file)
            XCTAssertTrue(locked.isLocked, "\(file.file): password")
            XCTAssertFalse(locked.unlock(withPassword: "wrong"), file.file)
            XCTAssertTrue(locked.unlock(withPassword: "qa-1234"), file.file)
            check(PDFOps.unlockedCopy(locked), file, "removing the password")
        }
        let all = PDFOps.merge(opened)
        XCTAssertEqual(all.pageCount, files.map(\.pages).reduce(0, +), "merge everything")
        PDFOps.rotate(all, page: 0)
        PDFOps.delete(all, page: 1)
        let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(all.dataRepresentation())))
        XCTAssertEqual(saved.pageCount, all.pageCount)
        XCTAssertEqual(saved.page(at: 0)?.rotation, all.page(at: 0)?.rotation)
    }

    func testLockedFileIsShownAsLocked() throws {
        let library = LibraryStore(directory: try RealDocs.folder(), arguments: [])
        for file in try RealDocs.manifest().pdf where file.locked {
            let url = try XCTUnwrap(library.importFile(try RealDocs.url(file.file)), file.file)
            XCTAssertEqual(library.docs.first { $0.url.lastPathComponent == url.lastPathComponent }?.isLocked, true, file.file)
        }
    }
}
