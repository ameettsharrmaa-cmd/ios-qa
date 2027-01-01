import PDFKit
import UIKit

/// Builds PDFKit annotations. Everything is saved natively in the PDF, so other apps can show it too.
/// All rects and points are in page coordinates (bottom-left origin).
enum Annotations {

    static let highlightColor = UIColor(red: 1.0, green: 0.86, blue: 0.2, alpha: 0.5)
    static let underlineColor = UIColor(red: 0.15, green: 0.39, blue: 0.92, alpha: 1)
    static let strikeColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 1)
    static let signatureColor = UIColor(white: 0.05, alpha: 1)

    static func markupSubtype(for tool: EditTool) -> PDFAnnotationSubtype? {
        switch tool {
        case .highlight: return .highlight
        case .underline: return .underline
        case .strikeout: return .strikeOut
        default: return nil
        }
    }

    static func markupColor(for tool: EditTool) -> UIColor {
        switch tool {
        case .underline: return underlineColor
        case .strikeout: return strikeColor
        default: return highlightColor
        }
    }

    /// Highlight / underline / strike out every line of a text selection. Returns the annotations added.
    @discardableResult
    static func markup(_ selection: PDFSelection, subtype: PDFAnnotationSubtype, color: UIColor) -> [PDFAnnotation] {
        var added: [PDFAnnotation] = []
        for line in selection.selectionsByLine() {
            for page in line.pages {
                let b = line.bounds(for: page)
                guard b.width > 0.5, b.height > 0.5 else { continue }
                let a = PDFAnnotation(bounds: b, forType: subtype, withProperties: nil)
                a.color = color
                page.addAnnotation(a)
                added.append(a)
            }
        }
        return added
    }

    /// Freehand pen stroke.
    @discardableResult
    static func addInk(points: [CGPoint], to page: PDFPage, color: UIColor, width: CGFloat) -> PDFAnnotation? {
        guard points.count > 1 else { return nil }
        let bounds = boundingRect(points).insetBy(dx: -(width + 2), dy: -(width + 2))
        let a = PDFAnnotation(bounds: bounds, forType: .ink, withProperties: nil)
        a.color = color
        a.border = border(width)
        // Ink paths are relative to the annotation's origin.
        let path = UIBezierPath()
        for (i, p) in points.enumerated() {
            let local = CGPoint(x: p.x - bounds.minX, y: p.y - bounds.minY)
            if i == 0 { path.move(to: local) } else { path.addLine(to: local) }
        }
        a.add(path)
        page.addAnnotation(a)
        return a
    }

    enum Shape { case rectangle, oval, arrow }

    /// Rectangle, oval or arrow between two points.
    @discardableResult
    static func addShape(_ shape: Shape, from start: CGPoint, to end: CGPoint, on page: PDFPage,
                         color: UIColor, width: CGFloat) -> PDFAnnotation {
        let a: PDFAnnotation
        switch shape {
        case .rectangle, .oval:
            let r = ShapeGeometry.rect(from: start, to: end).insetBy(dx: -width / 2, dy: -width / 2)
            a = PDFAnnotation(bounds: r, forType: shape == .oval ? .circle : .square, withProperties: nil)
        case .arrow:
            let pad = width * 4 + 8
            let r = ShapeGeometry.rect(from: start, to: end).insetBy(dx: -pad, dy: -pad)
            a = PDFAnnotation(bounds: r, forType: .line, withProperties: nil)
            a.startPoint = CGPoint(x: start.x - r.minX, y: start.y - r.minY)
            a.endPoint = CGPoint(x: end.x - r.minX, y: end.y - r.minY)
            a.endLineStyle = .openArrow
        }
        a.color = color
        a.border = border(width)
        page.addAnnotation(a)
        return a
    }

    /// How far the page is turned when shown: 0, 90, 180 or 270 degrees clockwise.
    static func turn(of page: PDFPage) -> Int { (page.rotation % 360 + 360) % 360 }

    /// Maps points of an upright box (origin bottom left, y up, as the user sees it) into an annotation of
    /// `size` on a page that is turned by `turn` degrees. Pure, tested.
    static func uprightTransform(turn: Int, size: CGSize) -> CGAffineTransform {
        switch turn {
        case 90: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: size.width, ty: 0)
        case 180: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: size.width, ty: size.height)
        case 270: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: size.height)
        default: return .identity
        }
    }

    /// Text that reads upright on the page as it is shown. `rect` is in page coordinates.
    static func uprightText(_ text: String, in rect: CGRect, on page: PDFPage, fontSize: CGFloat, color: UIColor,
                            alignment: NSTextAlignment = .left, bold: Bool = false) -> PDFAnnotation {
        DrawnTextAnnotation.make(text, in: rect, turn: turn(of: page), fontSize: fontSize, color: color, alignment: alignment, bold: bold)
    }

    static func textFont(size: CGFloat, bold: Bool) -> UIFont {
        bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
    }

    /// A text box whose top-left corner, as the page is shown, is at `point`, sized to the text.
    @discardableResult
    static func addTextBox(_ text: String, at point: CGPoint, on page: PDFPage, color: UIColor,
                           fontSize: CGFloat = 14, bold: Bool = false) -> PDFAnnotation? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let size = textBoxSize(for: trimmed, fontSize: fontSize, bold: bold)
        let rect: CGRect
        switch turn(of: page) {
        case 90: rect = CGRect(x: point.x, y: point.y, width: size.height, height: size.width)
        case 180: rect = CGRect(x: point.x - size.width, y: point.y, width: size.width, height: size.height)
        case 270: rect = CGRect(x: point.x - size.height, y: point.y - size.width, width: size.height, height: size.width)
        default: rect = CGRect(x: point.x, y: point.y - size.height, width: size.width, height: size.height)
        }
        let a = uprightText(trimmed, in: rect, on: page, fontSize: fontSize, color: color, bold: bold)
        page.addAnnotation(a)
        return a
    }

    // MARK: Changing a line of the PDF

    static let editedTextName = "Edited text"
    static let textCoverName = "Text cover"

    /// The line of text under a point, for changing it in place: a line changed before, or a line of the page.
    /// Nil where there is no text, as on a scan or a picture.
    static func line(at point: CGPoint, on page: PDFPage) -> (text: String, bounds: CGRect)? {
        if let edited = page.annotations.last(where: { $0.userName == editedTextName && $0.bounds.contains(point) }),
           let text = edited.contents, !text.isEmpty {
            return (text, edited.bounds.insetBy(dx: 2, dy: 2))
        }
        guard let selection = page.selectionForLine(at: point), let found = selection.string else { return nil }
        let text = found.trimmingCharacters(in: .whitespacesAndNewlines)
        let bounds = selection.bounds(for: page)
        guard !text.isEmpty, bounds.width > 1, bounds.height > 1 else { return nil }
        return (text, bounds)
    }

    /// The font size that fills a line of this height. Pure, tested.
    static func fontSize(forLineHeight height: CGFloat) -> CGFloat {
        max(6, min(72, (height / 1.2).rounded()))
    }

    /// The colour of the paper just left of a line, so the cover over the old text can't be seen.
    static func paperColor(near rect: CGRect, on page: PDFPage) -> UIColor {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 1, box.height > 1, let image = page.thumbnail(of: box.size, for: .mediaBox).cgImage else { return .white }
        let scaleX: CGFloat = CGFloat(image.width) / box.width
        let scaleY: CGFloat = CGFloat(image.height) / box.height
        let fromLeft: CGFloat = max(0, min(box.width - 1, rect.minX - box.minX - 3))
        let fromTop: CGFloat = max(0, min(box.height - 1, box.maxY - rect.midY))
        let spot = CGRect(x: Int(fromLeft * scaleX), y: Int(fromTop * scaleY), width: 1, height: 1)
        guard let crop = image.cropping(to: spot) else { return .white }
        var pixel = [UInt8](repeating: 255, count: 4)
        let read: Bool = pixel.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
            context.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard read else { return .white }
        return UIColor(red: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
    }

    /// Changes a line: the old one is covered with the paper colour and the new text is written in its place,
    /// in a size that fits the line. An empty text only covers the line, which removes it.
    @discardableResult
    static func replaceLine(in bounds: CGRect, with text: String, on page: PDFPage, color: UIColor, bold: Bool = false,
                            paper: UIColor = .white) -> [PDFAnnotation] {
        guard bounds.width > 0, bounds.height > 0 else { return [] }
        let cover = PDFAnnotation(bounds: bounds.insetBy(dx: -2.5, dy: -2.5), forType: .square, withProperties: nil)
        cover.color = paper
        cover.interiorColor = paper
        cover.border = border(0)
        cover.userName = textCoverName
        page.addAnnotation(cover)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [cover] }
        let size = fontSize(forLineHeight: bounds.height)
        let font = textFont(size: size, bold: bold)
        let needed: CGFloat = ceil((trimmed as NSString).size(withAttributes: [.font: font]).width) + 8
        let rect = CGRect(x: bounds.minX - 2, y: bounds.minY - 2, width: max(bounds.width + 4, needed), height: bounds.height + 4)
        let written = DrawnTextAnnotation.make(trimmed, in: rect, turn: 0, fontSize: size, color: color, alignment: .left, bold: bold)
        written.userName = editedTextName
        page.addAnnotation(written)
        return [cover, written]
    }

    /// Box big enough for the text, wrapping at 280 pt. Pure, tested.
    static func textBoxSize(for text: String, fontSize: CGFloat, bold: Bool = false) -> CGSize {
        let attributed = NSAttributedString(string: text, attributes: [.font: textFont(size: fontSize, bold: bold)])
        let measured = attributed.boundingRect(with: CGSize(width: 280, height: 2000),
                                               options: [.usesLineFragmentOrigin], context: nil)
        return CGSize(width: max(40, ceil(measured.width) + 12), height: max(fontSize + 8, ceil(measured.height) + 8))
    }

    /// Sticky note: a small icon on the page that opens its text.
    @discardableResult
    static func addNote(_ text: String, at point: CGPoint, on page: PDFPage) -> PDFAnnotation? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let a = PDFAnnotation(bounds: CGRect(x: point.x - 11, y: point.y - 11, width: 22, height: 22),
                              forType: .text, withProperties: nil)
        a.contents = trimmed
        a.color = UIColor(red: 1.0, green: 0.8, blue: 0.2, alpha: 1)
        page.addAnnotation(a)
        return a
    }

    /// A saved hand-drawn signature as a vector ink annotation, scaled into `rect`.
    @discardableResult
    static func addSignature(_ signature: SavedSignature, to page: PDFPage, in rect: CGRect, lineWidth: CGFloat? = nil) -> PDFAnnotation? {
        let canvas = signature.canvas
        guard canvas.width > 0, canvas.height > 0, rect.width > 0, rect.height > 0,
              signature.strokes.contains(where: { $0.count > 1 }) else { return nil }
        let a = PDFAnnotation(bounds: rect, forType: .ink, withProperties: nil)
        a.color = signatureColor
        let degrees = turn(of: page)
        let upright = degrees % 180 == 0 ? rect.size : CGSize(width: rect.height, height: rect.width)
        let toPage = uprightTransform(turn: degrees, size: rect.size)
        let fit = PDFOps.fitRect(for: canvas, in: CGRect(origin: .zero, size: upright))
        let scale = fit.width / canvas.width
        a.border = border(lineWidth ?? max(1, 2.2 * scale))
        for stroke in signature.strokes where stroke.count > 1 {
            let path = UIBezierPath()
            for (i, p) in stroke.enumerated() {
                // Canvas is top-left origin; annotation space goes up.
                let pt = CGPoint(x: fit.minX + p.x * scale, y: fit.maxY - p.y * scale).applying(toPage)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            a.add(path)
        }
        a.userName = "Signature"
        page.addAnnotation(a)
        return a
    }

    static func boundingRect(_ points: [CGPoint]) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func border(_ width: CGFloat) -> PDFBorder {
        let b = PDFBorder()
        b.lineWidth = width
        return b
    }
}

