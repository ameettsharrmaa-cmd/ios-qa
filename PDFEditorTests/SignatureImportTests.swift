import PDFKit
import UIKit
import XCTest
@testable import PDFEditor

/// A signature taken from a picture or a PDF page. The pictures are drawn here; a real photo
/// from a camera roll is checked on an iPhone.
final class SignatureImportTests: XCTestCase {

    /// White paper with a dark scribble, like a photographed signature.
    private func picture(width: CGFloat = 900, height: CGFloat = 400, paper: UIColor = .white, ink: UIColor = .black,
                         draws: Bool = true) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            paper.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            guard draws else { return }
            let path = UIBezierPath()
            path.move(to: CGPoint(x: width * 0.2, y: height * 0.6))
            path.addCurve(to: CGPoint(x: width * 0.8, y: height * 0.4),
                          controlPoint1: CGPoint(x: width * 0.35, y: height * 0.1),
                          controlPoint2: CGPoint(x: width * 0.6, y: height * 0.9))
            path.lineWidth = 12
            path.lineCapStyle = .round
            ink.setStroke()
            path.stroke()
        }
    }

    func testDarkInkOnWhitePaperBecomesStrokes() throws {
        let signature = try XCTUnwrap(SignatureImport.signature(from: picture()))
        XCTAssertGreaterThan(signature.strokes.count, 10)
        XCTAssertTrue(signature.strokes.allSatisfy { $0.count == 2 }, "Every stroke is one run of ink")
        // The scribble spans 60% of the picture: about 0.6 x 320 points, plus the padding.
        XCTAssertGreaterThan(signature.canvas.width, 160)
        XCTAssertLessThan(signature.canvas.width, 240)
        XCTAssertGreaterThan(signature.canvas.height, 10)
        XCTAssertLessThan(signature.canvas.height, signature.canvas.width, "Only the ink is kept, not the whole page")
        for stroke in signature.strokes {
            XCTAssertEqual(stroke[0].y, stroke[1].y, "Runs are horizontal")
            XCTAssertLessThan(stroke[0].x, stroke[1].x)
        }
    }

    func testBlankPaperHasNoSignature() {
        XCTAssertNil(SignatureImport.signature(from: picture(draws: false)))
        XCTAssertNil(SignatureImport.signature(from: picture(paper: .lightGray, draws: false)))
    }

    func testLightInkOnDarkPaperWorksToo() throws {
        let signature = try XCTUnwrap(SignatureImport.signature(from: picture(paper: .black, ink: .white)))
        XCTAssertGreaterThan(signature.strokes.count, 10)
        XCTAssertLessThan(signature.canvas.width, 240, "The ink is found, not the dark background")
    }

    func testBlueInkOnCreamPaper() throws {
        let cream = UIColor(red: 0.96, green: 0.94, blue: 0.86, alpha: 1)
        let blue = UIColor(red: 0.1, green: 0.15, blue: 0.6, alpha: 1)
        XCTAssertNotNil(SignatureImport.signature(from: picture(paper: cream, ink: blue)))
    }

    func testFaintMarksAreNotASignature() {
        let nearlyWhite = UIColor(white: 0.93, alpha: 1)
        XCTAssertNil(SignatureImport.signature(from: picture(ink: nearlyWhite)), "Too little contrast to be ink")
    }

    func testPictureDataAndRubbish() throws {
        let data = try XCTUnwrap(picture().pngData())
        XCTAssertNotNil(SignatureImport.signature(fromImageData: data))
        XCTAssertNil(SignatureImport.signature(fromImageData: Data([1, 2, 3, 4])))
    }

    func testFirstPageOfAPDF() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sig-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 200)
        let pdf = UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            ctx.beginPage()
            let path = UIBezierPath()
            path.move(to: CGPoint(x: 80, y: 120))
            path.addLine(to: CGPoint(x: 200, y: 60))
            path.addLine(to: CGPoint(x: 320, y: 130))
            path.lineWidth = 6
            UIColor.black.setStroke()
            path.stroke()
        }
        let url = folder.appendingPathComponent("signature.pdf")
        try pdf.write(to: url)
        let signature = try XCTUnwrap(SignatureImport.signature(fromFile: url))
        XCTAssertGreaterThan(signature.strokes.count, 5)

        let png = folder.appendingPathComponent("signature.png")
        try XCTUnwrap(picture().pngData()).write(to: png)
        XCTAssertNotNil(SignatureImport.signature(fromFile: png))
        XCTAssertNil(SignatureImport.signature(fromFile: folder.appendingPathComponent("missing.png")))
    }

    func testRunsOfInk() {
        // 6 x 3 picture, ink on row 0 at x 1...2 and x 4, nothing on row 2. Row 1 is skipped (every second row).
        let o = false, x = true
        let ink = [o, x, x, o, x, o,
                   x, x, x, x, x, x,
                   o, o, o, o, o, o]
        let strokes = SignatureImport.strokes(ink: ink, width: 6, height: 3)
        XCTAssertEqual(strokes, [[CGPoint(x: 1, y: 0), CGPoint(x: 3, y: 0)], [CGPoint(x: 4, y: 0), CGPoint(x: 5, y: 0)]])
        XCTAssertTrue(SignatureImport.strokes(ink: ink, width: 5, height: 3).isEmpty, "A wrong size gives nothing")
    }

    func testImportedSignatureGoesIntoAPDF() throws {
        let signature = try XCTUnwrap(SignatureImport.signature(from: picture()))
        let page = try XCTUnwrap(PDFDocument(data: UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792))
            .pdfData { $0.beginPage() })?.page(at: 0))
        let annotation = try XCTUnwrap(Annotations.addSignature(signature, to: page, in: CGRect(x: 100, y: 100, width: 200, height: 80)))
        XCTAssertEqual(annotation.paths?.count, signature.strokes.count)
        XCTAssertEqual(page.annotations.count, 1)
    }
}
