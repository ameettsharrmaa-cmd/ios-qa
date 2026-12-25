import SwiftUI
import UIKit

/// Owns the UITextView and applies formatting to its text storage.
@MainActor
final class EditorController: NSObject, ObservableObject {
    @Published var bold = false
    @Published var italic = false
    @Published var underline = false
    @Published var strike = false
    @Published var fontSize: Double = DocxMetrics.bodySize
    @Published var heading = 0
    @Published var alignment: DocxAlignment = .left
    @Published var list: DocxListKind = .off
    /// Text colour at the caret, RRGGBB.
    @Published private(set) var colorHex = "000000"
    @Published private(set) var wordCount = 0

    private(set) var isDirty = false
    weak var textView: UITextView?
    /// The text itself, kept so that it can still be saved when the text view is already gone.
    private var storage: NSTextStorage?
    /// Called after every content change (typing or formatting) — the view schedules autosave.
    var onChange: (@MainActor () -> Void)?

    /// The table the user tapped, open in the cell editor.
    @Published var editingTable: TableEdit?

    struct TableEdit: Identifiable {
        let id = UUID()
        let location: Int
        let table: DocxTable
    }

    private var internalEdit = false
    private var countTask: Task<Void, Never>?

    func attach(_ tv: UITextView) {
        textView = tv
        storage = tv.textStorage
        Task { @MainActor [weak self] in
            self?.refreshState()
            self?.recount()
        }
    }

    /// nil = there is no text yet. Never an empty document: saving that would erase the file.
    func snapshot() -> NSAttributedString? {
        guard let text = textView?.textStorage ?? storage else { return nil }
        return NSAttributedString(attributedString: text)
    }

    /// The first page or so, for the export preview. Never touches the rest of a long document.
    func opening(_ limit: Int = 1500) -> DocxModel {
        guard let storage = textView?.textStorage else { return .empty }
        let range = NSRange(location: 0, length: min(limit, storage.length))
        return DocxAttributed.model(from: storage.attributedSubstring(from: range))
    }

    func markSaved() { isDirty = false }

    func stats() -> TextTools.Stats { TextTools.stats(textView?.textStorage.string ?? "") }

    func dismissKeyboard() { textView?.resignFirstResponder() }

    // MARK: State

