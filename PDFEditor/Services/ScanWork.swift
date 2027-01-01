import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import Vision

/// The corners of the paper in a photo, as parts of the photo (0...1, origin top left).
struct ScanCorners: Equatable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    static let whole = ScanCorners(topLeft: .zero, topRight: CGPoint(x: 1, y: 0), bottomRight: CGPoint(x: 1, y: 1), bottomLeft: CGPoint(x: 0, y: 1))

    var points: [CGPoint] {
        get { [topLeft, topRight, bottomRight, bottomLeft] }
        set {
            guard newValue.count == 4 else { return }
            topLeft = newValue[0]; topRight = newValue[1]; bottomRight = newValue[2]; bottomLeft = newValue[3]
        }
    }

    /// Share of the photo inside the corners.
    var area: CGFloat {
        let p = points
        var sum: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4]
            sum += a.x * b.y - b.x * a.y
        }
        return abs(sum) / 2
    }

    /// Most corners on the edge of the photo and yet only a part of it: a strip of the table, not a sheet. Pure, tested.
    var looksLikePaper: Bool {
        let onEdge = points.filter { min($0.x, $0.y) < 0.01 || max($0.x, $0.y) > 0.99 }.count
        return isUsable && area > 0.12 && (onEdge < 3 || area > 0.6)
    }

    /// A touch smaller, so that no line of the table stays at the edge of the page.
    var trimmed: ScanCorners {
        let middle = CGPoint(x: points.map(\.x).reduce(0, +) / 4, y: points.map(\.y).reduce(0, +) / 4)
        var inner = self
        inner.points = points.map { CGPoint(x: $0.x + (middle.x - $0.x) * 0.015, y: $0.y + (middle.y - $0.y) * 0.015) }
        return inner
    }

    /// The corners go round in one direction and hold some paper; otherwise straightening gives nonsense. Pure, tested.
    var isUsable: Bool {
        let p = points
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
            if (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) <= 0 { return false }
        }
        return area > 0.02
    }
}

/// How a scanned page looks.
enum ScanLook: String, CaseIterable, Identifiable {
    case clean = "Clean", original = "Original", grey = "Gray", blackWhite = "Black & White"
    var id: String { rawValue }
}

/// One page of a scan: the photo as it was taken and what was done to it.
struct ScanPage: Identifiable {
    let id = UUID()
    let photo: UIImage
    var corners: ScanCorners
    var quarterTurns = 0
    var look = ScanLook.clean
    /// The finished page.
    var picture: UIImage
}

/// The work on the photos. Everything happens on the iPhone.
enum ScanWork {
    private static let context = CIContext()

    /// The photo upright and no larger than a page needs.
    static func upright(_ photo: UIImage, longest: CGFloat = 2600) -> UIImage {
        let size = CGSize(width: photo.size.width * photo.scale, height: photo.size.height * photo.scale)
        let scale = min(1, longest / max(size.width, size.height, 1))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let fit = CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded()))
        return UIGraphicsImageRenderer(size: fit, format: format).image { _ in photo.draw(in: CGRect(origin: .zero, size: fit)) }
    }

    /// Finds the paper. Nil when there is none: then the whole photo is the page.
    static func paper(in photo: UIImage) -> ScanCorners? {
        guard let image = photo.cgImage else { return nil }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        let document = VNDetectDocumentSegmentationRequest()
        try? handler.perform([document])
        if let found = corners(document.results?.first) { return found }
        let shape = VNDetectRectanglesRequest()
        shape.minimumSize = 0.35
        shape.minimumAspectRatio = 0.4
        shape.minimumConfidence = 0.6
        try? handler.perform([shape])
        return corners(shape.results?.first)
    }

    static func corners(_ seen: VNRectangleObservation?) -> ScanCorners? {
        guard let seen, seen.confidence > 0.5 else { return nil }
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(1 - p.y, 0), 1)) }
        let found = ScanCorners(topLeft: flip(seen.topLeft), topRight: flip(seen.topRight), bottomRight: flip(seen.bottomRight), bottomLeft: flip(seen.bottomLeft))
        return found.looksLikePaper ? found : nil
    }

    /// The finished page: straightened, turned and in the chosen look.
    static func render(_ photo: UIImage, corners: ScanCorners, quarterTurns: Int, look: ScanLook) -> UIImage {
        guard let start = photo.cgImage else { return photo }
        var image = CIImage(cgImage: start)
        let w = image.extent.width, h = image.extent.height
        if corners != .whole, corners.isUsable {
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * w, y: (1 - p.y) * h) }
            let flat = CIFilter.perspectiveCorrection()
            flat.inputImage = image
            flat.topLeft = at(corners.topLeft)
            flat.topRight = at(corners.topRight)
            flat.bottomRight = at(corners.bottomRight)
            flat.bottomLeft = at(corners.bottomLeft)
            if let out = flat.outputImage, out.extent.width > 10, out.extent.height > 10 { image = out }
        }
        switch (quarterTurns % 4 + 4) % 4 {
        case 1: image = image.oriented(.right)
        case 2: image = image.oriented(.down)
        case 3: image = image.oriented(.left)
        default: break
        }
        if look == .clean || look == .blackWhite {
            let better = CIFilter.documentEnhancer()
            better.inputImage = image
            better.amount = 1
            if let out = better.outputImage, !out.extent.isInfinite, !out.extent.isEmpty { image = out }
        }
        if look == .grey || look == .blackWhite {
            let tone = CIFilter.colorControls()
            tone.inputImage = image
            tone.saturation = 0
            tone.contrast = look == .blackWhite ? 1.7 : 1.05
            tone.brightness = look == .blackWhite ? 0.08 : 0
            image = tone.outputImage ?? image
        }
        guard let done = context.createCGImage(image, from: image.extent.integral) else { return photo }
        return UIImage(cgImage: done)
    }

    /// A photo becomes a page: the paper is found, straightened and cleaned.
    static func page(from photo: UIImage) async -> ScanPage {
        await Task.detached(priority: .userInitiated) {
            let straight = upright(photo)
            let edge = paper(in: straight)?.trimmed ?? .whole
            return ScanPage(photo: straight, corners: edge, picture: render(straight, corners: edge, quarterTurns: 0, look: .clean))
        }.value
    }

    #if DEBUG
    /// A sheet of paper lying a little crooked on a dark table, for the screen tests: simulators have no camera.
    static var samplePhoto: UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600), format: format).image { ctx in
            UIColor(red: 0.28, green: 0.2, blue: 0.15, alpha: 1).setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
            ctx.cgContext.translateBy(x: 600, y: 800)
            ctx.cgContext.rotate(by: 0.06)
            UIColor(white: 0.95, alpha: 1).setFill()
            ctx.fill(CGRect(x: -450, y: -620, width: 900, height: 1240))
            ("Delivery Note" as NSString).draw(at: CGPoint(x: -370, y: -540), withAttributes: [.font: UIFont.boldSystemFont(ofSize: 64)])
            for (i, line) in ["Northwind Studio", "4 chairs, oak", "1 table, oak", "Received in good order"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: -370, y: -380 + CGFloat(i) * 90), withAttributes: [.font: UIFont.systemFont(ofSize: 44)])
            }
        }
    }
    #endif
}
