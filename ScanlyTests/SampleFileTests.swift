import XCTest
import PDFKit
import UIKit
@testable import Scanly

/// Photos in the usual picture formats turned into a PDF, the way "Import Photos" does it, and PDFs from
/// other programs put through the page tools. The files are added on CI only.
final class SampleFileTests: XCTestCase {
    private final class Token {}
    private static let pictures = ["Tall photo.jpg", "Wide photo.jpg", "Form page.jpg", "Drawing.png",
                                   "Small picture.webp", "Chart.gif", "Old scan.bmp", "Fax.tiff"]

    private func sample(_ file: String) throws -> URL {
        let name = file as NSString
        guard let url = Bundle(for: Token.self).url(forResource: name.deletingPathExtension, withExtension: name.pathExtension) else {
            throw XCTSkip("Sample files are only added on CI")
        }
        return url
    }

    func testPhotosOfEveryFormatBecomeOnePDF() throws {
        let files = try Self.pictures.map { try Data(contentsOf: try sample($0)) }
        for (name, data) in zip(Self.pictures, files) { XCTAssertNotNil(UIImage(data: data), "\(name) can't be opened as a picture") }
        let data = PDFTools.pdf(fromImageData: files)
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, files.count, "one page for each photo")
        for i in 0..<pdf.pageCount {
            XCTAssertEqual(pdf.page(at: i)?.bounds(for: .mediaBox).size, PDFTools.letter.size, "page \(i + 1)")
        }
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: "com.adobe.pdf")
        attachment.name = "scanly from 8 pictures.pdf"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testPDFsFromOtherProgramsOpen() throws {
        for name in ["Product datasheet.pdf", "Trading handbook.pdf", "Receipt photos.pdf"] {
            let pdf = try XCTUnwrap(PDFDocument(url: try sample(name)), name)
            XCTAssertGreaterThan(pdf.pageCount, 0, name)
            XCTAssertFalse(pdf.isLocked, name)
        }
        XCTAssertTrue(try XCTUnwrap(PDFDocument(url: try sample("Locked.pdf"))).isLocked)
    }
}
