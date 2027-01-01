import PDFKit
import UIKit
import Vision

/// A piece of page text that is changed as one: a line, or the lines of one paragraph.
struct TextBlock {
    /// Where it is, in page coordinates.
    let bounds: CGRect
    /// What it says, with fonts in page points.
    let text: NSAttributedString
    /// Height of one of its lines, in page points.
    let lineHeight: CGFloat
    /// The text an earlier change wrote here, which this change takes away again.
    let old: PDFAnnotation?
    /// Read from a picture of the page, as on a scan.
    let fromScan: Bool
}

/// Changing the text of a page where it stands, like in a word processor: the old words are covered with
/// the colour of the paper and the new ones are written in their place, in a font like the old one.
enum TextEditing {

    static let ink = UIColor(white: 0.1, alpha: 1)

    // MARK: Finding the text

    /// The text under a point. Nil where the page has no text there (a scan, a picture, empty paper).
    static func block(at point: CGPoint, on page: PDFPage) -> TextBlock? {
        if let edited = page.annotations.last(where: { $0.userName == Annotations.editedTextName && $0.bounds.contains(point) }),
           let plain = edited.contents, !plain.isEmpty {
            let font = edited.font ?? UIFont.systemFont(ofSize: 12)
            let rich: NSAttributedString = (edited as? RichTextAnnotation)?.rich
                ?? NSAttributedString(string: plain, attributes: [.font: font, .foregroundColor: edited.fontColor ?? ink])
            return TextBlock(bounds: edited.bounds.insetBy(dx: 2, dy: 2), text: rich, lineHeight: font.lineHeight,
                             old: edited, fromScan: false)
        }
        guard let tapped = page.selectionForLine(at: point),
              !(tapped.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let tappedBounds = tapped.bounds(for: page)
        guard tappedBounds.width > 1, tappedBounds.height > 1 else { return nil }

        var lines: [PDFSelection] = []
        var boxes: [CGRect] = []
        let whole = page.selection(for: page.bounds(for: .mediaBox))
        for line in whole?.selectionsByLine() ?? [] {
            let box = line.bounds(for: page)
            guard box.width > 1, box.height > 1,
                  !(line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            lines.append(line)
            boxes.append(box)
        }
        var chosen: [PDFSelection] = [tapped]
        var bounds = tappedBounds
        if let index = boxes.firstIndex(where: { sameLine($0, tappedBounds) }) {
            let range = paragraph(around: index, lines: boxes, pageWidth: page.bounds(for: .mediaBox).width)
            chosen = Array(lines[range])
            bounds = boxes[range].reduce(boxes[index]) { $0.union($1) }
        }
        let size = fontSize(reported: firstFont(of: chosen.first)?.pointSize, lineHeight: tappedBounds.height)
        let text = NSMutableAttributedString()
        for line in chosen {
            if text.length > 0 { text.append(NSAttributedString(string: " ", attributes: text.attributes(at: text.length - 1, effectiveRange: nil))) }
            text.append(styled(line, size: size, width: line.bounds(for: page).width))
        }
        guard text.length > 0 else { return nil }
        return TextBlock(bounds: bounds, text: text, lineHeight: tappedBounds.height, old: nil, fromScan: false)
    }

    /// Two boxes of the same line: they overlap for most of their height and width.
    static func sameLine(_ a: CGRect, _ b: CGRect) -> Bool {
        let both = a.intersection(b)
        guard !both.isNull, both.width > 0, both.height > 0 else { return false }
        return both.height >= 0.6 * min(a.height, b.height) && both.width >= 0.6 * min(a.width, b.width)
    }

    /// The lines around `index` that read as one paragraph: same size, close together, starting at the same
    /// edge, and every line but the last running wide across the page. Short stacked lines, as in a table or
    /// an address, stay apart. `lines` are in reading order, in page coordinates (y grows upwards). Pure, tested.
    static func paragraph(around index: Int, lines: [CGRect], pageWidth: CGFloat) -> ClosedRange<Int> {
        guard lines.indices.contains(index) else { return index...index }
        func joins(_ upper: CGRect, _ lower: CGRect) -> Bool {
            let height: CGFloat = max(upper.height, 1)
            let gap: CGFloat = upper.minY - lower.maxY
            return abs(lower.height - upper.height) <= 0.25 * height
                && gap > -0.5 * height && gap < 0.7 * height
                && abs(lower.minX - upper.minX) <= 2 * height
                && upper.width >= 0.5 * pageWidth
        }
        var first = index, last = index
        while first > 0, joins(lines[first - 1], lines[first]) { first -= 1 }
        while last < lines.count - 1, joins(lines[last], lines[last + 1]) { last += 1 }
        return first...last
    }

    // MARK: Fonts

    private static func firstFont(of selection: PDFSelection?) -> UIFont? {
        guard let text = selection?.attributedString, text.length > 0 else { return nil }
        return text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
    }

    /// The size to write in: what the PDF says when that fits the line, or else a size that fills it. Pure, tested.
    static func fontSize(reported: CGFloat?, lineHeight: CGFloat) -> CGFloat {
        let fitted: CGFloat = Annotations.fontSize(forLineHeight: lineHeight)
        guard let reported, reported >= 0.6 * fitted, reported <= 1.3 * fitted else { return fitted }
        return (reported * 2).rounded() / 2
    }

    /// A font on this iPhone that looks like the PDF's font of that name. Pure, tested.
    static func font(likeName name: String?, size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        let lower = (name ?? "").lowercased()
        var base: UIFont = UIFont.systemFont(ofSize: size)
        let serif = ["times", "serif", "georgia", "garamond", "minion", "palatino", "cambria", "baskerville", "roman"]
        let mono = ["courier", "mono", "consol", "menlo"]
        if !lower.contains("sans"), serif.contains(where: { lower.contains($0) }) {
            base = UIFont(name: "Times New Roman", size: size) ?? base
        } else if mono.contains(where: { lower.contains($0) }) {
            base = UIFont(name: "Courier New", size: size) ?? base
        } else if lower.contains("arial") || lower.contains("helvet") {
            base = UIFont(name: "Helvetica Neue", size: size) ?? base
        }
        return with(base, bold: bold, italic: italic)
    }

    static func isBold(_ font: UIFont) -> Bool {
        font.fontDescriptor.symbolicTraits.contains(.traitBold) || font.fontName.lowercased().contains("bold")
    }

    static func isItalic(_ font: UIFont) -> Bool {
        let name = font.fontName.lowercased()
        return font.fontDescriptor.symbolicTraits.contains(.traitItalic) || name.contains("italic") || name.contains("oblique")
    }

    /// The same font, bold or not, slanted or not.
    static func with(_ font: UIFont, bold: Bool, italic: Bool) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if bold { traits.insert(.traitBold) } else { traits.remove(.traitBold) }
        if italic { traits.insert(.traitItalic) } else { traits.remove(.traitItalic) }
        if let descriptor = font.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: descriptor, size: font.pointSize)
        }
        return bold ? UIFont.boldSystemFont(ofSize: font.pointSize) : UIFont.systemFont(ofSize: font.pointSize)
    }

    /// The font of this iPhone in which these words come closest to the width they have on the page: plain or
    /// bold, without serifs, with serifs or typewriter. The names PDFKit reports for a PDF's fonts are often
    /// a stand-in, so the page itself is measured. Pure, tested.
    static func face(fitting text: String, width: CGFloat, size: CGFloat) -> UIFont {
        let plain = UIFont.systemFont(ofSize: size)
        var candidates: [UIFont] = [plain, UIFont.boldSystemFont(ofSize: size)]
        for name in ["Times New Roman", "Courier New"] {
            guard let regular = UIFont(name: name, size: size) else { continue }
            candidates.append(regular)
            candidates.append(with(regular, bold: true, italic: false))
        }
        guard width > 0, !text.isEmpty else { return plain }
        var best = plain
        var smallest = CGFloat.greatestFiniteMagnitude
        for candidate in candidates {
            let wide: CGFloat = (text as NSString).size(withAttributes: [.font: candidate]).width
            let off: CGFloat = abs(wide - width)
            if off < smallest - 0.01 {
                smallest = off
                best = candidate
            }
        }
        return best
    }

    /// A line's words in the font that fits them, in the line's colour.
    private static func styled(_ line: PDFSelection, size: CGFloat, width: CGFloat) -> NSAttributedString {
        let plain = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var color = ink
        if let source = line.attributedString, source.length > 0,
           let found = source.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor {
            color = found
        }
        return NSAttributedString(string: plain, attributes: [.font: face(fitting: plain, width: width, size: size), .foregroundColor: color])
    }

    /// The same text with every font `factor` times as big: page points to screen points and back.
    static func scaled(_ text: NSAttributedString, by factor: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString(attributedString: text)
        let all = NSRange(location: 0, length: out.length)
        out.enumerateAttribute(.font, in: all) { value, range, _ in
            let font = (value as? UIFont) ?? UIFont.systemFont(ofSize: 12)
            out.addAttribute(.font, value: font.withSize(max(1, font.pointSize * factor)), range: range)
        }
        return out
    }

    // MARK: Writing the change

    /// Covers the old text with the paper colour and writes the new text in its place. One line grows to the
    /// right as far as the page goes, then wraps; a paragraph keeps its width and grows downwards.
    /// An empty text only removes the old one.
    @discardableResult
    static func replace(_ block: TextBlock, with text: NSAttributedString, on page: PDFPage, paper: UIColor) -> [PDFAnnotation] {
        guard block.bounds.width > 0, block.bounds.height > 0 else { return [] }
        var made: [PDFAnnotation] = []
        if let old = block.old {
            page.removeAnnotation(old)
        } else {
            let cover = PDFAnnotation(bounds: block.bounds.insetBy(dx: -2.5, dy: -2.5), forType: .square, withProperties: nil)
            cover.color = paper
            cover.interiorColor = paper
            let border = PDFBorder()
            border.lineWidth = 0
            cover.border = border
            cover.userName = Annotations.textCoverName
            page.addAnnotation(cover)
            made.append(cover)
        }
        guard !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return made }
        let rect = writtenRect(for: text, block: block, pageBounds: page.bounds(for: .mediaBox))
        let written = RichTextAnnotation(bounds: rect, forType: .stamp, withProperties: nil)
        written.rich = text
        written.contents = text.string
        written.font = (text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont) ?? UIFont.systemFont(ofSize: 12)
        written.fontColor = (text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor) ?? ink
        written.userName = Annotations.editedTextName
        page.addAnnotation(written)
        made.append(written)
        return made
    }

    /// Where the new text goes: its top left stays where the old text began. Pure, tested.
    static func writtenRect(for text: NSAttributedString, block: TextBlock, pageBounds: CGRect) -> CGRect {
        let oneLine: Bool = block.bounds.height < 1.8 * max(block.lineHeight, 1)
        let room: CGFloat = max(block.bounds.width, pageBounds.maxX - 12 - block.bounds.minX)
        let limit: CGFloat = oneLine ? room : block.bounds.width + 2
        let measured = text.boundingRect(with: CGSize(width: limit, height: 100_000),
                                         options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let width: CGFloat = oneLine ? max(block.bounds.width, ceil(measured.width)) : block.bounds.width + 2
        let height: CGFloat = max(block.bounds.height, ceil(measured.height))
        return CGRect(x: block.bounds.minX - 2, y: block.bounds.maxY + 2 - (height + 4), width: width + 4, height: height + 4)
    }

    // MARK: Scans

    /// The line of a scanned or photographed page under a point, read from its picture on this iPhone.
    static func scannedBlock(at point: CGPoint, on page: PDFPage) async -> TextBlock? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 1, box.height > 1 else { return nil }
        let factor: CGFloat = min(3, max(1, 2000 / max(box.width, box.height)))
        let size = CGSize(width: box.width * factor, height: box.height * factor)
        guard let image = page.thumbnail(of: size, for: .mediaBox).cgImage else { return nil }
        var near: (away: CGFloat, block: TextBlock)?
        for line in await readLines(in: image) {
            let rect = CGRect(x: box.minX + line.box.minX * box.width, y: box.minY + line.box.minY * box.height,
                              width: line.box.width * box.width, height: line.box.height * box.height)
            // A finger is not exact: the closest line counts, as long as it is close.
            let away = max(rect.minX - point.x, point.x - rect.maxX, 0) + max(rect.minY - point.y, point.y - rect.maxY, 0)
            guard away < 16, away < (near?.away ?? .infinity), rect.width > 1, rect.height > 1 else { continue }
            let points: CGFloat = Annotations.fontSize(forLineHeight: rect.height)
            let text = NSAttributedString(string: line.text, attributes: [.font: UIFont.systemFont(ofSize: points), .foregroundColor: ink])
            near = (away, TextBlock(bounds: rect, text: text, lineHeight: rect.height, old: nil, fromScan: true))
        }
        return near?.block
    }

    /// Lines of text in a picture, with boxes as shares of the picture measured from the bottom left.
    static func readLines(in image: CGImage) async -> [(text: String, box: CGRect)] {
        await Task.detached(priority: .userInitiated) { () -> [(text: String, box: CGRect)] in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            let handler = VNImageRequestHandler(cgImage: image, options: [:])
            do { try handler.perform([request]) } catch { return [] }
            var found: [(text: String, box: CGRect)] = []
            for observation in request.results ?? [] {
                guard let best = observation.topCandidates(1).first else { continue }
                let text = best.string.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { found.append((text: text, box: observation.boundingBox)) }
            }
            return found
        }.value
    }
}

/// Text in more than one style, drawn into the page. After the file is saved and opened again PDFKit shows
/// the saved picture of it; its words stay in `contents`, so it can be changed again.
final class RichTextAnnotation: PDFAnnotation {
    var rich: NSAttributedString?

    override func draw(with box: PDFDisplayBox, in context: CGContext) {
        let text: NSAttributedString = rich ?? NSAttributedString(string: contents ?? "", attributes: [
            .font: font ?? UIFont.systemFont(ofSize: 12), .foregroundColor: fontColor ?? TextEditing.ink,
        ])
        UIGraphicsPushContext(context)
        context.saveGState()
        // Text is drawn from the top down.
        context.translateBy(x: bounds.minX, y: bounds.maxY)
        context.scaleBy(x: 1, y: -1)
        text.draw(with: CGRect(x: 2, y: 2, width: bounds.width - 4, height: bounds.height - 4),
                  options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        context.restoreGState()
        UIGraphicsPopContext()
    }
}