    fileprivate func contentChanged() {
        isDirty = true
        onChange?()
        countTask?.cancel()
        countTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.recount()
        }
    }

    func recount() {
        wordCount = TextTools.wordCount(textView?.textStorage.string ?? "")
    }

    func refreshState() {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let selection = tv.selectedRange
        let attrs: [NSAttributedString.Key: Any]
        if selection.length > 0, selection.location < storage.length {
            attrs = storage.attributes(at: selection.location, effectiveRange: nil)
        } else {
            attrs = tv.typingAttributes
        }
        let font = attrs[.font] as? UIFont
        let traits = font?.fontDescriptor.symbolicTraits ?? []
        bold = traits.contains(.traitBold)
        italic = traits.contains(.traitItalic)
        underline = ((attrs[.underlineStyle] as? Int) ?? 0) != 0
        strike = ((attrs[.strikethroughStyle] as? Int) ?? 0) != 0
        heading = attrs[.docxHeading] as? Int ?? 0
        let hex = (attrs[.foregroundColor] as? UIColor).flatMap { DocxStyle.hex($0) } ?? "000000"
        if hex != colorHex { colorHex = hex }
        fontSize = font.map { DocxStyle.docSize($0) } ?? DocxMetrics.bodySize
        alignment = (attrs[.paragraphStyle] as? NSParagraphStyle).map { DocxStyle.alignment($0.alignment) } ?? .left
        let ns = storage.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: min(selection.location, ns.length), length: 0))
        list = DocxAttributed.listPrefix(ns.substring(with: paragraph))?.kind ?? .off
    }

    // MARK: Character formatting

    func toggleBold() { toggleTrait(.traitBold) }
    func toggleItalic() { toggleTrait(.traitItalic) }
    func toggleUnderline() { toggleLine(.underlineStyle) }
    func toggleStrikethrough() { toggleLine(.strikethroughStyle) }

    func setFontSize(_ size: Double) {
        transformFonts { DocxStyle.withSize($0, size) }
    }

    func setTextColor(hex: String) {
        setAttribute(.foregroundColor, DocxStyle.color(hex: hex) ?? UIColor.black)
    }

    func setHighlight(hex: String?) {
        setAttribute(.backgroundColor, hex.flatMap { DocxStyle.color(hex: $0) })
    }

    private func toggleTrait(_ trait: UIFontDescriptor.SymbolicTraits) {
        guard let tv = textView else { return }
        let selection = tv.selectedRange
        var allOn = true
        if selection.length > 0 {
            tv.textStorage.enumerateAttribute(.font, in: selection, options: []) { value, _, _ in
                let has = (value as? UIFont)?.fontDescriptor.symbolicTraits.contains(trait) ?? false
                if !has { allOn = false }
            }
        } else {
            allOn = (tv.typingAttributes[.font] as? UIFont)?.fontDescriptor.symbolicTraits.contains(trait) ?? false
        }
        let turnOn = !allOn
        transformFonts { DocxStyle.withTrait($0, trait, on: turnOn) }
        Haptics.tap()
    }

    private func toggleLine(_ key: NSAttributedString.Key) {
        guard let tv = textView else { return }
        let selection = tv.selectedRange
        var allOn = true
        if selection.length > 0 {
            tv.textStorage.enumerateAttribute(key, in: selection, options: []) { value, _, _ in
                if ((value as? Int) ?? 0) == 0 { allOn = false }
            }
        } else {
            allOn = ((tv.typingAttributes[key] as? Int) ?? 0) != 0
        }
        setAttribute(key, allOn ? nil : NSUnderlineStyle.single.rawValue)
        Haptics.tap()
    }

    private func setAttribute(_ key: NSAttributedString.Key, _ value: Any?) {
        guard let tv = textView else { return }
        let selection = tv.selectedRange
        if selection.length > 0 {
            let storage = tv.textStorage
            storage.beginEditing()
            if let value {
                storage.addAttribute(key, value: value, range: selection)
            } else {
                storage.removeAttribute(key, range: selection)
            }
            storage.endEditing()
            tv.selectedRange = selection
            contentChanged()
        }
        var typing = tv.typingAttributes
        if let value { typing[key] = value } else { typing.removeValue(forKey: key) }
        tv.typingAttributes = typing
        refreshState()
    }

    private func transformFonts(_ transform: (UIFont) -> UIFont) {
        guard let tv = textView else { return }
        let selection = tv.selectedRange
        let fallback = DocxStyle.font(size: DocxMetrics.bodySize, bold: false, italic: false)
        if selection.length > 0 {
            let storage = tv.textStorage
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: selection, options: []) { value, range, _ in
                storage.addAttribute(.font, value: transform((value as? UIFont) ?? fallback), range: range)
            }
            storage.endEditing()
            tv.selectedRange = selection
            contentChanged()
        }
        var typing = tv.typingAttributes
        typing[.font] = transform((typing[.font] as? UIFont) ?? fallback)
        tv.typingAttributes = typing
        refreshState()
    }

    // MARK: Paragraph formatting

    func setHeading(_ level: Int) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let selection = tv.selectedRange
        let range = (storage.string as NSString).paragraphRange(for: selection)
        let size = level > 0 ? DocxMetrics.headingSize(level) : DocxMetrics.bodySize
        let color: UIColor = level > 0 ? DocxStyle.headingColor : .black
        if range.length > 0 {
            storage.beginEditing()
            storage.enumerateAttribute(.font, in: range, options: []) { value, sub, _ in
                let italic = (value as? UIFont)?.fontDescriptor.symbolicTraits.contains(.traitItalic) ?? false
                storage.addAttribute(.font, value: DocxStyle.font(size: size, bold: level > 0, italic: italic), range: sub)
            }
            if level > 0 {
                storage.addAttribute(.docxHeading, value: level, range: range)
            } else {
                storage.removeAttribute(.docxHeading, range: range)
            }
            storage.addAttribute(.foregroundColor, value: color, range: range)
            storage.enumerateAttribute(.paragraphStyle, in: range, options: []) { value, sub, _ in
                let style = DocxStyle.mutableStyle(value)
                DocxStyle.applySpacing(style, heading: level)
                storage.addAttribute(.paragraphStyle, value: style, range: sub)
            }
            storage.endEditing()
            tv.selectedRange = selection
            contentChanged()
        }
        var typing = tv.typingAttributes
        typing[.font] = DocxStyle.font(size: size, bold: level > 0, italic: false)
        typing[.foregroundColor] = color
        if level > 0 { typing[.docxHeading] = level } else { typing.removeValue(forKey: .docxHeading) }
        let style = DocxStyle.mutableStyle(typing[.paragraphStyle])
        DocxStyle.applySpacing(style, heading: level)
        typing[.paragraphStyle] = style
        tv.typingAttributes = typing
        refreshState()
        Haptics.tap()
    }

    func setAlignment(_ alignment: DocxAlignment) {
        updateParagraphs { $0.alignment = DocxStyle.textAlignment(alignment) }
        Haptics.tap()
    }

    private func updateParagraphs(_ change: (NSMutableParagraphStyle) -> Void) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let selection = tv.selectedRange
        let range = (storage.string as NSString).paragraphRange(for: selection)
        if range.length > 0 {
            storage.beginEditing()
            storage.enumerateAttribute(.paragraphStyle, in: range, options: []) { value, sub, _ in
                let style = DocxStyle.mutableStyle(value)
                change(style)
                storage.addAttribute(.paragraphStyle, value: style, range: sub)
            }
            storage.endEditing()
            tv.selectedRange = selection
            contentChanged()
        }
        var typing = tv.typingAttributes
        let style = DocxStyle.mutableStyle(typing[.paragraphStyle])
        change(style)
        typing[.paragraphStyle] = style
        tv.typingAttributes = typing
        refreshState()
    }

    /// Adds or removes "• " / "1. " markers on every paragraph in the selection.
    func toggleList(_ kind: DocxListKind) {
        guard let tv = textView, kind != .off else { return }
        let storage = tv.textStorage
        let ns = storage.string as NSString
        let selection = tv.selectedRange
        let whole = ns.paragraphRange(for: selection)
        var paragraphs: [NSRange] = []
        ns.enumerateSubstrings(in: whole, options: [.byParagraphs, .substringNotRequired]) { _, sub, _, _ in
            paragraphs.append(sub)
        }
        if paragraphs.isEmpty { paragraphs = [NSRange(location: whole.location, length: 0)] }
        let removing = paragraphs.allSatisfy { DocxAttributed.listPrefix(ns.substring(with: $0))?.kind == kind }

        storage.beginEditing()
        var delta = 0
        var number = 0
        var lastEnd = selection.location
        for p in paragraphs {
            let current = NSRange(location: p.location + delta, length: p.length)
            let text = (storage.string as NSString).substring(with: current)
            let existing = DocxAttributed.listPrefix(text)?.length ?? 0
            var marker = ""
            if !removing {
                number += 1
                marker = kind == .bullet ? "• " : "\(number). "
            }
            var attrs: [NSAttributedString.Key: Any]
            if current.location < storage.length && current.length > 0 {
                attrs = storage.attributes(at: current.location, effectiveRange: nil)
            } else {
                attrs = tv.typingAttributes
            }
            attrs.removeValue(forKey: .attachment)
            attrs.removeValue(forKey: .underlineStyle)
            attrs.removeValue(forKey: .strikethroughStyle)
            attrs.removeValue(forKey: .backgroundColor)
            let style = DocxStyle.mutableStyle(attrs[.paragraphStyle])
            DocxStyle.applyList(style, isList: !removing)
            attrs[.paragraphStyle] = style
            storage.replaceCharacters(in: NSRange(location: current.location, length: existing),
                                      with: NSAttributedString(string: marker, attributes: attrs))
            let markerLength = (marker as NSString).length
            let newLength = current.length - existing + markerLength
            if newLength > 0 {
                storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: current.location, length: newLength))
            }
            delta += markerLength - existing
            lastEnd = current.location + newLength
        }
        storage.endEditing()

        var typing = tv.typingAttributes
        let typingStyle = DocxStyle.mutableStyle(typing[.paragraphStyle])
        DocxStyle.applyList(typingStyle, isList: !removing)
        typing[.paragraphStyle] = typingStyle
        tv.selectedRange = NSRange(location: min(lastEnd, storage.length), length: 0)
        tv.typingAttributes = typing
        tv.undoManager?.removeAllActions()
        contentChanged()
        refreshState()
        Haptics.tap()
    }

    // MARK: Inserting

    func insertImage(_ image: UIImage) {
        let hasAlpha: Bool = {
            guard let info = image.cgImage?.alphaInfo else { return false }
            return info == .first || info == .last || info == .premultipliedFirst || info == .premultipliedLast
        }()
        var picture = image
        let longest = max(image.size.width * image.scale, image.size.height * image.scale)
        if longest > 1600 {
            let factor = 1600 / longest
            let size = CGSize(width: (image.size.width * image.scale * factor).rounded(),
                              height: (image.size.height * image.scale * factor).rounded())
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = !hasAlpha
            picture = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }
        let encoded = hasAlpha ? picture.pngData() : picture.jpegData(compressionQuality: 0.85)
        guard let data = encoded else { return }
        let pixelWidth = picture.size.width * picture.scale
        let pixelHeight = picture.size.height * picture.scale
        var width = min(pixelWidth / 2, 432) // ~144 dpi, at most 6 inches wide
        var height = width * pixelHeight / max(pixelWidth, 1)
        if height > 600 {
            width = width * 600 / height
            height = 600
        }
        let attachment = ImageAttachment(imageData: data, ext: hasAlpha ? "png" : "jpeg",
                                         docSize: CGSize(width: width, height: height))
        insertBlock(attachment)
    }

    func insertTable(_ rows: [[String]]) {
        insertBlock(TableAttachment(rows: rows))
    }

    /// A tap on a table opens its cells for editing.
    @objc func tapped(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let tv = textView, tv.textStorage.length > 0 else { return }
        var point = gesture.location(in: tv)
        point.x -= tv.textContainerInset.left
        point.y -= tv.textContainerInset.top
        let glyph = tv.layoutManager.glyphIndex(for: point, in: tv.textContainer)
        let box = tv.layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tv.textContainer)
        let location = tv.layoutManager.characterIndexForGlyph(at: glyph)
        guard box.contains(point), location < tv.textStorage.length,
              let table = tv.textStorage.attribute(.attachment, at: location, effectiveRange: nil) as? TableAttachment else { return }
        dismissKeyboard()
        editingTable = TableEdit(location: location, table: table.table.editable)
    }

    func updateTable(_ table: DocxTable, at location: Int, quiet: Bool = false) {
        guard let tv = textView, location < tv.textStorage.length,
              tv.textStorage.attribute(.attachment, at: location, effectiveRange: nil) is TableAttachment else { return }
        let range = NSRange(location: location, length: 1)
        tv.textStorage.addAttribute(.attachment, value: TableAttachment(table: table), range: range)
        tv.layoutManager.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        tv.layoutManager.invalidateDisplay(forCharacterRange: range)
        contentChanged()
        if !quiet { Haptics.success() }
    }

    /// Inserts an attachment as its own paragraph at the caret.
    private func insertBlock(_ attachment: NSTextAttachment) {
        guard let tv = textView else { return }
        let storage = tv.textStorage
        let selection = tv.selectedRange
        let ns = storage.string as NSString
        let attrs = DocxStyle.bodyAttributes
        let block = NSMutableAttributedString()
        if selection.location > 0 && ns.character(at: selection.location - 1) != 10 {
            block.append(NSAttributedString(string: "\n", attributes: attrs))
        }
        let item = NSMutableAttributedString(attributedString: NSAttributedString(attachment: attachment))
        item.addAttributes(attrs, range: NSRange(location: 0, length: item.length))
        block.append(item)
        block.append(NSAttributedString(string: "\n", attributes: attrs))
        storage.replaceCharacters(in: selection, with: block)
        tv.selectedRange = NSRange(location: selection.location + block.length, length: 0)
        tv.typingAttributes = attrs
        tv.undoManager?.removeAllActions()
        tv.scrollRangeToVisible(tv.selectedRange)
        contentChanged()
        refreshState()
        Haptics.success()
    }

    // MARK: Find & replace

    func matchCount(_ query: String, caseSensitive: Bool) -> Int {
        TextTools.ranges(of: query, in: textView?.textStorage.string ?? "", caseSensitive: caseSensitive).count
    }

    @discardableResult
    func findNext(_ query: String, caseSensitive: Bool) -> Bool {
        guard let tv = textView else { return false }
        let found = TextTools.ranges(of: query, in: tv.textStorage.string, caseSensitive: caseSensitive)
        guard let first = found.first else { return false }
        let after = NSMaxRange(tv.selectedRange)
        let next = found.first { $0.location >= after } ?? first
        tv.selectedRange = next
        tv.scrollRangeToVisible(next)
        refreshState()
        return true
    }

    func replaceCurrent(_ query: String, with replacement: String, caseSensitive: Bool) {
        guard let tv = textView else { return }
        let selection = tv.selectedRange
        let ns = tv.textStorage.string as NSString
        if selection.length > 0, NSMaxRange(selection) <= ns.length {
            let selected = ns.substring(with: selection)
            let matches = caseSensitive ? selected == query : selected.caseInsensitiveCompare(query) == .orderedSame
            if matches {
                tv.textStorage.replaceCharacters(in: selection, with: replacement)
                tv.selectedRange = NSRange(location: selection.location + (replacement as NSString).length, length: 0)
                tv.undoManager?.removeAllActions()
                contentChanged()
            }
        }
        findNext(query, caseSensitive: caseSensitive)
    }

    func replaceAll(_ query: String, with replacement: String, caseSensitive: Bool) -> Int {
        guard let tv = textView else { return 0 }
        let count = TextTools.replaceAll(query, with: replacement, in: tv.textStorage, caseSensitive: caseSensitive)
        if count > 0 {
            tv.selectedRange = NSRange(location: 0, length: 0)
            tv.undoManager?.removeAllActions()
            contentChanged()
            refreshState()
        }
        return count
    }

    // MARK: Typing behaviour

    private func replace(_ tv: UITextView, _ range: NSRange, with text: String) {
        guard let start = tv.position(from: tv.beginningOfDocument, offset: range.location),
              let end = tv.position(from: start, offset: range.length),
              let textRange = tv.textRange(from: start, to: end) else { return }
        internalEdit = true
        tv.replace(textRange, withText: text)
        internalEdit = false
    }
}

