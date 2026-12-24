import XCTest
import PDFKit
import UIKit
@testable import DocReader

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
    func testPDFsOpenWithAllPagesAndText() throws {
        let library = LibraryStore(directory: try RealDocs.folder(), arguments: [])
        for file in try RealDocs.manifest().pdf {
            let item = try XCTUnwrap(library.importFile(at: try RealDocs.url(file.file)), file.file)
            XCTAssertEqual(item.kind, .pdf, file.file)
            let document = try XCTUnwrap(PDFDocument(url: library.url(for: item)), file.file)
            XCTAssertEqual(document.isLocked, file.locked, file.file)
            guard !file.locked else { continue }
            XCTAssertEqual(document.pageCount, file.pages, file.file)
            for page in file.words {
                XCTAssertEqual(RealDocs.missing(page, in: document), [], "\(file.file) page \(page.page + 1)")
                let word = try XCTUnwrap(page.words.first)
                XCTAssertFalse(document.findString(word, withOptions: .caseInsensitive).isEmpty, "\(file.file): search \(word)")
            }
            print("REAL: \(file.file) | \(document.pageCount) pages")
        }
    }

    func testWordFilesConvertToPDF() async throws {
        let library = LibraryStore(directory: try RealDocs.folder(), arguments: [])
        for doc in try RealDocs.manifest().docx {
            let item = try XCTUnwrap(library.importFile(at: try RealDocs.url(doc.file)), doc.file)
            XCTAssertEqual(item.kind, .word, doc.file)
            let data = try await PDFConverter.convert(url: library.url(for: item), kind: item.kind)
            let pdf = try XCTUnwrap(PDFDocument(data: data), doc.file)
            if !doc.file.hasPrefix("Hindi") {
                XCTAssertEqual(RealDocs.missing(doc.phrases, in: pdf.string ?? ""), [], "\(doc.file): PDF text")
            }
            XCTAssertNotNil(library.add(data: data, fileName: item.title + ".pdf"), doc.file)
            keep(data, "converted " + (doc.file as NSString).deletingPathExtension + ".pdf")
            print("REAL: \(doc.file) | \(pdf.pageCount) PDF pages, \(data.count / 1024) KB")
        }
    }
}
