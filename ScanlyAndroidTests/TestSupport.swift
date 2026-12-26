import XCTest
import UIKit
import PDFKit
@testable import ScanlyAndroid

/// Helpers shared by the unit tests.
enum TestSupport {
    private final class Token {}

    static var bundle: Bundle { Bundle(for: Token.self) }

    /// A fresh empty folder under the temporary directory.
    static func tempDir(_ name: String = "scanly") -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func store() -> ImageStore {
        let base = tempDir()
        try? FileManager.default.createDirectory(at: base.appendingPathComponent("files", isDirectory: true),
                                                 withIntermediateDirectories: true)
        return ImageStore(root: base.appendingPathComponent("files", isDirectory: true),
                          cache: base.appendingPathComponent("cache", isDirectory: true))
    }

    /// The three invented JPGs of the Android app's `assets/samples`, bundled with the tests.
    static func androidSample(_ number: Int) throws -> URL {
        guard let url = bundle.url(forResource: "sample_\(number)", withExtension: "jpg") else {
            throw XCTSkip("sample_\(number).jpg is not in the test bundle")
        }
        return url
    }

    /// `count` picture files copied from the Android samples (1, 2, 3, 1, ...).
    static func sampleImageFiles(_ count: Int, in dir: URL) throws -> [URL] {
        var files: [URL] = []
        for index in 0..<count {
            let source = try androidSample((index % 3) + 1)
            let target = dir.appendingPathComponent("pdftest_\(index).jpg")
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.copyItem(at: source, to: target)
            files.append(target)
        }
        return files
    }

    /// A file from the RealDocs folder that CI adds to the test bundle. Skips when it is not there.
    static func realDoc(_ file: String) throws -> URL {
        let name = file as NSString
        guard let url = bundle.url(forResource: name.deletingPathExtension, withExtension: name.pathExtension) else {
            throw XCTSkip("Real files are only added on CI")
        }
        return url
    }

    /// A plain picture of one colour, one pixel per point.
    static func solid(_ color: UIColor, width: Int, height: Int) -> UIImage {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Left half one colour, right half another.
    static func halves(left: UIColor, right: UIColor, width: Int, height: Int) -> UIImage {
        let size = CGSize(width: width, height: height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            left.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            right.setFill()
            ctx.fill(CGRect(x: width / 2, y: 0, width: width - width / 2, height: height))
        }
    }

    /// Red, green, blue (0...255) of one pixel, counted from the top left.
    static func rgb(of image: UIImage, x: Int, y: Int) -> [Int] {
        guard let cg = image.cgImage else { return [-1, -1, -1] }
        let width: Int = cg.width
        let height: Int = cg.height
        let bytesPerRow: Int = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            if let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) {
                context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        let offset: Int = y * bytesPerRow + x * 4
        return [Int(buffer[offset]), Int(buffer[offset + 1]), Int(buffer[offset + 2])]
    }

    static func rgbColor(_ r: Int, _ g: Int, _ b: Int) -> UIColor {
        UIColor(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: 1)
    }

    /// The red channel of every pixel of a PDF page drawn at its own size.
    private static func redValues(_ page: PDFPage) -> [UInt8] {
        let box = page.bounds(for: .mediaBox)
        let image = page.thumbnail(of: box.size, for: .mediaBox)
        guard let cg = image.cgImage else { return [] }
        let width: Int = cg.width
        let height: Int = cg.height
        let bytesPerRow: Int = width * 4
        var buffer = [UInt8](repeating: 255, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            if let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) {
                context.setFillColor(UIColor.white.cgColor)
                context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        var reds: [UInt8] = []
        reds.reserveCapacity(width * height)
        var offset = 0
        for _ in 0..<(width * height) {
            reds.append(buffer[offset])
            offset += 4
        }
        return reds
    }

    /// How many pixels of the page are clearly not white.
    static func inkPixels(_ page: PDFPage) -> Int {
        redValues(page).filter { $0 < 240 }.count
    }

    /// The darkest pixel of the page (0 = black, 255 = white).
    static func darkestValue(_ page: PDFPage) -> Int {
        Int(redValues(page).min() ?? 255)
    }

    /// True when PDFKit finds the watermark text on the pages.
    static func hasWatermarkText(_ pdf: PDFDocument, _ text: String) -> Bool {
        squeezedText(pdf).contains(text) || !pdf.findString(text, withOptions: []).isEmpty
    }

    /// The watermark as text, or at least its font in the file (text turned 45 degrees is not always read back).
    static func hasWatermark(_ pdf: PDFDocument, at url: URL, _ text: String) -> Bool {
        if hasWatermarkText(pdf, text) { return true }
        guard let data = try? Data(contentsOf: url) else { return false }
        return data.range(of: Data("Helvetica".utf8)) != nil
    }

    /// All text of a PDF without spaces and line breaks.
    static func squeezedText(_ pdf: PDFDocument) -> String {
        let text = pdf.string ?? ""
        return text.components(separatedBy: .whitespacesAndNewlines).joined()
    }
}