extension EditorController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension EditorController: UITextViewDelegate {
    func textViewDidChange(_ textView: UITextView) {
        contentChanged()
    }

    func textViewDidChangeSelection(_ textView: UITextView) {
        refreshState()
    }

    /// Text typed right after a link or commented text is ordinary text, as in Word. Inside it, it stays part of it.
    private func leaveLink(_ textView: UITextView, at range: NSRange) {
        if range.length == 0, let ids = textView.typingAttributes[.docxComments] as? [String] {
            let storage = textView.textStorage
            let next = range.location < storage.length
                ? storage.attribute(.docxComments, at: range.location, effectiveRange: nil) as? [String] : nil
            if next != ids { textView.typingAttributes.removeValue(forKey: .docxComments) }
        }
        guard range.length == 0, let link = textView.typingAttributes[.docxLink] as? String else { return }
        let storage = textView.textStorage
        if range.location < storage.length,
           storage.attribute(.docxLink, at: range.location, effectiveRange: nil) as? String == link { return }
        var typing = textView.typingAttributes
        typing.removeValue(forKey: .docxLink)
        typing.removeValue(forKey: .underlineStyle)
        typing[.foregroundColor] = typing[.docxHeading] != nil ? DocxStyle.headingColor : UIColor.black
        textView.typingAttributes = typing
    }

