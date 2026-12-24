import UIKit
import ImageIO

extension NSAttributedString.Key {
    /// Int 1...3 on every character of a heading paragraph.
    static let docxHeading = NSAttributedString.Key("docxHeading")
    /// String: the address behind a link. Not UIKit's `.link`, which would recolour the text and open on tap.
    static let docxLink = NSAttributedString.Key("docxLink")
    /// [String]: ids of the review comments on the text.
    static let docxComments = NSAttributedString.Key("docxComments")
    /// Keys of the RunFormat and ParagraphOrigin (see DocxSource): what the text looks like in the file, so saving can put it back.
    static let docxFormat = NSAttributedString.Key("docxFormat")
    static let docxOrigin = NSAttributedString.Key("docxOrigin")
}

/// How document styles look on screen. Document point sizes are multiplied by `scale`
/// so 12 pt body text is comfortable to read on a phone; conversions divide it back out.
enum DocxStyle {
    static let scale: CGFloat = 1.4

    static var headingColor: UIColor { color(hex: DocxMetrics.headingColorHex) ?? .black }

    static func font(size: Double, bold: Bool, italic: Bool) -> UIFont {
        let points = CGFloat(size) * scale
        var traits: UIFontDescriptor.SymbolicTraits = []
        if bold { traits.insert(.traitBold) }
        if italic { traits.insert(.traitItalic) }
        let base = UIFont.systemFont(ofSize: points)
        if !traits.isEmpty, let descriptor = base.fontDescriptor.withSymbolicTraits(traits) {
            return UIFont(descriptor: descriptor, size: points)
        }
        return base
    }

    /// The document size (points, rounded to 0.5) of an on-screen font.
    static func docSize(_ font: UIFont) -> Double {
        (Double(font.pointSize / scale) * 2).rounded() / 2
    }

