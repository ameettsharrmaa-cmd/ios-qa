import UIKit

/// The signature picture: drawn strokes turned into a transparent PNG, and that picture put on a page.
enum SignatureRenderer {
    /// Stroke width in pixels of the saved picture, as on Android.
    static let strokeWidth: CGFloat = 8
    /// Pixels per point of the drawing box.
    static let pixelsPerPoint: CGFloat = 3

    /// The ink's bounding box with a margin of two stroke widths, kept inside the canvas. Whole pixels.
    static func inkBounds(strokes: [[CGPoint]], canvas: CGSize) -> CGRect? {
        let inked = strokes.filter { !$0.isEmpty }
        guard !inked.isEmpty, canvas.width > 0, canvas.height > 0 else { return nil }
        let margin: CGFloat = strokeWidth * 2
        var minX = CGFloat.greatestFiniteMagnitude
        var minY = CGFloat.greatestFiniteMagnitude
        var maxX: CGFloat = 0
        var maxY: CGFloat = 0
        for points in inked {
            for p in points {
                minX = min(minX, p.x)
                minY = min(minY, p.y)
                maxX = max(maxX, p.x)
                maxY = max(maxY, p.y)
            }
        }
        let left: CGFloat = max(0, (minX - margin).rounded())
        let top: CGFloat = max(0, (minY - margin).rounded())
        let right: CGFloat = min(canvas.width.rounded(.down), (maxX + margin).rounded())
        let bottom: CGFloat = min(canvas.height.rounded(.down), (maxY + margin).rounded())
        guard right - left > 0, bottom - top > 0 else { return nil }
        return CGRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// A photo of a signature on paper: the paper becomes transparent, the ink black, cut to the ink.
    /// Nil when the picture has no clear ink (blank, or dark all over).
    static func fromPhoto(_ image: UIImage, maxSide: CGFloat = 1400) -> UIImage? {
        guard let source = ImageFilters.upright(image).cgImage else { return nil }
        let longest = CGFloat(max(source.width, source.height))
        if longest < 8 { return nil }
        let scale: CGFloat = min(1, maxSide / longest)
        let width: Int = max(1, Int(CGFloat(source.width) * scale))
        let height: Int = max(1, Int(CGFloat(source.height) * scale))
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

    /// Black strokes on a transparent picture, cut to the ink. `strokes` and `canvas` are in pixels.
    static func render(strokes: [[CGPoint]], canvas: CGSize) -> UIImage? {
        let inked = strokes.filter { !$0.isEmpty }
        guard !inked.isEmpty, canvas.width > 0, canvas.height > 0 else { return nil }
        let crop = inkBounds(strokes: inked, canvas: canvas) ?? CGRect(origin: .zero, size: canvas)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: crop.size, format: format).image { _ in
            let path = UIBezierPath()
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            for points in inked {
                guard let first = points.first else { continue }
                path.move(to: CGPoint(x: first.x - crop.minX, y: first.y - crop.minY))
                if points.count == 1 {
                    path.addLine(to: CGPoint(x: first.x + 1 - crop.minX, y: first.y + 1 - crop.minY))
                } else {
                    for p in points.dropFirst() {
                        path.addLine(to: CGPoint(x: p.x - crop.minX, y: p.y - crop.minY))
                    }
                }
            }
            UIColor.black.setStroke()
            path.stroke()
        }
    }

    /// Where the signature goes on the page, in page pixels.
    static func destination(pageSize: CGSize, signatureSize: CGSize,
                            centerXNorm: CGFloat, centerYNorm: CGFloat, widthFraction: CGFloat) -> CGRect {
        guard signatureSize.width > 0 else { return .zero }
        let targetWidth: CGFloat = widthFraction * pageSize.width
        let targetHeight: CGFloat = targetWidth * signatureSize.height / signatureSize.width
        let centerX: CGFloat = centerXNorm * pageSize.width
        let centerY: CGFloat = centerYNorm * pageSize.height
        return CGRect(x: centerX - targetWidth / 2, y: centerY - targetHeight / 2, width: targetWidth, height: targetHeight)
    }

    /// The page with the signature drawn into it.
    static func bake(page: UIImage, signature: UIImage,
                     centerXNorm: CGFloat, centerYNorm: CGFloat, widthFraction: CGFloat) -> UIImage {
        let pageSize = ImageFilters.pixelSize(of: page)
        let dest = destination(pageSize: pageSize, signatureSize: ImageFilters.pixelSize(of: signature),
                               centerXNorm: centerXNorm, centerYNorm: centerYNorm, widthFraction: widthFraction)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: pageSize, format: format).image { _ in
            page.draw(in: CGRect(origin: .zero, size: pageSize))
            signature.draw(in: dest)
        }
    }

    /// Bakes the saved signature into the page file (JPEG, quality 92). False when a file is missing.
    static func applyToFile(page: URL, signature: URL,
                            centerXNorm: CGFloat, centerYNorm: CGFloat, widthFraction: CGFloat) -> Bool {
        guard let pageImage = UIImage(contentsOfFile: page.path),
              let signatureImage = UIImage(contentsOfFile: signature.path) else { return false }
        let baked = bake(page: pageImage, signature: signatureImage,
                         centerXNorm: centerXNorm, centerYNorm: centerYNorm, widthFraction: widthFraction)
        guard let data = ImageFilters.jpegData(baked) else { return false }
        do {
            try data.write(to: page, options: [.atomic])
            return true
        } catch {
            return false
        }
    }
}

/// The maths of the placing mode in the page editor.
enum SignaturePlacement {
    /// The rectangle of a picture shown "fit" inside a container.
    static func fittedImageRect(container: CGSize, image: CGSize?) -> CGRect? {
        guard let image, image.width > 0, image.height > 0, container.width > 0, container.height > 0 else { return nil }
        let scale: CGFloat = min(container.width / image.width, container.height / image.height)
        let width: CGFloat = image.width * scale
        let height: CGFloat = image.height * scale
        let left: CGFloat = (container.width - width) / 2
        let top: CGFloat = (container.height - height) / 2
        return CGRect(x: left, y: top, width: width, height: height)
    }

    struct Normalized: Equatable {
        let centerX: CGFloat
        let centerY: CGFloat
        let widthFraction: CGFloat
    }

    private static func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        min(max(value, low), high)
    }

    /// Screen position of the signature (offset from the container's centre, zoom) as fractions of the page.
    static func normalized(container: CGSize, fitted: CGRect, offset: CGSize, scale: CGFloat) -> Normalized {
        let centerX: CGFloat = container.width / 2 + offset.width
        let centerY: CGFloat = container.height / 2 + offset.height
        let baseWidth: CGFloat = fitted.width * 0.4
        return Normalized(centerX: clamp((centerX - fitted.minX) / fitted.width, 0, 1),
                          centerY: clamp((centerY - fitted.minY) / fitted.height, 0, 1),
                          widthFraction: clamp(baseWidth * scale / fitted.width, 0.05, 1))
    }
}
