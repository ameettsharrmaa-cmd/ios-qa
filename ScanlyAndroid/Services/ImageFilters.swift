import UIKit

enum ScanFilter: String, CaseIterable, Identifiable {
    case original
    case grayscale
    case magicColor
    case bwSharp
    case bwClean

    var id: String { rawValue }

    var label: String {
        switch self {
        case .original: return "Original"
        case .grayscale: return "Grayscale"
        case .magicColor: return "Magic Color"
        case .bwSharp: return "B&W Sharp"
        case .bwClean: return "B&W Clean"
        }
    }
}

/// A 4x5 colour matrix with the same layout and maths as Android's ColorMatrix:
/// rows R, G, B, A; columns r, g, b, a, offset (0...255 scale).
struct ScanColorMatrix: Equatable {
    var array: [Float] = [
        1, 0, 0, 0, 0,
        0, 1, 0, 0, 0,
        0, 0, 1, 0, 0,
        0, 0, 0, 1, 0,
    ]

    init() {}

    init(_ values: [Float]) {
        precondition(values.count == 20)
        array = values
    }

    mutating func setSaturation(_ sat: Float) {
        let inv: Float = 1 - sat
        let r: Float = 0.213 * inv
        let g: Float = 0.715 * inv
        let b: Float = 0.072 * inv
        array = [
            r + sat, g, b, 0, 0,
            r, g + sat, b, 0, 0,
            r, g, b + sat, 0, 0,
            0, 0, 0, 1, 0,
        ]
    }

    /// The result applies this matrix first and `post` after it.
    mutating func postConcat(_ post: ScanColorMatrix) {
        let a = post.array
        let b = array
        var out = [Float](repeating: 0, count: 20)
        for row in 0..<4 {
            let base = row * 5
            for col in 0..<4 {
                var sum: Float = 0
                for k in 0..<4 {
                    sum += a[base + k] * b[k * 5 + col]
                }
                out[base + col] = sum
            }
            var offset: Float = a[base + 4]
            for k in 0..<4 {
                offset += a[base + k] * b[k * 5 + 4]
            }
            out[base + 4] = offset
        }
        array = out
    }

    static func contrast(_ contrast: Float, brightness: Float) -> ScanColorMatrix {
        let translate: Float = (1 - contrast) * 127.5 + brightness
        return ScanColorMatrix([
            contrast, 0, 0, 0, translate,
            0, contrast, 0, 0, translate,
            0, 0, contrast, 0, translate,
            0, 0, 0, 1, 0,
        ])
    }

    /// The matrix applied to one opaque colour (0...255 each), clamped.
    func applied(to rgb: [Int]) -> [Int] {
        let m = array
        let r = Float(rgb[0])
        let g = Float(rgb[1])
        let b = Float(rgb[2])
        let a: Float = 255
        let nr: Float = m[0] * r + m[1] * g + m[2] * b + m[3] * a + m[4]
        let ng: Float = m[5] * r + m[6] * g + m[7] * b + m[8] * a + m[9]
        let nb: Float = m[10] * r + m[11] * g + m[12] * b + m[13] * a + m[14]
        return [Int(min(max(nr, 0), 255)), Int(min(max(ng, 0), 255)), Int(min(max(nb, 0), 255))]
    }
}

/// Colour-matrix scan filters and rotation. All picture work must run off the main thread
/// (see `applyToFile` and `rotateFile`, which the screens call from a detached task).
enum ImageFilters {
    static let jpegQuality: CGFloat = 0.92

    static func colorMatrixFor(_ filter: ScanFilter) -> ScanColorMatrix? {
        switch filter {
        case .original:
            return nil
        case .grayscale:
            var m = ScanColorMatrix()
            m.setSaturation(0)
            return m
        case .magicColor:
            var m = ScanColorMatrix()
            m.setSaturation(1.35)
            m.postConcat(ScanColorMatrix.contrast(1.25, brightness: 10))
            return m
        case .bwSharp:
            var m = ScanColorMatrix()
            m.setSaturation(0)
            m.postConcat(ScanColorMatrix.contrast(2.4, brightness: -30))
            return m
        case .bwClean:
            var m = ScanColorMatrix()
            m.setSaturation(0)
            m.postConcat(ScanColorMatrix.contrast(1.6, brightness: 40))
            return m
        }
    }

    /// Size in pixels, as shown (the photo's rotation tag applied).
    static func pixelSize(of image: UIImage) -> CGSize {
        CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
    }