    /// Return continues a list ("• " / "n. "), ends it on an empty item, and leaves headings
    /// so the next paragraph is body text.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        guard !internalEdit else { return true }
        leaveLink(textView, at: range)
        guard text == "\n" else { return true }
        let storage = textView.textStorage
        let ns = storage.string as NSString
        let paragraph = ns.paragraphRange(for: NSRange(location: min(range.location, ns.length), length: 0))
        var line = ns.substring(with: paragraph)
        if line.hasSuffix("\n") { line.removeLast() }

        if let prefix = DocxAttributed.listPrefix(line) {
            if (line as NSString).length == prefix.length {
                replace(textView, NSRange(location: paragraph.location, length: prefix.length), with: "")
                updateParagraphs { DocxStyle.applyList($0, isList: false) }
                return false
            }
            var marker = "• "
            if prefix.kind == .numbered {
                let current = Int(String(line.prefix { $0.isNumber })) ?? 0
                marker = "\(current + 1). "
            }
            replace(textView, range, with: "\n" + marker)
            contentChanged()
            return false
        }

        let inHeading = (paragraph.location < storage.length
            && storage.attribute(.docxHeading, at: paragraph.location, effectiveRange: nil) != nil)
            || textView.typingAttributes[.docxHeading] != nil
        if inHeading {
            replace(textView, range, with: "\n")
            textView.typingAttributes = DocxStyle.bodyAttributes
            contentChanged()
            refreshState()
            return false
        }
        return true
    }
}

