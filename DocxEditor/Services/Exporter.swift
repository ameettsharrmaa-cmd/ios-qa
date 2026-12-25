import UIKit

/// PDF, RTF and plain-text export of the editor's attributed text.
enum Exporter {
    static let page = CGRect(x: 0, y: 0, width: 612, height: 792) // US Letter
    static let margin: CGFloat = 72

    /// Converts on-screen sizes back to document sizes and swaps attachments for print versions.
    static func printable(_ attr: NSAttributedString, helvetica: Bool = false, attachmentsAsText: Bool = false) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: attr)
        let full = NSRange(location: 0, length: m.length)
        m.removeAttribute(.docxHeading, range: full)
        m.enumerateAttribute(.docxLink, in: full, options: []) { value, range, _ in
            guard let address = value as? String else { return }
            m.removeAttribute(.docxLink, range: range)
            if helvetica, let url = URL(string: address) { m.addAttribute(.link, value: url, range: range) } // rich text keeps links
        }
        m.enumerateAttribute(.font, in: full, options: []) { value, range, _ in
            guard let font = value as? UIFont else { return }
            let size = font.pointSize / DocxStyle.scale
            m.addAttribute(.font, value: helvetica ? helveticaFont(like: font, size: size) : font.withSize(size), range: range)
        }
        m.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, range, _ in
            guard let style = value as? NSParagraphStyle,
                  let p = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            p.paragraphSpacing /= DocxStyle.scale
            p.paragraphSpacingBefore /= DocxStyle.scale
            p.headIndent /= DocxStyle.scale
            p.firstLineHeadIndent /= DocxStyle.scale
            m.addAttribute(.paragraphStyle, value: p, range: range)
        }

        var attachments: [(NSRange, NSTextAttachment)] = []
        m.enumerateAttribute(.attachment, in: full, options: []) { value, range, _ in
            if let a = value as? NSTextAttachment { attachments.append((range, a)) }
        }
        let width = page.width - 2 * margin
        for (range, attachment) in attachments.reversed() {
            var attrs = m.attributes(at: range.location, effectiveRange: nil)
            attrs.removeValue(forKey: .attachment)
            if attachmentsAsText {
                var text = (attachment as? TableAttachment)?.rows.map { $0.joined(separator: "\t") }.joined(separator: "\n") ?? ""
                if let note = (attachment as? NoteAttachment)?.note { text = "[\(note.label)]" }
                m.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attrs))
                continue
            }
            var printed = NSTextAttachment()
            if let note = (attachment as? NoteAttachment)?.note {
                printed = NoteAttachment(note: note, scale: 1)
            } else if let table = attachment as? TableAttachment {
                let parts = NSMutableAttributedString()
                for picture in tableParts(table.table.displayRows, width: width) {
                    let part = NSTextAttachment()
                    part.image = picture
                    // One row can still be taller than a page: then it is made smaller.
                    let scale = min(1, tallest / picture.size.height)
                    part.bounds = CGRect(x: 0, y: 0, width: picture.size.width * scale, height: picture.size.height * scale)
                    if parts.length > 0 { parts.append(NSAttributedString(string: "\n")) }
                    parts.append(NSAttributedString(attachment: part))
                }
                parts.addAttributes(attrs, range: NSRange(location: 0, length: parts.length))
                m.replaceCharacters(in: range, with: parts)
                continue
            } else {
                // The editor shows a screen-sized thumbnail: print from the original bytes, decoded while drawing
                // and not kept, so a document with dozens of photos doesn't hold every full-size bitmap at once.
                printed.image = (attachment as? ImageAttachment).flatMap { ImageAttachment.printImage($0.imageData) }
                    ?? attachment.image
                var size = (attachment as? ImageAttachment)?.docSize
                    ?? CGSize(width: attachment.bounds.width / DocxStyle.scale, height: attachment.bounds.height / DocxStyle.scale)
                if size.width > width { size = CGSize(width: width, height: size.height * width / size.width) }
                if size.height > tallest { size = CGSize(width: size.width * tallest / size.height, height: tallest) }
                printed.bounds = CGRect(origin: .zero, size: size)
            }
            let replacement = NSMutableAttributedString(attributedString: NSAttributedString(attachment: printed))
            replacement.addAttributes(attrs, range: NSRange(location: 0, length: replacement.length))
            m.replaceCharacters(in: range, with: replacement)
        }
        return m
    }

    /// The tallest picture that fits on a page. A taller one would end the PDF there: it fits on no page.
    private static var tallest: CGFloat { page.height - 2 * margin - 20 }

    /// A table as pictures that each fit on a page, split between rows.
    private static func tableParts(_ rows: [[String]], width: CGFloat) -> [UIImage] {
        let columns = max(1, rows.map(\.count).max() ?? 1)
        let heights = TableAttachment.rowHeights(rows, width: width, fontSize: 10, columnCount: columns)
        var groups: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (i, height) in heights.enumerated() {
            if i > start, used + height > tallest - 1 {
                groups.append(start..<i)
                start = i
                used = 0
            }
            used += height
        }
        groups.append(start..<rows.count)
        return groups.map { group in
            TableAttachment.render(Array(rows[group]), width: width, fontSize: 10, columnCount: columns, hasHeader: group.lowerBound == 0)
        }
    }

    static func pdf(_ attr: NSAttributedString) -> Data {
        let storage = NSTextStorage(attributedString: printable(attr))
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let size = CGSize(width: page.width - 2 * margin, height: page.height - 2 * margin)
        var containers: [NSTextContainer] = []
        // Safety cap only (the loop also stops once a page takes no glyphs). It was 500, which silently
        // dropped everything after page 500 of a long document.
        while containers.count < 10_000 {
            let container = NSTextContainer(size: size)
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            containers.append(container)
            let range = layout.glyphRange(for: container)
            if range.length == 0 || NSMaxRange(range) >= layout.numberOfGlyphs { break }
        }
        let renderer = UIGraphicsPDFRenderer(bounds: page)
        return renderer.pdfData { context in
            for container in containers {
                context.beginPage()
                let range = layout.glyphRange(for: container)
                let origin = CGPoint(x: margin, y: margin)
                layout.drawBackground(forGlyphRange: range, at: origin)
                layout.drawGlyphs(forGlyphRange: range, at: origin)
            }
        }
    }

    static func rtf(_ attr: NSAttributedString) -> Data? {
        let text = printable(attr, helvetica: true, attachmentsAsText: true)
        return try? text.data(from: NSRange(location: 0, length: text.length),
                              documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    static func plainText(_ attr: NSAttributedString) -> Data {
        Data(DocxAttributed.model(from: attr).plainText.utf8)
    }

    private static func helveticaFont(like font: UIFont, size: CGFloat) -> UIFont {
        let traits = font.fontDescriptor.symbolicTraits
        let name: String
        switch (traits.contains(.traitBold), traits.contains(.traitItalic)) {
        case (true, true): name = "Helvetica-BoldOblique"
        case (true, false): name = "Helvetica-Bold"
        case (false, true): name = "Helvetica-Oblique"
        case (false, false): name = "Helvetica"
        }
        return UIFont(name: name, size: size) ?? font.withSize(size)
    }
}
