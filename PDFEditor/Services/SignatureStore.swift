import CoreGraphics
import Foundation

/// A hand-drawn signature: strokes in a top-left-origin canvas of size `canvas`.
struct SavedSignature: Codable, Equatable {
    var strokes: [[CGPoint]]
    var canvas: CGSize

    /// Height / width, used to keep the shape while resizing.
    var aspect: CGFloat {
        guard canvas.width > 0, canvas.height > 0 else { return 0.35 }
        return canvas.height / canvas.width
    }

    /// Crops the strokes to their bounding box plus padding, so placement isn't full of empty space.
    /// Returns nil when nothing was drawn. Pure, tested.
    static func trimmed(strokes: [[CGPoint]], padding: CGFloat = 6) -> SavedSignature? {
        let drawn = strokes.filter { $0.count > 1 }
        let all = drawn.flatMap { $0 }
        guard !all.isEmpty else { return nil }
        var minX = all[0].x, maxX = all[0].x, minY = all[0].y, maxY = all[0].y
        for p in all {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let originX = minX - padding, originY = minY - padding
        let moved = drawn.map { stroke in stroke.map { CGPoint(x: $0.x - originX, y: $0.y - originY) } }
        let size = CGSize(width: max(maxX - minX, 1) + padding * 2, height: max(maxY - minY, 1) + padding * 2)
        return SavedSignature(strokes: moved, canvas: size)
    }
}

/// Keeps one saved signature on the device (UserDefaults, never synced or uploaded).
enum SignatureStore {
    static let key = "savedSignature.v1"

    static func load(_ defaults: UserDefaults = .standard) -> SavedSignature? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(SavedSignature.self, from: data)
    }

    static func save(_ signature: SavedSignature, _ defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(signature) { defaults.set(data, forKey: key) }
    }

    static func clear(_ defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
    }
}

#if DEBUG
extension SavedSignature {
    /// A smooth sample signature for screenshots. Not in Release builds.
    static var sample: SavedSignature {
        var name: [CGPoint] = []
        for i in 0...220 {
            let t = CGFloat(i) / 220
            let swing = 2 * CGFloat.pi * 5.5 * t
            let height = 34 * exp(-6 * t) + 15
            name.append(CGPoint(x: 20 + 250 * t + 12 * sin(swing), y: 58 - height * sin(swing + 0.6) - 8 * t))
        }
        var line: [CGPoint] = []
        for i in 0...40 {
            let t = CGFloat(i) / 40
            line.append(CGPoint(x: 34 + 250 * t, y: 92 - 10 * t + 5 * sin(CGFloat.pi * t)))
        }
        return trimmed(strokes: [name, line]) ?? SavedSignature(strokes: [name, line], canvas: CGSize(width: 300, height: 100))
    }
}
#endif
