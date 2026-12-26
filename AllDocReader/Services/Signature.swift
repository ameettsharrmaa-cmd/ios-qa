import Foundation
import PDFKit
import UIKit

/// Turns finger-drawn signature strokes into a transparent PNG, ready for a Word file or a preview.
/// Each stroke is a list of points in the capture canvas's coordinates (origin top-left).
enum SignatureRaster {
    static func image(strokes: [[CGPoint]], width: Int, height: Int, strokeWidth: CGFloat = 6) -> UIImage {
        let size = CGSize(width: max(width, 1), height: max(height, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            cg.setStrokeColor(UIColor.black.cgColor)
            cg.setLineWidth(strokeWidth)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in strokes where stroke.count >= 2 {
                cg.beginPath()
                cg.move(to: stroke[0])
                for point in stroke.dropFirst() { cg.addLine(to: point) }
                cg.strokePath()
            }
        }
    }

    static func toPNG(strokes: [[CGPoint]], width: Int, height: Int, strokeWidth: CGFloat = 6) -> Data {
        image(strokes: strokes, width: width, height: height, strokeWidth: strokeWidth).pngData() ?? Data()
    }
}

/// Puts a hand-drawn signature onto a PDF page and returns the new PDF. The signature becomes an ink
/// annotation, so the page itself stays as it was. Position and size are fractions of the page.
enum SignatureStamper {
    enum StampError: LocalizedError {
        case nothingDrawn
        case failed

        var errorDescription: String? {
            switch self {
            case .nothingDrawn: return "Could not sign"
            case .failed: return "Could not sign"
            }
        }
    }

    /// - Parameters:
    ///   - xFrac: left edge as a fraction of the page width (0...1)
    ///   - yFrac: bottom edge as a fraction of the page height (0...1, measured from the bottom)
    ///   - widthFrac: signature width as a fraction of the page width
    static func stamp(pdf: Data, pageIndex: Int, strokes: [[CGPoint]], canvas: CGSize,
                      xFrac: CGFloat = 0.55, yFrac: CGFloat = 0.08, widthFrac: CGFloat = 0.35) throws -> Data {
        let document = try PDFOpen.document(pdf)
        let drawn = strokes.filter { $0.count >= 2 }
        guard !drawn.isEmpty, canvas.width > 0, canvas.height > 0 else { throw StampError.nothingDrawn }
        let index: Int = min(max(pageIndex, 0), document.pageCount - 1)
        guard let page = document.page(at: index) else { throw StampError.failed }
        let box = page.bounds(for: .mediaBox)
        let w: CGFloat = box.width * widthFrac
        let h: CGFloat = w * (canvas.height / canvas.width)
        let rect = CGRect(x: box.minX + box.width * xFrac, y: box.minY + box.height * yFrac, width: w, height: h)
        let scale: CGFloat = w / canvas.width

        let annotation = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
        annotation.color = UIColor.black
        let border = PDFBorder()
        border.lineWidth = max(1, 6 * scale)
        annotation.border = border
        for stroke in drawn {
            let path = UIBezierPath()
            for (i, point) in stroke.enumerated() {
                // The canvas has its origin at the top left; annotation space goes up.
                let local = CGPoint(x: point.x * scale, y: h - point.y * scale)
                if i == 0 { path.move(to: local) } else { path.addLine(to: local) }
            }
            annotation.add(path)
        }
        annotation.userName = "Signature"
        page.addAnnotation(annotation)
        guard let data = document.dataRepresentation() else { throw StampError.failed }
        return data
    }

    /// Stamps and writes "signed_<time>.pdf" into the exports folder.
    static func stampFile(pdfURL: URL, pageIndex: Int, strokes: [[CGPoint]], canvas: CGSize,
                          xFrac: CGFloat = 0.55, yFrac: CGFloat = 0.08, widthFrac: CGFloat = 0.35) throws -> URL {
        let source = try Data(contentsOf: pdfURL)
        let data = try stamp(pdf: source, pageIndex: pageIndex, strokes: strokes, canvas: canvas,
                             xFrac: xFrac, yFrac: yFrac, widthFrac: widthFrac)
        let out = AppPaths.exportFile("signed_\(AppPaths.now()).pdf")
        try data.write(to: out, options: .atomic)
        return out
    }
}
