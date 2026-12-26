// Generates sample JPEGs for simulator QA: 6 distinct scenes, each with 2 near-duplicates
// (slightly shifted / brightened), plus 4 unique photos. Run on macOS:
//   swift tools/make-sample-photos.swift <outDir>
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "sample-photos"
try? FileManager.default.createDirectory(atPath: outDir, withIntermediateDirectories: true)

let w = 1200, h = 900
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func scene(seed: Int, shift: CGFloat, brighten: CGFloat) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    var rng = UInt64(seed * 7919 + 17)
    func rand() -> CGFloat {
        rng = rng &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((rng >> 33) % 10_000) / 10_000
    }
    let base = CGColor(red: min(1, rand() + brighten), green: min(1, rand() + brighten), blue: min(1, rand() + brighten), alpha: 1)
    ctx.setFillColor(base)
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    for _ in 0..<14 {
        ctx.setFillColor(CGColor(red: min(1, rand() + brighten), green: min(1, rand() + brighten), blue: min(1, rand() + brighten), alpha: 1))
        let rect = CGRect(x: rand() * CGFloat(w) + shift, y: rand() * CGFloat(h) + shift,
                          width: 80 + rand() * 400, height: 80 + rand() * 400)
        if rand() > 0.5 { ctx.fillEllipse(in: rect) } else { ctx.fill(rect) }
    }
    return ctx.makeImage()!
}

func save(_ image: CGImage, _ name: String) {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent(name)
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    CGImageDestinationFinalize(dest)
}

var n = 0
for s in 0..<6 {
    save(scene(seed: s, shift: 0, brighten: 0), String(format: "IMG_%04d.jpg", n)); n += 1
    save(scene(seed: s, shift: 6, brighten: 0.02), String(format: "IMG_%04d.jpg", n)); n += 1
    save(scene(seed: s, shift: -5, brighten: 0.04), String(format: "IMG_%04d.jpg", n)); n += 1
}
for s in 100..<104 {
    save(scene(seed: s, shift: 0, brighten: 0), String(format: "IMG_%04d.jpg", n)); n += 1
}
// Blurry shots: render tiny, then upscale with smoothing.
for s in 200..<203 {
    let sharp = scene(seed: s, shift: 0, brighten: 0)
    let small = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                          space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    small.interpolationQuality = .high
    small.draw(sharp, in: CGRect(x: 0, y: 0, width: 40, height: 30))
    let big = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    big.interpolationQuality = .high
    big.draw(small.makeImage()!, in: CGRect(x: 0, y: 0, width: w, height: h))
    save(big.makeImage()!, String(format: "IMG_%04d.jpg", n)); n += 1
}
print("wrote \(n) photos to \(outDir)")
