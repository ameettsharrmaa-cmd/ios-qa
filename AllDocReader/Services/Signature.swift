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

    /// A photo of a signature on paper: the paper becomes transparent, the ink black, cut to the ink.
    /// Nil when the picture has no clear ink (blank, or dark all over).
    static func fromPhoto(_ image: UIImage, maxSide: CGFloat = 1400) -> UIImage? {
        // Upright, on white, and no larger than `maxSide`.
        guard let source = ScanEngine.normalized(image, maxDimension: maxSide).cgImage else { return nil }
        let width: Int = source.width
        let height: Int = source.height
        if max(width, height) < 8 { return nil }
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let raw = ctx.data else { return nil }
        let rowBytes: Int = ctx.bytesPerRow
        let pixels = raw.bindMemory(to: UInt8.self, capacity: rowBytes * height)
        // The paper's brightness: the average of the picture, which is mostly paper.
        var sum: Int = 0
        for y in 0..<height {
            let row = y * rowBytes
            for x in 0..<width {
                let i = row + x * 4
                sum += (Int(pixels[i]) * 299 + Int(pixels[i + 1]) * 587 + Int(pixels[i + 2]) * 114) / 1000
            }
        }
        let mean: Int = sum / (width * height)
        let limit: Int = max(40, mean * 72 / 100)
        let ramp: Int = max(1, limit * 45 / 100)
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        var inked: Int = 0
        for y in 0..<height {
            let row = y * rowBytes
            for x in 0..<width {
                let i = row + x * 4
                let lum: Int = (Int(pixels[i]) * 299 + Int(pixels[i + 1]) * 587 + Int(pixels[i + 2]) * 114) / 1000
                var alpha: Int = 0
                if lum < limit { alpha = min(255, (limit - lum) * 255 / ramp) }
                pixels[i] = 0
                pixels[i + 1] = 0
                pixels[i + 2] = 0
                pixels[i + 3] = UInt8(alpha)
                if alpha > 60 {
                    inked += 1
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }
        // No ink, or more ink than paper: not a signature on paper.
        if maxX < 0 || inked < 20 || inked * 100 / (width * height) > 45 { return nil }
        let margin: Int = 12
        let left: Int = max(0, minX - margin)
        let top: Int = max(0, minY - margin)
        let right: Int = min(width - 1, maxX + margin)
        let bottom: Int = min(height - 1, maxY + margin)
        let crop = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        guard let whole = ctx.makeImage(), let cut = whole.cropping(to: crop) else { return nil }
        return UIImage(cgImage: cut)
    }

    /// An invented photo of a signature on off-white paper, for test runs.
    static func samplePhoto() -> UIImage {
        let size = CGSize(width: 900, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor(white: 0.93, alpha: 1).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            let path = UIBezierPath()
            path.lineWidth = 9
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.move(to: CGPoint(x: 220, y: 380))
            path.addCurve(to: CGPoint(x: 420, y: 240), controlPoint1: CGPoint(x: 260, y: 180), controlPoint2: CGPoint(x: 360, y: 420))
            path.addCurve(to: CGPoint(x: 680, y: 330), controlPoint1: CGPoint(x: 500, y: 120), controlPoint2: CGPoint(x: 560, y: 430))
            UIColor(red: 0.08, green: 0.10, blue: 0.25, alpha: 1).setStroke()
            path.stroke()
        }
    }
}

/// A picture on a PDF page. PDFKit calls `draw` when it shows the page and when it writes the file, and stores
/// what was drawn as the look of the stamp.
final class SignaturePhotoAnnotation: PDFAnnotation {
    var picture: CGImage?

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        guard let picture else { return }
        context.saveGState()
        context.draw(picture, in: bounds)
        context.restoreGState()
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

    /// Puts a signature picture (a transparent PNG) onto a page, as a stamp annotation. Same fractions as `stamp`.
    static func stampPhoto(pdf: Data, pageIndex: Int, png: Data,
                           xFrac: CGFloat = 0.55, yFrac: CGFloat = 0.08, widthFrac: CGFloat = 0.35) throws -> Data {
        let document = try PDFOpen.document(pdf)
        guard let picture = UIImage(data: png)?.cgImage, picture.width > 0, picture.height > 0 else { throw StampError.nothingDrawn }
        let index: Int = min(max(pageIndex, 0), document.pageCount - 1)
        guard let page = document.page(at: index) else { throw StampError.failed }
        let box = page.bounds(for: .mediaBox)
        let w: CGFloat = box.width * widthFrac
        let h: CGFloat = w * CGFloat(picture.height) / CGFloat(picture.width)
        let rect = CGRect(x: box.minX + box.width * xFrac, y: box.minY + box.height * yFrac, width: w, height: h)
        let annotation = SignaturePhotoAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
        annotation.picture = picture
        annotation.userName = "Signature"
        page.addAnnotation(annotation)
        guard let data = document.dataRepresentation() else { throw StampError.failed }
        return data
    }

    /// `stampPhoto`, written as "signed_<time>.pdf" into the exports folder.
    static func stampPhotoFile(pdfURL: URL, pageIndex: Int, png: Data,
                               xFrac: CGFloat = 0.55, yFrac: CGFloat = 0.08, widthFrac: CGFloat = 0.35) throws -> URL {
        let source = try Data(contentsOf: pdfURL)
        let data = try stampPhoto(pdf: source, pageIndex: pageIndex, png: png, xFrac: xFrac, yFrac: yFrac, widthFrac: widthFrac)
        let out = AppPaths.exportFile("signed_\(AppPaths.now()).pdf")
        try data.write(to: out, options: .atomic)
        return out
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
