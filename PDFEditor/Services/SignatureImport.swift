import CoreGraphics
import PDFKit
import UIKit

/// Turns a picture of a signature (a photo, a scan or a PDF page) into the same strokes a
/// hand-drawn signature has, so it is stored, placed and written into PDFs the same way.
/// Everything happens on the iPhone.
enum SignatureImport {
    /// Width of the working picture in points of the signature canvas.
    static let workWidth = 320
    /// Width of the finer picture the outline of the ink is followed on.
    static let traceWidth = 640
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
        guard let ink = inkMask(gray: gray), isOnPaper(ink: ink, gray: gray, width: width) else { return nil }
        // It is a signature. Its shape comes from a finer picture, so that curves stay smooth.
        let fineHeight: Int = max(16, Int((CGFloat(traceWidth) * CGFloat(height) / CGFloat(width)).rounded()))
        if let fine = grayPixels(of: image, width: traceWidth, height: fineHeight), let parts = split(gray: fine) {
            let smooth = smoothStrokes(gray: fine, split: parts, width: traceWidth, height: fineHeight)
            if let signature = SavedSignature.trimmed(strokes: smooth) { return signature }
        }
        return SavedSignature.trimmed(strokes: strokes(ink: ink, width: width, height: height))
    }

    // MARK: Smooth outlines

    /// The ink as closed outlines, drawn just inside its edge, and short lines that fill what is wider than a pen.
    static func smoothStrokes(gray: [UInt8], split: (level: Int, lightInk: Bool), width: Int, height: Int) -> [[CGPoint]] {
        guard width > 2, height > 2, gray.count == width * height else { return [] }
        let sign: Double = split.lightInk ? 1 : -1
        let field: [Double] = gray.map { sign * (Double($0) - (Double(split.level) + 0.5)) }
        var result: [[CGPoint]] = []
        for loop in outlines(field: field, width: width, height: height) where loop.count >= 10 {
            let line = inset(smoothed(loop), by: 1)
            var kept = line.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element }
            if let first = kept.first { kept.append(first) }
            if kept.count > 3 { result.append(kept) }
        }
        guard !result.isEmpty else { return [] }
        var inner = [Bool](repeating: false, count: field.count)
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let at = y * width + x
                inner[at] = field[at] > 0 && field[at - 1] > 0 && field[at + 1] > 0 && field[at - width] > 0 && field[at + width] > 0
            }
        }
        // A run ends at the middle of its last pixel, well inside the outline.
        for run in strokes(ink: inner, width: width, height: height) where run[1].x - run[0].x >= 2 {
            result.append([run[0], CGPoint(x: run[1].x - 1, y: run[1].y)])
        }
        return result
    }

    /// Every closed line along which `field` changes sign, found between the pixels, the positive side on the
    /// left of the way along it. Outside the picture there is no ink. Pure, tested.
    static func outlines(field: [Double], width: Int, height: Int) -> [[CGPoint]] {
        guard width > 0, height > 0, field.count == width * height else { return [] }
        let wide = width + 2, high = height + 2
        func value(_ x: Int, _ y: Int) -> Double {
            guard x > 0, y > 0, x <= width, y <= height else { return -1 }
            return field[(y - 1) * width + x - 1]
        }
        var next: [Int: Int] = [:]
        var points: [Int: CGPoint] = [:]
        for y in 0..<(high - 1) {
            for x in 0..<(wide - 1) {
                let corners = [(x, y), (x + 1, y), (x + 1, y + 1), (x, y + 1)]
                let values = corners.map { value($0.0, $0.1) }
                let inside = values.map { $0 > 0 }
                if inside.allSatisfy({ $0 }) || !inside.contains(true) { continue }
                // Edges between the corners: top, right, bottom, left. Neighbouring squares share their numbers.
                let edges = [2 * (y * wide + x), 2 * (y * wide + x + 1) + 1, 2 * ((y + 1) * wide + x), 2 * (y * wide + x) + 1]
                for edge in 0..<4 where !inside[edge] && inside[(edge + 1) % 4] {
                    var end = (edge + 1) % 4
                    while inside[(end + 1) % 4] { end = (end + 1) % 4 }
                    for side in [edge, end] where points[edges[side]] == nil {
                        let a = values[side], b = values[(side + 1) % 4]
                        let part = a / (a - b)
                        let from = corners[side], to = corners[(side + 1) % 4]
                        points[edges[side]] = CGPoint(x: Double(from.0 - 1) + part * Double(to.0 - from.0),
                                                      y: Double(from.1 - 1) + part * Double(to.1 - from.1))
                    }
                    next[edges[edge]] = edges[end]
                }
            }
        }
        var loops: [[CGPoint]] = []
        for start in next.keys.sorted() {
            guard next[start] != nil else { continue }
            var loop: [CGPoint] = []
            var here = start
            while let following = next.removeValue(forKey: here) {
                if let point = points[here] { loop.append(point) }
                here = following
            }
            loops.append(loop)
        }
        return loops
    }

    /// Takes the pixel steps out of a closed line. Pure, tested.
    static func smoothed(_ loop: [CGPoint]) -> [CGPoint] {
        let count = loop.count
        guard count >= 5 else { return loop }
        return (0..<count).map { index in
            var x: CGFloat = 0, y: CGFloat = 0
            for step in -2...2 {
                let point = loop[(index + step + count) % count]
                x += point.x
                y += point.y
            }
            return CGPoint(x: x / 5, y: y / 5)
        }
    }

    /// The closed line moved towards its left, where the ink is, so that the width of the pen does not make it fatter.
    static func inset(_ loop: [CGPoint], by distance: CGFloat) -> [CGPoint] {
        let count = loop.count
        guard count >= 5 else { return loop }
        return (0..<count).map { index in
            let before = loop[(index - 2 + count) % count], after = loop[(index + 2) % count]
            let dx: CGFloat = after.x - before.x, dy: CGFloat = after.y - before.y
            let length: CGFloat = max(hypot(dx, dy), 0.001)
            return CGPoint(x: loop[index].x + dy / length * distance, y: loop[index].y - dx / length * distance)
        }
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
        guard let parts = split(gray: gray) else { return nil }
        return gray.map { (Int($0) <= parts.level) != parts.lightInk }
    }

    /// The grey level between ink and paper, and whether the ink is the lighter of the two.
    static func split(gray: [UInt8]) -> (level: Int, lightInk: Bool)? {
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
        var lightInk = false
        var share = Double(darkCount) / Double(total)
        if share > 0.5 {
            lightInk = true
            share = 1 - share
        }
        guard share >= 0.002, share <= 0.3 else { return nil }
        return (level: threshold, lightInk: lightInk)
    }

    /// Around a signature there is plain paper. A photo of flowers or a street has neither: little is left
    /// free of "ink", and that is full of detail. Lined paper and shadows are fine. Tested.
    static func isOnPaper(ink: [Bool], gray: [UInt8], width: Int) -> Bool {
        guard width > 1, ink.count == gray.count, gray.count >= width * 2 else { return false }
        let height = gray.count / width
        var near = [Bool](repeating: false, count: gray.count) // ink and its soft edges
        for y in 0..<height {
            for x in 0..<width where ink[y * width + x] {
                for row in max(0, y - 3)...min(height - 1, y + 3) {
                    for column in max(0, x - 3)...min(width - 1, x + 3) { near[row * width + column] = true }
                }
            }
        }
        var paper = 0, rough = 0
        for y in 0..<(height - 1) {
            for x in 0..<(width - 1) where !near[y * width + x] {
                paper += 1
                let here = Int(gray[y * width + x])
                if abs(here - Int(gray[y * width + x + 1])) > 12 || abs(here - Int(gray[(y + 1) * width + x])) > 12 { rough += 1 }
            }
        }
        // A picture cut close around thick strokes shows little paper: only detail in it speaks against it.
        if Double(paper) >= 0.7 * Double(gray.count) { return true }
        return Double(rough) <= 0.15 * Double(max(paper, 1))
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
