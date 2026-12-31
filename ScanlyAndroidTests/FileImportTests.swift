import XCTest
import PDFKit
import UIKit
@testable import ScanlyAndroid

/// Files picked in the phone's Files screen: PDFs become one picture per page, pictures stay pictures.
final class FileImportTests: XCTestCase {
    private var work: URL!

    override func setUp() {
        super.setUp()
        work = TestSupport.tempDir("files")
    }

    /// A PDF with one coloured page per colour.
    private func pdf(_ name: String, colors: [UIColor], size: CGSize = CGSize(width: 300, height: 400)) throws -> URL {
        let bounds = CGRect(origin: .zero, size: size)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for color in colors {
                context.beginPage()
                color.setFill()
                context.fill(bounds)
            }
        }
        let url = work.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    /// Red, green and blue of the picture's middle, 0 to 255.
    private func middle(_ jpeg: Data) throws -> [Int] {
        let image = try XCTUnwrap(UIImage(data: jpeg)?.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return [Int(bytes[0]), Int(bytes[1]), Int(bytes[2])]
    }

    func testEveryPdfPageComesInInOrderAndWithItsShape() throws {
        let file = try pdf("Three pages.pdf", colors: [.red, .green, .blue])
        let found = FileImport.read([file])
        XCTAssertNil(found.problem)
        XCTAssertEqual(found.name, "Three pages")
        XCTAssertEqual(found.pages.count, 3)
        for (index, page) in found.pages.enumerated() {
            let size = try XCTUnwrap(UIImage(data: page)).size
            XCTAssertEqual(size.width / size.height, 0.75, accuracy: 0.01, "page \(index + 1) is \(size)")
            let color = try middle(page)
            XCTAssertEqual(color.firstIndex(of: color.max() ?? 0), index, "page \(index + 1) has the colour \(color)")
        }
    }

    func testTurnedPageStaysTurned() throws {
        let file = try pdf("Turned.pdf", colors: [.red])
        let document = try XCTUnwrap(PDFDocument(url: file))
        try XCTUnwrap(document.page(at: 0)).rotation = 90
        let turned = work.appendingPathComponent("Turned 90.pdf")
        XCTAssertTrue(document.write(to: turned))
        let page = try XCTUnwrap(FileImport.read([turned]).pages.first)
        let size = try XCTUnwrap(UIImage(data: page)).size
        XCTAssertEqual(size.width / size.height, 4.0 / 3.0, accuracy: 0.01, "size \(size)")
        let color = try middle(page)
        XCTAssertGreaterThan(color[0], 180, "the page fills its picture: \(color)")
        XCTAssertLessThan(color[1], 90, "the page fills its picture: \(color)")
    }

    func testPdfAndPictureTogether() throws {
        let file = try pdf("Two.pdf", colors: [.red, .green])
        let picture = work.appendingPathComponent("photo.png")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 60, height: 40)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
        }
        try XCTUnwrap(image.pngData()).write(to: picture)
        let found = FileImport.read([file, picture])
        XCTAssertNil(found.problem)
        XCTAssertNil(found.name, "two files have no single name")
        XCTAssertEqual(found.pages.count, 3)
        XCTAssertGreaterThan(try middle(found.pages[2])[2], 180)
    }

    func testLockedBrokenAndMissingFilesAreExplained() throws {
        let open = try pdf("Open.pdf", colors: [.red])
        let locked = work.appendingPathComponent("Locked.pdf")
        try PdfService(store: TestSupport.store()).encrypt(input: open, output: locked, password: "s3cret")
        let lockedFound = FileImport.read([locked])
        XCTAssertTrue(lockedFound.pages.isEmpty)
        XCTAssertEqual(lockedFound.problem, "Locked.pdf is locked with a password")

        let broken = work.appendingPathComponent("Broken.pdf")
        try Data("not a pdf".utf8).write(to: broken)
        XCTAssertEqual(FileImport.read([broken]).problem, "Broken.pdf could not be opened")
        let missing = work.appendingPathComponent("Missing.jpg")
        XCTAssertEqual(FileImport.read([missing]).problem, "Missing.jpg could not be opened")

        // One bad file does not lose the good one.
        let mixed = FileImport.read([broken, open])
        XCTAssertEqual(mixed.pages.count, 1)
        XCTAssertNotNil(mixed.problem)
    }

    func testLongPdfIsCutWithAMessage() throws {
        let file = try pdf("Long.pdf", colors: [.red, .green, .blue, .red])
        let found = FileImport.read([file], limit: 3)
        XCTAssertEqual(found.pages.count, 3)
        XCTAssertEqual(found.problem, "Only the first 3 pages were added")
    }
}
