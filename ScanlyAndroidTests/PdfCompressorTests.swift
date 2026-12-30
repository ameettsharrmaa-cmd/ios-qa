import XCTest
import PDFKit
import UIKit
@testable import ScanlyAndroid

/// Compress PDF: smaller for real, with every page, its measure and its text still there.
final class PdfCompressorTests: XCTestCase {
    private var store: ImageStore!
    private var compressor: PdfCompressor!
    private var work: URL!

    override func setUp() {
        super.setUp()
        store = TestSupport.store()
        compressor = PdfCompressor(store: store)
        work = TestSupport.tempDir("compress")
    }

    /// A page like a phone photo of paper: 2400 x 3200, darker to one side, with the fine grain of a camera, and
    /// large words on it. (Flat squares would not do: JPEG stores those in almost nothing.)
    private func photo(_ words: String) -> UIImage {
        let width = 2400
        let height = 3200
        var pixels = [UInt8](repeating: 0, count: width * height)
        var seed: UInt64 = 42
        for y in 0..<height {
            for x in 0..<width {
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                let grain = Int((seed >> 33) % 17) - 8
                pixels[y * width + x] = UInt8(238 - x * 30 / width + grain)
            }
        }
        let paper: CGImage? = pixels.withUnsafeMutableBytes { bytes in
            CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)?.makeImage()
        }
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            if let paper { UIImage(cgImage: paper).draw(in: CGRect(origin: .zero, size: size)) }
            (words as NSString).draw(at: CGPoint(x: 200, y: 500), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 170), .foregroundColor: UIColor.black,
            ])
        }
    }

    private func jpegFile(_ name: String, _ image: UIImage) throws -> URL {
        let url = work.appendingPathComponent(name)
        try XCTUnwrap(image.jpegData(compressionQuality: 0.92)).write(to: url)
        return url
    }

    private func scannedPdf(_ words: [String]) throws -> URL {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let jpegs: [Data] = try words.map { try XCTUnwrap(photo($0).jpegData(compressionQuality: 0.92)) }
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for jpeg in jpegs {
                context.beginPage()
                UIImage(data: jpeg)?.draw(in: bounds)
            }
        }
        let url = work.appendingPathComponent("scan.pdf")
        try data.write(to: url)
        return url
    }

    func testADocumentGetsSmallerAtEveryLevelAndKeepsItsPages() throws {
        let files = [try jpegFile("1.jpg", photo("FIRST 1111")), try jpegFile("2.jpg", photo("SECOND 2222"))]
        var sizes: [Int64] = []
        for level in CompressLevel.allCases {
            let done = try compressor.compress(imageFiles: files, baseName: "Doc \(level.rawValue)", level: level)
            NSLog("COMPRESS document %@: %lld to %lld", level.rawValue, done.before, done.after)
            XCTAssertLessThan(done.after, done.before / 2, level.rawValue)
            XCTAssertEqual(done.after, PdfCompressor.size(of: done.url), "the size shown is the file's size")
            let document = try XCTUnwrap(PDFDocument(url: done.url))
            XCTAssertEqual(document.pageCount, 2)
            let box = try XCTUnwrap(document.page(at: 1)).bounds(for: .mediaBox)
            XCTAssertEqual(box.width / box.height, 0.75, accuracy: 0.01)
            sizes.append(done.after)
        }
        XCTAssertLessThan(sizes[0], sizes[1], "smallest is smaller than balanced: \(sizes)")
        XCTAssertLessThan(sizes[1], sizes[2], "balanced is smaller than best: \(sizes)")
    }

    func testTheSmallestFileCanStillBeReadAndSearched() throws {
        let file = try jpegFile("1.jpg", photo("INVOICE 2048"))
        let done = try compressor.compress(imageFiles: [file], baseName: "Read", level: .smallest)
        let text: String = (PDFDocument(url: done.url)?.string ?? "").uppercased()
        XCTAssertTrue(text.contains("2048"), "PDF text was: \(text)")
    }

    func testAScannedPdfFromFilesGetsSmallerAndStaysA4() throws {
        let input = try scannedPdf(["ALPHA 1111", "BETA 2222", "GAMMA 3333"])
        let before = try Data(contentsOf: input)
        let done = try compressor.compress(pdf: input, baseName: "Scan small", level: .balanced)
        XCTAssertLessThan(done.after, done.before)
        XCTAssertEqual(done.before, Int64(before.count))
        NSLog("COMPRESS pdf: %lld to %lld", done.before, done.after)
        XCTAssertGreaterThan(done.percentSmaller, 50)
        let document = try XCTUnwrap(PDFDocument(url: done.url))
        XCTAssertEqual(document.pageCount, 3)
        let box = try XCTUnwrap(document.page(at: 2)).bounds(for: .mediaBox)
        XCTAssertEqual(box.width, 595, accuracy: 1)
        XCTAssertEqual(box.height, 842, accuracy: 1)
        XCTAssertEqual(try Data(contentsOf: input), before, "the original is left as it is")
    }

    /// A small PDF of written words cannot shrink: it is said, and no larger file is handed over.
    func testASmallTextPdfIsNotMadeLargerOrBlurred() throws {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        let words = String(repeating: "Plain written words of a letter. ", count: 20)
        let data = UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            context.beginPage()
            (words as NSString).draw(in: bounds.insetBy(dx: 40, dy: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
        let input = work.appendingPathComponent("letter.pdf")
        try data.write(to: input)
        do {
            let done = try compressor.compress(pdf: input, baseName: "Letter small", level: .smallest)
            XCTAssertLessThan(done.after, Int64(data.count))
            let text: String = PDFDocument(url: done.url)?.string ?? ""
            XCTAssertTrue(text.contains("Plain written words"), "the text was kept: \(text)")
        } catch {
            XCTAssertEqual(error as? CompressError, .alreadySmall)
        }
    }

    func testLockedAndBrokenPdfsAreRefused() throws {
        let input = try scannedPdf(["LOCK 1111"])
        let locked = work.appendingPathComponent("locked.pdf")
        try PdfService(store: store).encrypt(input: input, output: locked, password: "s3cret")
        XCTAssertThrowsError(try compressor.compress(pdf: locked, baseName: "x", level: .balanced)) {
            XCTAssertEqual($0 as? PdfError, .locked)
        }
        let broken = work.appendingPathComponent("broken.pdf")
        try Data("no pdf".utf8).write(to: broken)
        XCTAssertThrowsError(try compressor.compress(pdf: broken, baseName: "x", level: .balanced)) {
            XCTAssertEqual($0 as? PdfError, .cannotOpen)
        }
    }
}
