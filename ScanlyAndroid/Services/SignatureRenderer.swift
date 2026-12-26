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
