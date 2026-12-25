import XCTest
import PDFKit
import UIKit
@testable import DocReader

/// Ordinary files of every kind the app lists (Excel, PowerPoint, old Office files, text, CSV, RTF, a web
/// page, pictures): each is imported, recognised, and converted to PDF. The files are added on CI only.
final class SampleFileTests: XCTestCase {
    @MainActor
    func testEveryKindImportsAndConvertsToPDF() async throws {
        _ = try RealDocs.manifest()
        let files: [(String, DocKind, String?)] = [
            ("Workshop log.txt", .text, "morning market"), ("Windows note.txt", .text, "saved by notepad"),
            ("Price list.csv", .csv, "oak shelf"), ("Semicolon list.csv", .csv, "town 3"),
            ("Reading notes.md", .markdown, "chapter one"), ("Open letter.rtf", .rtf, "an open letter"),
            ("Garden page.html", .html, "community garden"),
            ("Workshop budget.xlsx", .spreadsheet, "oak shelf"), ("Old budget.xls", .spreadsheet, "oak shelf"),
            ("Workshop plan.pptx", .presentation, "workshop plan"), ("Old plan.ppt", .presentation, "workshop plan"),
            ("Old letter.doc", .word, "old word format"),
            ("Tall photo.jpg", .image, nil), ("Wide photo.jpg", .image, nil), ("Form page.jpg", .image, nil),
            ("Drawing.png", .image, nil), ("Small picture.webp", .image, nil), ("Chart.gif", .image, nil),
            ("Old scan.bmp", .image, nil), ("Fax.tiff", .image, nil),
        ]
        let folder = try RealDocs.folder()
        let library = LibraryStore(directory: folder, arguments: [])
        for (name, kind, phrase) in files {
            do {
                let item = try XCTUnwrap(library.importFile(at: try RealDocs.url(name)), "\(name) was not imported")
                XCTAssertEqual(item.kind, kind, name)
                XCTAssertGreaterThan(item.size, 0, name)
                let data = try await PDFConverter.convert(url: library.url(for: item), kind: item.kind)
                let pdf = try XCTUnwrap(PDFDocument(data: data), name)
                XCTAssertGreaterThan(pdf.pageCount, 0, name)
                if let phrase {
                    XCTAssertEqual(RealDocs.missing([RealDocs.plain(phrase)], in: pdf.string ?? ""), [], "\(name): text of the PDF")
                }
                let saved = try XCTUnwrap(library.add(data: data, fileName: item.title + ".pdf"), name)
                XCTAssertEqual(saved.kind, .pdf, name)
                keep(data, "converted " + (name as NSString).deletingPathExtension + " " + (name as NSString).pathExtension + ".pdf")
                print("SAMPLE: \(name) | \(pdf.pageCount) PDF pages, \(data.count / 1024) KB")
            } catch {
                XCTFail("\(name): \(error)")
            }
        }
        // Everything is still there after the app starts again.
        let reopened = LibraryStore(directory: folder, arguments: [])
        XCTAssertEqual(reopened.items.count, library.items.count)
    }

    func testTextFilesAreReadInTheirOwnEncoding() throws {
        _ = try RealDocs.manifest()
        let note = try TextLoader.load(try RealDocs.url("Windows note.txt"))
        XCTAssertTrue(note.contains("Café prices – 5 € per cup"), note)
        XCTAssertTrue(note.contains("परीक्षण"), note)
        XCTAssertEqual(try TextLoader.load(try RealDocs.url("Workshop log.txt")).components(separatedBy: "\n").count, 122)
    }
}
