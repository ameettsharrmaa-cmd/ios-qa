import Foundation
import CoreGraphics

/// Sharpness check: variance of the Laplacian over a small grayscale thumbnail.
/// Sharp photos have strong edges (high variance); blurry ones are smooth (low variance).
enum BlurDetector {

    /// Below this variance (on a ~160px grayscale thumbnail) a photo is flagged as blurry.
    static let blurryThreshold: Double = 60

    /// Pure function over 8-bit grayscale pixels, row-major. Unit-tested.
    static func laplacianVariance(gray: [UInt8], width: Int, height: Int) -> Double {
        guard width >= 3, height >= 3, gray.count >= width * height else { return 0 }
        var sum = 0.0, sumSq = 0.0
        var n = 0.0
        for y in 1..<(height - 1) {
            let row = y * width
            for x in 1..<(width - 1) {
                let c = Int(gray[row + x])
                let lap = Int(gray[row + x - 1]) + Int(gray[row + x + 1])
                    + Int(gray[row - width + x]) + Int(gray[row + width + x]) - 4 * c
                let v = Double(lap)
                sum += v
                sumSq += v * v
                n += 1
            }
        }
        guard n > 0 else { return 0 }
        let mean = sum / n
        return sumSq / n - mean * mean
    }

    static func isBlurry(variance: Double) -> Bool { variance < blurryThreshold }

    /// Renders a CGImage into 8-bit grayscale (max 160px on the long side) and scores it.
    static func variance(of image: CGImage) -> Double? {
        let scale = min(1.0, 160.0 / Double(max(image.width, image.height)))
        let w = max(3, Int(Double(image.width) * scale))
        let h = max(3, Int(Double(image.height) * scale))
        var pixels = [UInt8](repeating: 0, count: w * h)
        let ok: Bool = pixels.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? laplacianVariance(gray: pixels, width: w, height: h) : nil
    }
}
