import XCTest
import CoreGraphics
@testable import ClearSpace

/// Measures real Vision feature-print distances and blur scores on the iOS version under test,
/// so thresholds are based on data, not guesses. Prints a report into the test log.
final class CalibrationTests: XCTestCase {

    private let space = CGColorSpace(name: CGColorSpace.sRGB)!

    /// Same kind of synthetic scene the CI sample photos use.
    private func scene(seed: Int, shift: CGFloat = 0, brighten: CGFloat = 0, w: Int = 1200, h: Int = 900) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        var rng = UInt64(seed * 7919 + 17)
        func rand() -> CGFloat {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((rng >> 33) % 10_000) / 10_000
        }
        func color() -> CGColor {
            CGColor(red: min(1, rand() + brighten), green: min(1, rand() + brighten), blue: min(1, rand() + brighten), alpha: 1)
        }
        ctx.setFillColor(color())
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for _ in 0..<14 {
            ctx.setFillColor(color())
            let rect = CGRect(x: rand() * CGFloat(w) + shift, y: rand() * CGFloat(h) + shift,
                              width: 80 + rand() * 400, height: 80 + rand() * 400)
            if rand() > 0.5 { ctx.fillEllipse(in: rect) } else { ctx.fill(rect) }
        }
        return ctx.makeImage()!
    }

    private func resized(_ image: CGImage, _ w: Int, _ h: Int) -> CGImage {
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()!
    }

    /// Mirrors the app: hash of a 160px thumbnail.
    private func hash(of image: CGImage) -> UInt64 {
        PerceptualHash.dHash(of: resized(image, 160, 120))!
    }

    func testHashSeparatesNearDuplicatesFromDifferentPhotos() {
        let seeds = Array(0..<12)
        let originals = seeds.map { hash(of: scene(seed: $0)) }
        let variants = seeds.map { hash(of: scene(seed: $0, shift: 6, brighten: 0.03)) }

        let dup = seeds.map { PerceptualHash.distance(originals[$0], variants[$0]) }
        var diff: [Int] = []
        for i in seeds { for j in seeds where j > i { diff.append(PerceptualHash.distance(originals[i], originals[j])) } }

        Swift.print("CALIBRATION dhash dup=\(dup) dupMax=\(dup.max()!) diffMin=\(diff.min()!) diffMedian=\(diff.sorted()[diff.count / 2]) threshold=\(PerceptualHash.similarMaxBits)")
        XCTAssertLessThanOrEqual(dup.max()!, PerceptualHash.similarMaxBits, "Near-duplicates would be missed")
        XCTAssertGreaterThan(diff.min()!, PerceptualHash.similarMaxBits, "Different photos would be grouped")
    }

    func testBlurScoreSeparatesSharpFromBlurry() {
        let sharp = (0..<6).map { BlurDetector.variance(of: resized(scene(seed: 300 + $0), 160, 120))! }
        let blurry = (0..<6).map { seed -> Double in
            let soft = resized(resized(scene(seed: 300 + seed), 40, 30), 1200, 900)
            return BlurDetector.variance(of: resized(soft, 160, 120))!
        }
        Swift.print("CALIBRATION blur sharpMin=\(String(format: "%.1f", sharp.min()!)) blurryMax=\(String(format: "%.1f", blurry.max()!)) threshold=\(BlurDetector.blurryThreshold)")
        XCTAssertLessThan(blurry.max()!, BlurDetector.blurryThreshold)
        XCTAssertGreaterThan(sharp.min()!, BlurDetector.blurryThreshold)
    }
}
