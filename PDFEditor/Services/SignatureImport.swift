import CoreGraphics
import PDFKit
import UIKit

/// Turns a picture of a signature (a photo, a scan or a PDF page) into the same strokes a
/// hand-drawn signature has, so it is stored, placed and written into PDFs the same way.
/// Everything happens on the iPhone.
enum SignatureImport {
    /// Width of the working picture in points of the signature canvas.
    static let workWidth = 320
    /// Every second row becomes strokes; the pen is a little wider than that, so the ink looks solid.
    static let rowStep = 2

    /// A signature from picture data (PNG, JPEG, HEIC...). Nil when no ink is found.
    static func signature(fromImageData data: Data) -> SavedSignature? {
        guard let image = UIImage(data: data) else { return nil }
        return signature(from: image)
    }

    /// A signature from the first page of a PDF, or from a picture file.
    static func signature(fromFile url: URL) -> SavedSignature? {
        if url.pathExtension.lowercased() == "pdf" {
            guard let page = PDFDocument(url: url)?.page(at: 0) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 0, box.height > 0 else { return nil }
            let width: CGFloat = 1000
            let size = CGSize(width: width, height: width * box.height / box.width)
            return signature(from: page.thumbnail(of: size, for: .mediaBox))
        }
        guard let data = try? Data(contentsOf: url) else { return nil }
        return signature(fromImageData: data)
    }

    static func signature(from image: UIImage) -> SavedSignature? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let width = workWidth
        let ratio: CGFloat = image.size.height / image.size.width
        let height: Int = max(8, min(480, Int((CGFloat(width) * ratio).rounded())))
        guard let gray = grayPixels(of: image, width: width, height: height) else { return nil }
        guard let ink = inkMask(gray: gray) else { return nil }
        return SavedSignature.trimmed(strokes: strokes(ink: ink, width: width, height: height))
    }

    /// The picture in 8-bit grey on white, upright, `width` x `height` pixels, top row first.
    static func grayPixels(of image: UIImage, width: Int, height: Int) -> [UInt8]? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        // Drawing a UIImage honours the way the photo was held.
        let upright = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = upright.cgImage else { return nil }
        var pixels = [UInt8](repeating: 255, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? pixels : nil
    }

    /// True where the ink is. The split between ink and paper is found from the picture itself (Otsu).
    /// Light ink on a dark background is turned around. Nil when the picture has no clear ink:
    /// almost nothing, or so much that it is a photo of something else.
    static func inkMask(gray: [UInt8]) -> [Bool]? {
        guard !gray.isEmpty else { return nil }
        var histogram = [Int](repeating: 0, count: 256)
        for value in gray { histogram[Int(value)] += 1 }
        let total = gray.count
        var sumAll = 0.0
        for level in 0..<256 { sumAll += Double(level) * Double(histogram[level]) }
        var sumBack = 0.0
        var weightBack = 0
        var best = 0.0
        var threshold = 127
        for level in 0..<256 {
            weightBack += histogram[level]
            if weightBack == 0 { continue }
            let weightFore = total - weightBack
            if weightFore == 0 { break }
            sumBack += Double(level) * Double(histogram[level])
            let meanBack = sumBack / Double(weightBack)
            let meanFore = (sumAll - sumBack) / Double(weightFore)
            let gap = meanBack - meanFore
            let between = Double(weightBack) * Double(weightFore) * gap * gap
            if between > best {
                best = between
                threshold = level
            }
        }
        // Paper and ink must really differ, or a plain page would be split at random.
        var darkSum = 0.0, darkCount = 0, lightSum = 0.0, lightCount = 0
        for value in gray {
            if Int(value) <= threshold { darkSum += Double(value); darkCount += 1 } else { lightSum += Double(value); lightCount += 1 }
        }
        guard darkCount > 0, lightCount > 0 else { return nil }
        let contrast = lightSum / Double(lightCount) - darkSum / Double(darkCount)
        guard contrast >= 40 else { return nil }
        var mask = gray.map { Int($0) <= threshold }
        var share = Double(darkCount) / Double(total)
        if share > 0.5 {
            mask = mask.map { !$0 }
            share = 1 - share
        }
        guard share >= 0.002, share <= 0.4 else { return nil }
        return mask
    }

    /// One short horizontal stroke for every run of ink on every `rowStep`-th row.
    static func strokes(ink: [Bool], width: Int, height: Int) -> [[CGPoint]] {
        guard width > 0, height > 0, ink.count == width * height else { return [] }
        var result: [[CGPoint]] = []
        var y = 0
        while y < height {
            var x = 0
            while x < width {
                if ink[y * width + x] {
                    let start = x
                    while x < width && ink[y * width + x] { x += 1 }
                    let from = CGPoint(x: CGFloat(start), y: CGFloat(y))
                    let to = CGPoint(x: CGFloat(x), y: CGFloat(y))
                    result.append([from, to])
                } else {
                    x += 1
                }
            }
            y += rowStep
        }
        return result
    }
}