/// Text that draws itself. PDFKit's own free text changes to Times and loses its bold and its transparency when
/// the file is saved, and runs along the page's own axis, which is sideways on a turned page. What it needs is
/// kept in the annotation, not in properties of this class: PDFKit makes its own copies when a page is duplicated.
final class DrawnTextAnnotation: PDFAnnotation {
    private static let turnKey = PDFAnnotationKey(rawValue: "/PDFEditorTurn")
    private static let sizeKey = PDFAnnotationKey(rawValue: "/PDFEditorSize")
    private static let boldKey = PDFAnnotationKey(rawValue: "/PDFEditorBold")
    private static let opacityKey = PDFAnnotationKey(rawValue: "/PDFEditorOpacity")

    static func make(_ text: String, in rect: CGRect, turn: Int, fontSize: CGFloat, color: UIColor,
                     alignment: NSTextAlignment, bold: Bool = false) -> DrawnTextAnnotation {
        let a = DrawnTextAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
        a.contents = text
        a.font = Annotations.textFont(size: fontSize, bold: bold)
        a.fontColor = color.withAlphaComponent(1)
        a.alignment = alignment
        a.setValue(NSNumber(value: turn), forAnnotationKey: turnKey)
        a.setValue(NSNumber(value: Double(fontSize)), forAnnotationKey: sizeKey)
        a.setValue(NSNumber(value: bold ? 1 : 0), forAnnotationKey: boldKey)
        a.setValue(NSNumber(value: Double(color.cgColor.alpha)), forAnnotationKey: opacityKey)
        return a
    }

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        func number(_ key: PDFAnnotationKey) -> Double? { (value(forAnnotationKey: key) as? NSNumber)?.doubleValue }
        let turn = Int(number(DrawnTextAnnotation.turnKey) ?? 0)
        let words = Annotations.textFont(size: CGFloat(number(DrawnTextAnnotation.sizeKey) ?? 14), bold: number(DrawnTextAnnotation.boldKey) == 1)
        let ink = (fontColor ?? UIColor.black).withAlphaComponent(CGFloat(number(DrawnTextAnnotation.opacityKey) ?? 1))
        let size = turn % 180 == 0 ? bounds.size : CGSize(width: bounds.height, height: bounds.width)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        let attributes: [NSAttributedString.Key: Any] = [
            .font: words, .foregroundColor: ink, .paragraphStyle: paragraph,
        ]
        UIGraphicsPushContext(context)
        context.saveGState()
        context.translateBy(x: bounds.minX, y: bounds.minY)
        context.concatenate(Annotations.uprightTransform(turn: turn, size: bounds.size))
        // Text is drawn from the top down.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        ((contents ?? "") as NSString).draw(in: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), withAttributes: attributes)
        context.restoreGState()
        UIGraphicsPopContext()
    }
}
