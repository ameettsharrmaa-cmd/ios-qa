import PDFKit
import UIKit

/// Where a new signature starts: bottom right of the part of the page that is shown, or the free place nearest to it.
/// The user can drag it anywhere from there.
enum SignatureSpot {
    /// Which cells of a grid over the page have something in them. Row 0 is the top.
    struct InkMap {
        let columns: Int
        let rows: Int
        private let sums: [Int]

        init?(columns: Int, rows: Int, filled: [Bool]) {
            guard columns > 0, rows > 0, filled.count == columns * rows else { return nil }
            self.columns = columns
            self.rows = rows
            var sums = [Int](repeating: 0, count: (columns + 1) * (rows + 1))
            for y in 0..<rows {
                var line = 0
                for x in 0..<columns {
                    line += filled[y * columns + x] ? 1 : 0
                    sums[(y + 1) * (columns + 1) + x + 1] = sums[y * (columns + 1) + x + 1] + line
                }
            }
            self.sums = sums
        }

        /// Filled cells in columns x0..<x1 and rows y0..<y1.
        func count(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) -> Int {
            let w = columns + 1
            return sums[y1 * w + x1] - sums[y0 * w + x1] - sums[y1 * w + x0] + sums[y0 * w + x0]
        }

        /// Filled share (0...1) of a rectangle given in parts of the page (0...1, top left origin).
        func share(of r: CGRect) -> CGFloat {
            let x0 = min(max(Int((r.minX * CGFloat(columns)).rounded(.down)), 0), columns)
            let y0 = min(max(Int((r.minY * CGFloat(rows)).rounded(.down)), 0), rows)
            let x1 = min(max(Int((r.maxX * CGFloat(columns)).rounded(.up)), x0), columns)
            let y1 = min(max(Int((r.maxY * CGFloat(rows)).rounded(.up)), y0), rows)
            guard x1 > x0, y1 > y0 else { return 0 }
            return CGFloat(count(x0, y0, x1, y1)) / CGFloat((x1 - x0) * (y1 - y0))
        }
    }

    /// The first rectangle for a signature. Pure, tested.
    /// - Parameters:
    ///   - page: where the page is on the screen (it may reach outside the screen)
    ///   - area: the part of the screen that is free of buttons
    ///   - aspect: height / width of the signature
    ///   - ink: what the page already has on it; nil = not known
    static func start(page: CGRect, area: CGRect, aspect: CGFloat, ink: InkMap?) -> CGRect {
        let seen = page.intersection(area)
        let usable = !seen.isNull && seen.width > 90 && seen.height > 50
        let shown = (usable ? seen : area).insetBy(dx: 24, dy: 20)
        let shape = aspect.isFinite && aspect > 0 ? aspect : 0.35

        func size(_ part: CGFloat) -> CGSize {
            let w = max(min((usable ? page.width : area.width) * part, shown.width), 1)
            let h = w * shape
            let tallest = max(shown.height * 0.5, 1)
            return h > tallest ? CGSize(width: tallest / shape, height: tallest) : CGSize(width: w, height: h)
        }
        func corner(_ s: CGSize) -> CGRect {
            CGRect(x: shown.maxX - s.width, y: shown.maxY - s.height, width: s.width, height: s.height)
        }

        guard usable, let ink else { return corner(size(0.42)) }
        var best: (rect: CGRect, cost: CGFloat)?
        for part in [0.42, 0.34, 0.27] as [CGFloat] {
            let s = size(part)
            let step: CGFloat = 4
            var free: (rect: CGRect, cost: CGFloat)?
            var up: CGFloat = 0
            while up <= shown.height - s.height {
                var left: CGFloat = 0
                while left <= shown.width - s.width {
                    let r = corner(s).offsetBy(dx: -left, dy: -up)
                    let far = pow(left / shown.width, 2) + pow(up / shown.height, 2)
                    // A little air around it, so it does not touch the words.
                    let air = r.insetBy(dx: -5, dy: -4)
                    let onPage = CGRect(x: (air.minX - page.minX) / page.width, y: (air.minY - page.minY) / page.height,
                                        width: air.width / page.width, height: air.height / page.height)
                    let full = ink.share(of: onPage)
                    if full == 0, far < (free?.cost ?? .infinity) { free = (r, far) }
                    // A full page: the place that covers the least.
                    let cost = full * 6 + far
                    if cost < (best?.cost ?? .infinity) { best = (r, cost) }
                    left += step
                }
                up += step
            }
            if let free { return free.rect }
        }
        return best?.rect ?? corner(size(0.34))
    }

    /// Looks at the page as it is drawn, so scans and photos count too.
    static func ink(of page: PDFPage) -> InkMap? {
        let box = page.bounds(for: .cropBox)
        guard box.width > 1, box.height > 1 else { return nil }
        let turned = abs(page.rotation) % 180 == 90
        let shown = turned ? CGSize(width: box.height, height: box.width) : box.size
        let cell = 3
        let columns = 150
        let rows = min(max(Int((CGFloat(columns) * shown.height / shown.width).rounded()), 20), 600)
        let w = columns * cell, h = rows * cell
        guard let picture = page.thumbnail(of: CGSize(width: w, height: h), for: .cropBox).cgImage else { return nil }

        var grey = [UInt8](repeating: 255, count: w * h)
        let drawn = grey.withUnsafeMutableBytes { bytes -> Bool in
            guard let ctx = CGContext(data: bytes.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }

        // The paper is the most common shade: it need not be white.
        var shades = [Int](repeating: 0, count: 32)
        for g in grey { shades[Int(g) / 8] += 1 }
        let paper = (shades.indices.max { shades[$0] < shades[$1] } ?? 31) * 8 + 4
        var filled = [Bool](repeating: false, count: columns * rows)
        for y in 0..<h {
            for x in 0..<w where abs(Int(grey[y * w + x]) - paper) > 28 {
                filled[(y / cell) * columns + x / cell] = true
            }
        }
        return InkMap(columns: columns, rows: rows, filled: filled)
    }

    /// The first of these pages that has an empty place; when all are full, the best place on the first one.
    static func start(in view: PDFView, pages: [PDFPage], area: CGRect, aspect: CGFloat) -> CGRect? {
        var fallback: CGRect?
        for page in pages {
            let frame = view.convert(page.bounds(for: .cropBox), from: page)
            guard frame.width > 40, frame.height > 40, frame.width.isFinite, frame.height.isFinite else { continue }
            let map = ink(of: page), rect = start(page: frame, area: area, aspect: aspect, ink: map)
            let onPage = CGRect(x: (rect.minX - frame.minX) / frame.width, y: (rect.minY - frame.minY) / frame.height,
                                width: rect.width / frame.width, height: rect.height / frame.height)
            if frame.contains(rect), map?.share(of: onPage) == 0 { return rect }
            if fallback == nil { fallback = rect }
        }
        return fallback
    }

    /// Keeps the middle of a dragged signature on the screen, so it can always be picked up again. Pure, tested.
    static func kept(_ rect: CGRect, in size: CGSize) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let x = min(max(rect.midX, 0), size.width), y = min(max(rect.midY, 0), size.height)
        return rect.offsetBy(dx: x - rect.midX, dy: y - rect.midY)
    }
}
