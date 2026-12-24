import Foundation
import CoreGraphics

/// Difference hash (dHash): a 64-bit fingerprint of an image's brightness gradients.
/// Near-duplicates (burst shots, slight shifts, re-saves, small exposure changes) differ in
/// only a few bits; unrelated photos differ in ~half of them. Deterministic on every device,
/// fast, and fully unit-testable — unlike ML feature prints, which misbehave on the simulator.
enum PerceptualHash {

    /// Hashes within this many differing bits (out of 64) are "similar".
    static let similarMaxBits = 10

    /// Pure function over a 9×8 grayscale grid (row-major, 72 values).
    static func dHash(grid: [UInt8]) -> UInt64 {
        precondition(grid.count == 72)
        var hash: UInt64 = 0
        var bit: UInt64 = 1
        for y in 0..<8 {
            for x in 0..<8 {
                if grid[y * 9 + x] > grid[y * 9 + x + 1] { hash |= bit }
                bit <<= 1
            }
        }
        return hash
    }

    static func dHash(of image: CGImage) -> UInt64? {
        var grid = [UInt8](repeating: 0, count: 72)
        let ok: Bool = grid.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: 9, height: 8, bitsPerComponent: 8,
                                      bytesPerRow: 9, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 9, height: 8))
            return true
        }
        return ok ? dHash(grid: grid) : nil
    }

    static func distance(_ a: UInt64, _ b: UInt64) -> Int { (a ^ b).nonzeroBitCount }
}