    static func withTrait(_ font: UIFont, _ trait: UIFontDescriptor.SymbolicTraits, on: Bool) -> UIFont {
        var traits = font.fontDescriptor.symbolicTraits
        if on { traits.insert(trait) } else { traits.remove(trait) }
        return self.font(size: docSize(font), bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic))
    }

    static func withSize(_ font: UIFont, _ size: Double) -> UIFont {
        let traits = font.fontDescriptor.symbolicTraits
        return self.font(size: size, bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic))
    }

    static func textAlignment(_ a: DocxAlignment) -> NSTextAlignment {
        switch a {
        case .left: return .left
        case .center: return .center
        case .right: return .right
        case .justify: return .justified
        }
    }

    static func alignment(_ t: NSTextAlignment) -> DocxAlignment {
        switch t {
        case .center: return .center
        case .right: return .right
        case .justified: return .justify
        default: return .left
        }
    }

    static func mutableStyle(_ value: Any?) -> NSMutableParagraphStyle {
        ((value as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
    }

    static func applySpacing(_ style: NSMutableParagraphStyle, heading: Int) {
        style.paragraphSpacing = 6 * scale
        style.paragraphSpacingBefore = heading > 0 ? 10 * scale : 0
        style.lineHeightMultiple = 1.08
    }

    static func applyList(_ style: NSMutableParagraphStyle, isList: Bool) {
        style.firstLineHeadIndent = 0
        style.headIndent = isList ? 14 * scale : 0
    }

    static func paragraphStyle(alignment: DocxAlignment, list: DocxListKind, heading: Int) -> NSParagraphStyle {
        let p = NSMutableParagraphStyle()
        p.alignment = textAlignment(alignment)
        applySpacing(p, heading: heading)
        applyList(p, isList: list != .off)
        return p
    }

    static func attributes(run: DocxRun, paragraph: DocxParagraph) -> [NSAttributedString.Key: Any] {
        let heading = paragraph.heading
        let size = run.size ?? (heading > 0 ? DocxMetrics.headingSize(heading) : DocxMetrics.bodySize)
        var a: [NSAttributedString.Key: Any] = [:]
        a[.font] = font(size: size, bold: run.bold || heading > 0, italic: run.italic)
        let fallback: UIColor = heading > 0 ? headingColor : .black
        a[.foregroundColor] = run.color.flatMap { color(hex: $0) } ?? fallback
        if run.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if run.strike { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if let h = run.highlight, let c = color(hex: h) { a[.backgroundColor] = c }
        a[.paragraphStyle] = paragraphStyle(alignment: paragraph.alignment, list: paragraph.list, heading: heading)
        if heading > 0 { a[.docxHeading] = heading }
        if let link = run.link { a[.docxLink] = link }
        if !run.comments.isEmpty { a[.docxComments] = run.comments }
        if let format = run.format.value { a[.docxFormat] = format.key }
        if let origin = paragraph.origin.value { a[.docxOrigin] = origin.key }
        return a
    }

    static var bodyAttributes: [NSAttributedString.Key: Any] {
        attributes(run: DocxRun(text: ""), paragraph: DocxParagraph())
    }

    static func color(hex: String) -> UIColor? {
        guard hex.count == 6, let v = UInt32(hex, radix: 16) else { return nil }
        return UIColor(red: CGFloat((v >> 16) & 0xFF) / 255,
                       green: CGFloat((v >> 8) & 0xFF) / 255,
                       blue: CGFloat(v & 0xFF) / 255,
                       alpha: 1)
    }

    static func hex(_ color: UIColor) -> String? {
        let resolved = color.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard resolved.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.05 else { return nil }
        func byte(_ x: CGFloat) -> Int { Int((min(max(x, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", byte(r), byte(g), byte(b))
    }
}

/// An inline picture. Keeps the encoded bytes and the document size so saving is lossless.
final class ImageAttachment: NSTextAttachment {
    static let maxDisplayWidth: CGFloat = 300

    var imageData = Data()
    var ext = "png"
    var docSize = CGSize.zero
    var origin: ImageOrigin?

    convenience init(imageData: Data, ext: String, docSize: CGSize) {
        self.init(data: nil, ofType: nil)
        self.imageData = imageData
        self.ext = ext
        let picture = UIImage(data: imageData)
        var size = docSize
        if size.width <= 0 || size.height <= 0 {
            let natural = picture?.size ?? CGSize(width: 200, height: 150)
            let w = min(natural.width, 432)
            size = CGSize(width: w, height: w * natural.height / max(natural.width, 1))
        }
        self.docSize = size
        self.image = Self.displayImage(imageData, maxPixels: Self.maxDisplayWidth * 3) ?? picture
        var w = size.width * DocxStyle.scale
        var h = size.height * DocxStyle.scale
        if w > Self.maxDisplayWidth {
            h = h * Self.maxDisplayWidth / w
            w = Self.maxDisplayWidth
        }
        bounds = CGRect(x: 0, y: 0, width: w, height: h)
    }

    /// A screen-sized decode of the picture. Showing the original kept a full-size bitmap per image once drawn
    /// (a 12 MP photo is ~48 MB), so scrolling a long document with many photos could run out of memory.
    static func displayImage(_ data: Data, maxPixels: CGFloat) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixels),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Full-resolution picture for PDF export that decodes when drawn and doesn't keep the bitmap afterwards.
    static func printImage(_ data: Data) -> UIImage? {
        let noCache = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, noCache),
              let cg = CGImageSourceCreateImageAtIndex(source, 0, noCache) else { return nil }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let exif = (properties?[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        let orientation: UIImage.Orientation
        switch exif {
        case 2: orientation = .upMirrored
        case 3: orientation = .down
        case 4: orientation = .downMirrored
        case 5: orientation = .leftMirrored
        case 6: orientation = .right
        case 7: orientation = .rightMirrored
        case 8: orientation = .left
        default: orientation = .up
        }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }
}

/// The raised number of a footnote or endnote. The note's own text stays in the file and is saved with it.
final class NoteAttachment: NSTextAttachment {
    var note: DocxNote?

    convenience init(note: DocxNote, scale: CGFloat = DocxStyle.scale) {
        self.init(data: nil, ofType: nil)
        self.note = note
        let text = note.label as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 8 * scale, weight: .medium), .foregroundColor: UIColor.black,
        ]
        let measured = text.size(withAttributes: attributes)
        let size = CGSize(width: ceil(measured.width) + 1, height: ceil(measured.height))
        image = UIGraphicsImageRenderer(size: size).image { _ in text.draw(at: .zero, withAttributes: attributes) }
        bounds = CGRect(x: 0, y: 4 * scale, width: size.width, height: size.height)
    }
}

/// A simple table, shown as a rendered grid and saved as a real <w:tbl>.
final class TableAttachment: NSTextAttachment {
    var table = DocxTable(rows: [])
    var rows: [[String]] { table.rows }

    convenience init(rows: [[String]]) {
        self.init(table: DocxTable(rows: rows))
    }

    convenience init(table: DocxTable) {
        self.init(data: nil, ofType: nil)
        self.table = table
        let picture = TableAttachment.render(table.displayRows, width: 300, fontSize: 11 * DocxStyle.scale)
        self.image = picture
        bounds = CGRect(origin: .zero, size: picture.size)
    }

    private static let pad: CGFloat = 5

    /// How tall each row is drawn. The first row is the bold one.
    static func rowHeights(_ rows: [[String]], width: CGFloat, fontSize: CGFloat, columnCount: Int,
                           hasHeader: Bool = true) -> [CGFloat] {
        let columnWidth = width / CGFloat(columnCount)
        let regular = UIFont.systemFont(ofSize: fontSize)
        let bold = UIFont.boldSystemFont(ofSize: fontSize)
        return rows.enumerated().map { index, row in
            var h = regular.lineHeight
            for cell in row {
                let box = (cell as NSString).boundingRect(
                    with: CGSize(width: columnWidth - 2 * pad, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin],
                    attributes: [.font: index == 0 && hasHeader ? bold : regular],
                    context: nil)
                h = max(h, ceil(box.height))
            }
            return h + 2 * pad
        }
    }

    /// `columnCount` and `hasHeader` are for the later parts of a table that is printed on several pages.
    static func render(_ rows: [[String]], width: CGFloat, fontSize: CGFloat,
                       columnCount: Int? = nil, hasHeader: Bool = true) -> UIImage {
        let columns = max(1, columnCount ?? rows.map(\.count).max() ?? 1)
        let columnWidth = width / CGFloat(columns)
        let regular = UIFont.systemFont(ofSize: fontSize)
        let bold = UIFont.boldSystemFont(ofSize: fontSize)
        let safeRows = rows.isEmpty ? [[""]] : rows
        let heights = rowHeights(safeRows, width: width, fontSize: fontSize, columnCount: columns, hasHeader: hasHeader)
        let total = max(heights.reduce(0, +), 20)
        let size = CGSize(width: width, height: total + 1)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.92, green: 0.95, blue: 1, alpha: 1).setFill()
            if hasHeader { ctx.fill(CGRect(x: 0, y: 0, width: width, height: heights[0])) }
            var y: CGFloat = 0
            for (i, row) in safeRows.enumerated() {
                for c in 0..<columns {
                    let text = c < row.count ? row[c] : ""
                    let rect = CGRect(x: CGFloat(c) * columnWidth + pad, y: y + pad,
                                      width: columnWidth - 2 * pad, height: heights[i] - 2 * pad)
                    (text as NSString).draw(with: rect, options: [.usesLineFragmentOrigin],
                                            attributes: [.font: i == 0 && hasHeader ? bold : regular, .foregroundColor: UIColor.black],
                                            context: nil)
                }
                y += heights[i]
            }
            let grid = UIBezierPath()
            var lineY: CGFloat = 0.5
            grid.move(to: CGPoint(x: 0, y: lineY)); grid.addLine(to: CGPoint(x: width, y: lineY))
            for h in heights {
                lineY += h
                grid.move(to: CGPoint(x: 0, y: lineY)); grid.addLine(to: CGPoint(x: width, y: lineY))
            }
            for c in 0...columns {
                let x = min(max(CGFloat(c) * columnWidth, 0.5), width - 0.5)
                grid.move(to: CGPoint(x: x, y: 0)); grid.addLine(to: CGPoint(x: x, y: total + 0.5))
            }
            grid.lineWidth = 1
            UIColor(white: 0.55, alpha: 1).setStroke()
            grid.stroke()
        }
    }
}

/// NSAttributedString <-> DocxModel.
enum DocxAttributed {
    static func attributedString(from model: DocxModel) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var number = 0
        for (index, block) in model.blocks.enumerated() {
            let isLast = index == model.blocks.count - 1
            switch block {
            case .paragraph(let p):
                if p.list == .numbered { number = p.listStart ?? (number + 1) } else { number = 0 }
                if p.list != .off {
                    var marker = p.runs.first ?? DocxRun(text: "")
                    marker.text = p.list == .bullet ? "• " : "\(number). "
                    marker.underline = false
                    marker.strike = false
                    marker.highlight = nil
                    marker.comments = []
                    if marker.link != nil {
                        marker.link = nil
                        marker.color = nil
                    }
                    out.append(NSAttributedString(string: marker.text, attributes: DocxStyle.attributes(run: marker, paragraph: p)))
                }
                for inline in p.inlines {
                    switch inline {
                    case .run(let r):
                        out.append(NSAttributedString(string: r.text, attributes: DocxStyle.attributes(run: r, paragraph: p)))
                    case .image(let img):
                        let attachment = ImageAttachment(imageData: img.data, ext: img.ext,
                                                         docSize: CGSize(width: img.width, height: img.height))
                        attachment.origin = img.origin.value
                        let s = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
                        s.addAttributes(DocxStyle.attributes(run: DocxRun(text: ""), paragraph: p),
                                        range: NSRange(location: 0, length: s.length))
                        out.append(s)
                    case .note(let note):
                        let s = NSMutableAttributedString(attributedString: NSAttributedString(attachment: NoteAttachment(note: note)))
                        s.addAttributes(DocxStyle.attributes(run: DocxRun(text: ""), paragraph: p),
                                        range: NSRange(location: 0, length: s.length))
                        out.append(s)
                    }
                }
                if !isLast {
                    var end = p.runs.last ?? DocxRun(text: "")
                    end.comments = []
                    if end.link != nil {
                        end.link = nil
                        end.color = nil
                        end.underline = false
                    }
                    out.append(NSAttributedString(string: "\n", attributes: DocxStyle.attributes(run: end, paragraph: p)))
                }
            case .table(let t):
                number = 0
                let s = NSMutableAttributedString(attributedString: NSAttributedString(attachment: TableAttachment(table: t)))
                s.addAttributes(DocxStyle.bodyAttributes, range: NSRange(location: 0, length: s.length))
                out.append(s)
                if !isLast { out.append(NSAttributedString(string: "\n", attributes: DocxStyle.bodyAttributes)) }
            }
        }
        return out
    }

    static func model(from attr: NSAttributedString) -> DocxModel {
        let ns = attr.string as NSString
        var blocks: [DocxBlock] = []
        for range in paragraphRanges(ns) {
            let pAttrs = paragraphAttributes(attr, range)
            var para = DocxParagraph()
            para.heading = pAttrs[.docxHeading] as? Int ?? 0
            para.origin.value = DocxSource.origin(pAttrs[.docxOrigin])
            if let ps = pAttrs[.paragraphStyle] as? NSParagraphStyle { para.alignment = DocxStyle.alignment(ps.alignment) }
            var content = range
            let line = ns.substring(with: range)
            if let prefix = listPrefix(line) {
                para.list = prefix.kind
                para.marker.value = (line as NSString).substring(to: prefix.length)
                var followsItem = false
                if case .paragraph(let previous)? = blocks.last { followsItem = previous.list == .numbered }
                if prefix.kind == .numbered, !followsItem,
                   let number = Int(String(line.prefix { $0.isNumber })), number > 1 {
                    para.listStart = number
                }
                content = NSRange(location: range.location + prefix.length, length: range.length - prefix.length)
            }

            var current = para
            var emittedTable = false
            attr.enumerateAttributes(in: content, options: []) { attrs, r, _ in
                if let attachment = attrs[.attachment] as? NSTextAttachment {
                    for _ in 0..<r.length {
                        if let table = attachment as? TableAttachment {
                            if !current.inlines.isEmpty { blocks.append(.paragraph(current)) }
                            blocks.append(.table(table.table))
                            current.inlines = []
                            emittedTable = true
                        } else if let mark = attachment as? NoteAttachment {
                            if let note = mark.note { current.inlines.append(.note(note)) }
                        } else if let pic = Self.image(from: attachment) {
                            current.inlines.append(.image(pic))
                        }
                    }
                    return
                }
                let text = ns.substring(with: r).replacingOccurrences(of: "\u{FFFC}", with: "")
                if text.isEmpty { return }
                let newRun = Self.run(from: attrs, text: text, heading: para.heading)
                if case .run(var last)? = current.inlines.last, last.sameStyle(as: newRun) {
                    last.text += newRun.text
                    current.inlines[current.inlines.count - 1] = .run(last)
                } else {
                    current.inlines.append(.run(newRun))
                }
            }
            if !(emittedTable && current.inlines.isEmpty) { blocks.append(.paragraph(current)) }
        }
        if blocks.isEmpty { blocks = [.paragraph(DocxParagraph())] }
        return DocxModel(blocks: blocks)
    }

    /// "• " or "12. " / "3) " at the start of a paragraph. Length is in UTF-16 units.
    static func listPrefix(_ s: String) -> (kind: DocxListKind, length: Int)? {
        if s.hasPrefix("• ") { return (.bullet, 2) }
        let u = Array(s.utf16)
        var digits = 0
        while digits < u.count, u[digits] >= 48, u[digits] <= 57 { digits += 1 }
        guard digits > 0, digits <= 3, u.count >= digits + 2 else { return nil }
        guard u[digits] == 46 || u[digits] == 41, u[digits + 1] == 32 else { return nil }
        return (.numbered, digits + 2)
    }

    /// Paragraph content ranges (without the terminator). Always at least one.
    static func paragraphRanges(_ ns: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        for i in 0..<ns.length {
            let c = ns.character(at: i)
            if c == 10 || c == 0x2029 {
                ranges.append(NSRange(location: start, length: i - start))
                start = i + 1
            }
        }
        ranges.append(NSRange(location: start, length: ns.length - start))
        return ranges
    }

    private static func paragraphAttributes(_ attr: NSAttributedString, _ range: NSRange) -> [NSAttributedString.Key: Any] {
        guard range.location < attr.length else { return [:] }
        return attr.attributes(at: range.location, effectiveRange: nil)
    }

    private static func run(from attrs: [NSAttributedString.Key: Any], text: String, heading: Int) -> DocxRun {
        var r = DocxRun(text: text)
        if let font = attrs[.font] as? UIFont {
            let traits = font.fontDescriptor.symbolicTraits
            r.bold = traits.contains(.traitBold)
            r.italic = traits.contains(.traitItalic)
            let size = DocxStyle.docSize(font)
            let standard = heading > 0 ? DocxMetrics.headingSize(heading) : DocxMetrics.bodySize
            r.size = abs(size - standard) < 0.01 ? nil : size
        }
        if heading > 0 { r.bold = false }
        r.underline = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        r.strike = ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0
        if let c = attrs[.foregroundColor] as? UIColor, let hex = DocxStyle.hex(c), hex != "000000" {
            if !(heading > 0 && hex == DocxMetrics.headingColorHex) { r.color = hex }
        }
        if let bg = attrs[.backgroundColor] as? UIColor, let hex = DocxStyle.hex(bg) { r.highlight = hex }
        r.link = attrs[.docxLink] as? String
        r.comments = attrs[.docxComments] as? [String] ?? []
        r.format.value = DocxSource.format(attrs[.docxFormat])
        return r
    }

    private static func image(from attachment: NSTextAttachment) -> DocxImage? {
        if let a = attachment as? ImageAttachment, !a.imageData.isEmpty {
            return DocxImage(data: a.imageData, ext: a.ext, width: Double(a.docSize.width), height: Double(a.docSize.height),
                             origin: Carried(a.origin))
        }
        // Pasted pictures arrive as plain attachments.
        var found = attachment.image
        if found == nil, let data = attachment.contents ?? attachment.fileWrapper?.regularFileContents {
            found = UIImage(data: data)
        }
        guard let picture = found, let png = picture.pngData() else { return nil }
        var size = attachment.bounds.size
        if size.width <= 0 || size.height <= 0 { size = picture.size } else {
            size = CGSize(width: size.width / DocxStyle.scale, height: size.height / DocxStyle.scale)
        }
        return DocxImage(data: png, ext: "png", width: Double(size.width), height: Double(size.height))
    }
}
