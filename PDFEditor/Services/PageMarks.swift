import PDFKit
import UIKit

/// Things this app puts on a page that can be picked up again: signatures, texts, notes, shapes and pen lines.
enum PageMarks {
    private static let kinds: Set<String> = ["Ink", "Stamp", "FreeText", "Square", "Circle", "Line", "Text"]
    /// Parts of other features: the cover under changed text, the changed text itself and the watermark.
    private static let fixed: Set<String> = [Annotations.editedTextName, Annotations.textCoverName, "Watermark"]

    static func isMovable(_ a: PDFAnnotation) -> Bool {
        kinds.contains(a.type ?? "") && !fixed.contains(a.userName ?? "") && !a.isReadOnly
    }

    /// Small things that follow the finger at once.
    static func isHandy(_ a: PDFAnnotation) -> Bool {
        isMovable(a) && (a.userName == "Signature" || ["Stamp", "FreeText", "Text"].contains(a.type ?? ""))
    }

    /// The thing under a point of the page; the smallest when several lie there. Tested.
    static func mark(at point: CGPoint, on page: PDFPage, reach: CGFloat, handyOnly: Bool) -> PDFAnnotation? {
        page.annotations
            .filter { (handyOnly ? isHandy($0) : isMovable($0)) && $0.bounds.insetBy(dx: -reach, dy: -reach).contains(point) }
            .min { $0.bounds.width * $0.bounds.height < $1.bounds.width * $1.bounds.height }
    }

    /// The strokes of a placed signature, exactly as large as its box. Nil when they cannot be read back. Tested.
    static func signature(from a: PDFAnnotation, on page: PDFPage) -> SavedSignature? {
        let box = a.bounds
        guard box.width > 0, box.height > 0, let paths = a.paths, !paths.isEmpty else { return nil }
        var strokes: [[CGPoint]] = []
        for path in paths {
            path.cgPath.applyWithBlock { step in
                let e = step.pointee
                switch e.type {
                case .moveToPoint: strokes.append([e.points[0]])
                case .addLineToPoint: if !strokes.isEmpty { strokes[strokes.count - 1].append(e.points[0]) }
                case .addQuadCurveToPoint: if !strokes.isEmpty { strokes[strokes.count - 1].append(e.points[1]) }
                case .addCurveToPoint: if !strokes.isEmpty { strokes[strokes.count - 1].append(e.points[2]) }
                default: break
                }
            }
        }
        strokes = strokes.filter { $0.count > 1 }
        let all = strokes.flatMap { $0 }
        guard !all.isEmpty else { return nil }
        // The points count from the corner of the box; some files count from the corner of the page.
        let room = CGRect(origin: .zero, size: box.size).insetBy(dx: -4, dy: -4)
        let drawn = Annotations.boundingRect(all)
        let corner: CGPoint
        if room.contains(drawn) { corner = .zero } else if room.contains(drawn.offsetBy(dx: -box.minX, dy: -box.minY)) { corner = box.origin } else { return nil }
        let turn = Annotations.turn(of: page)
        let upright = turn % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
        let back = Annotations.uprightTransform(turn: turn, size: box.size).inverted()
        let seen = strokes.map { stroke in
            stroke.map { p -> CGPoint in
                let q = CGPoint(x: p.x - corner.x, y: p.y - corner.y).applying(back)
                return CGPoint(x: q.x, y: upright.height - q.y)
            }
        }
        return SavedSignature(strokes: seen, canvas: upright)
    }

    /// The thing by itself, as it looks on the screen.
    static func picture(of a: PDFAnnotation, on page: PDFPage, scale: CGFloat) -> UIImage? {
        let box = a.bounds
        guard box.width > 0, box.height > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(max(scale, 1), 6)
        format.opaque = false
        let flat = UIGraphicsImageRenderer(size: box.size, format: format).image { ctx in
            ctx.cgContext.translateBy(x: 0, y: box.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            ctx.cgContext.translateBy(x: -box.minX, y: -box.minY)
            a.draw(with: .mediaBox, in: ctx.cgContext)
        }
        guard let image = flat.cgImage else { return flat }
        let turned: [Int: UIImage.Orientation] = [90: .right, 180: .down, 270: .left]
        return UIImage(cgImage: image, scale: flat.scale, orientation: turned[Annotations.turn(of: page)] ?? .up)
    }

    /// Puts a thing in another place, also on another page. A signature is drawn anew, so it can change its size. Tested.
    static func move(_ a: PDFAnnotation, from old: PDFPage, to page: PDFPage, in rect: CGRect, signature: SavedSignature?, lineWidth: CGFloat) {
        guard rect.width > 0, rect.height > 0 else { return }
        if let signature {
            let grown = max(rect.width, rect.height) / max(a.bounds.width, a.bounds.height, 1)
            guard Annotations.addSignature(signature, to: page, in: rect, lineWidth: max(0.5, lineWidth * grown)) != nil else { return }
            old.removeAnnotation(a)
        } else {
            old.removeAnnotation(a)
            a.bounds = CGRect(x: rect.midX - a.bounds.width / 2, y: rect.midY - a.bounds.height / 2, width: a.bounds.width, height: a.bounds.height)
            page.addAnnotation(a)
        }
    }
}