    private static func format() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return format
    }

    /// The same picture as plain upright pixels, one pixel per point, without transparency.
    static func upright(_ image: UIImage) -> UIImage {
        let size = pixelSize(of: image)
        guard size.width >= 1, size.height >= 1 else { return image }
        let rect = CGRect(origin: .zero, size: size)
        return UIGraphicsImageRenderer(size: size, format: format()).image { ctx in
            UIColor.white.setFill()
            ctx.fill(rect)
            image.draw(in: rect)
        }
    }

    static func jpegData(_ image: UIImage) -> Data? {
        image.jpegData(compressionQuality: jpegQuality)
    }

    /// Returns `source` itself for the Original filter.
    static func apply(_ source: UIImage, filter: ScanFilter) -> UIImage {
        guard let matrix = colorMatrixFor(filter) else { return source }
        guard let cg = upright(source).cgImage else { return source }
        let width: Int = cg.width
        let height: Int = cg.height
        guard width > 0, height > 0 else { return source }
        let bytesPerRow: Int = width * 4
        var buffer = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.premultipliedLast.rawValue
        let m = matrix.array
        let result: CGImage? = buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) -> CGImage? in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return nil }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            let pixels = raw.bindMemory(to: UInt8.self)
            let count: Int = width * height
            var offset = 0
            for _ in 0..<count {
                let r = Float(pixels[offset])
                let g = Float(pixels[offset + 1])
                let b = Float(pixels[offset + 2])
                let nr: Float = m[0] * r + m[1] * g + m[2] * b + m[3] * 255 + m[4]
                let ng: Float = m[5] * r + m[6] * g + m[7] * b + m[8] * 255 + m[9]
                let nb: Float = m[10] * r + m[11] * g + m[12] * b + m[13] * 255 + m[14]
                pixels[offset] = UInt8(min(max(nr, 0), 255))
                pixels[offset + 1] = UInt8(min(max(ng, 0), 255))
                pixels[offset + 2] = UInt8(min(max(nb, 0), 255))
                offset += 4
            }
            return context.makeImage()
        }
        guard let result else { return source }
        return UIImage(cgImage: result, scale: 1, orientation: .up)
    }

    /// Clockwise rotation. Returns `source` itself when the angle is a whole turn.
    static func rotate(_ source: UIImage, degrees: CGFloat) -> UIImage {
        if degrees.truncatingRemainder(dividingBy: 360) == 0 { return source }
        let size = pixelSize(of: source)
        let radians: CGFloat = degrees * CGFloat.pi / 180
        let box = CGRect(origin: .zero, size: size).applying(CGAffineTransform(rotationAngle: radians))
        let newSize = CGSize(width: box.width.rounded(), height: box.height.rounded())
        guard newSize.width >= 1, newSize.height >= 1 else { return source }
        return UIGraphicsImageRenderer(size: newSize, format: format()).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: newSize))
            let cg = ctx.cgContext
            cg.translateBy(x: newSize.width / 2, y: newSize.height / 2)
            cg.rotate(by: radians)
            source.draw(in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        }
    }

    /// Applies the filter to the page file in place (JPEG, quality 92).
    static func applyToFile(_ url: URL, filter: ScanFilter) {
        guard let source = UIImage(contentsOfFile: url.path) else { return }
        let filtered = apply(source, filter: filter)
        guard let data = jpegData(filtered) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    // MARK: Editing a page (filters can be changed and undone)

    /// The page as it was before any filter, kept beside the page file ("x.jpg" -> "x.base.jpg").
    static func baseURL(for url: URL) -> URL {
        url.deletingPathExtension().appendingPathExtension("base.jpg")
    }

    /// Keeps the unfiltered picture the first time a page is edited.
    static func ensureBase(_ url: URL) {
        let base = baseURL(for: url)
        if !FileManager.default.fileExists(atPath: base.path) {
            try? FileManager.default.copyItem(at: url, to: base)
        }
    }

    static func removeBase(_ url: URL) {
        try? FileManager.default.removeItem(at: baseURL(for: url))
    }

    /// The editor's filter: always made from the unfiltered picture, so filters do not pile up and
    /// "Original" brings the page back. Returns false when the picture cannot be read or written.
    @discardableResult
    static func editFilter(_ url: URL, filter: ScanFilter) -> Bool {
        ensureBase(url)
        let base = baseURL(for: url)
        guard let source = UIImage(contentsOfFile: base.path) ?? UIImage(contentsOfFile: url.path) else { return false }
        let filtered = filter == .original ? source : apply(source, filter: filter)
        guard let data = jpegData(filtered) else { return false }
        return (try? data.write(to: url, options: [.atomic])) != nil
    }

    /// The editor's rotation: the page and its unfiltered picture turn together.
    static func editRotate(_ url: URL, degrees: CGFloat) {
        ensureBase(url)
        rotateFile(baseURL(for: url), degrees: degrees)
        rotateFile(url, degrees: degrees)
    }

    static func rotateFile(_ url: URL, degrees: CGFloat) {
        guard let source = UIImage(contentsOfFile: url.path) else { return }
        let rotated = rotate(source, degrees: degrees)
        guard let data = jpegData(upright(rotated)) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