/// UITextView wrapper. TextKit 1 is used on purpose: attachments and direct
/// NSTextStorage edits behave predictably there.
struct RichTextEditor: UIViewRepresentable {
    let controller: EditorController
    let initial: NSAttributedString

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView(usingTextLayoutManager: false)
        tv.overrideUserInterfaceStyle = .light // the page is always white paper
        tv.backgroundColor = .white
        tv.textContainerInset = UIEdgeInsets(top: 22, left: 16, bottom: 60, right: 16)
        tv.allowsEditingTextAttributes = true
        tv.alwaysBounceVertical = true
        tv.keyboardDismissMode = .interactive
        tv.autocorrectionType = .yes
        tv.attributedText = initial
        tv.typingAttributes = initial.length == 0 ? DocxStyle.bodyAttributes
            : initial.attributes(at: 0, effectiveRange: nil).filter { $0.key != .attachment }
        tv.selectedRange = NSRange(location: 0, length: 0)
        tv.accessibilityIdentifier = "editorText"
        tv.delegate = controller
        let tap = UITapGestureRecognizer(target: controller, action: #selector(EditorController.tapped(_:)))
        tap.cancelsTouchesInView = false
        tap.delegate = controller
        tv.addGestureRecognizer(tap)
        controller.attach(tv)
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {}
}
