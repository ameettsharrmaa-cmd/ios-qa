import Foundation

/// The text of an editor field with its selection. Positions count UTF-16 units, as on Android.
struct RichTextValue: Equatable {
    var text: String = ""
    var selectionStart: Int = 0
    var selectionEnd: Int = 0

    init(_ text: String = "", selectionStart: Int = 0, selectionEnd: Int = 0) {
        self.text = text
        self.selectionStart = selectionStart
        self.selectionEnd = selectionEnd
    }

    var isCollapsed: Bool { selectionStart == selectionEnd }
    var length: Int { text.utf16.count }
}

struct FormattingSpan: Equatable {
    var start: Int
    var end: Int
    var isBold: Bool = false
    var isItalic: Bool = false
    var isUnderline: Bool = false
    var fontSize: Int? = nil
}

/// Port of `core/util/RichTextState.kt`: text with bold / italic / underline / size spans.
///
/// With a selection, the toggles change the spans of the selected range. With only a cursor, they change
/// the "active" flags, and the next typed characters get that formatting. Undo and redo keep 50 steps.
final class RichTextState {
    private(set) var textFieldValue = RichTextValue()
    private(set) var spans: [FormattingSpan] = []

    private(set) var activeBold = false
    private(set) var activeItalic = false
    private(set) var activeUnderline = false
    private(set) var activeFontSize: Int?

    private struct Snapshot {
        let value: RichTextValue
        let spans: [FormattingSpan]
    }

    private var undoStack: [Snapshot] = []
    private var redoStack: [Snapshot] = []
    private let maxHistory = AppConstants.maxUndoStackSize

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoDepth: Int { undoStack.count }

    func setInitialText(_ text: String) {
        textFieldValue = RichTextValue(text)
        spans.removeAll()
        undoStack.removeAll()
        redoStack.removeAll()
    }

    /// Start from the paragraphs of a Word file: one line per paragraph, with its formatting as a span.
    func setInitialParagraphs(_ paragraphs: [DocxParagraph]) {
        setInitialText(paragraphs.map { $0.text }.joined(separator: "\n"))
        var offset = 0
        for paragraph in paragraphs {
            let length = paragraph.text.utf16.count
            let formatted = paragraph.isBold || paragraph.isItalic || paragraph.isUnderline || paragraph.fontSize != 12
            if length > 0 && formatted {
                spans.append(FormattingSpan(start: offset, end: offset + length, isBold: paragraph.isBold,
                                            isItalic: paragraph.isItalic, isUnderline: paragraph.isUnderline,
                                            fontSize: paragraph.fontSize))
            }
            offset += length + 1
        }
    }

    func select(_ start: Int, _ end: Int) {
        var value = textFieldValue
        value.selectionStart = min(max(start, 0), value.length)
        value.selectionEnd = min(max(end, 0), value.length)
        onTextChange(value)
    }

    func onTextChange(_ newValue: RichTextValue) {
        let oldText = textFieldValue.text
        let newText = newValue.text
        if oldText != newText {
            pushUndo()
            let oldLength = oldText.utf16.count
            let diff = newText.utf16.count - oldLength
            if diff > 0 {
                // Insertion: shift the spans after the cursor and give the new range the active formatting.
                let insertStart = newValue.selectionStart - diff
                shiftSpans(insertAt: insertStart, delta: diff)
                if activeBold || activeItalic || activeUnderline || activeFontSize != nil {
                    spans.append(FormattingSpan(start: insertStart, end: insertStart + diff, isBold: activeBold,
                                                isItalic: activeItalic, isUnderline: activeUnderline,
                                                fontSize: activeFontSize))
                }
            } else if diff < 0 {
                let removeStart = newValue.selectionStart
                let removeEnd = removeStart - diff
                removeSpansInRange(removeStart, removeEnd)
            } else {
                // Same length, a replacement.
                spans.removeAll { $0.start >= oldLength }
            }
        }
        textFieldValue = newValue
        recomputeActiveFromSelection()
    }

    func toggleBold() {
        let value = textFieldValue
        if value.isCollapsed {
            activeBold.toggle()
        } else {
            pushUndo()
            applyFormatting(value.selectionStart, value.selectionEnd) { span in
                var changed = span
                changed.isBold.toggle()
                return changed
            }
        }
    }

    func toggleItalic() {
        let value = textFieldValue
        if value.isCollapsed {
            activeItalic.toggle()
        } else {
            pushUndo()
            applyFormatting(value.selectionStart, value.selectionEnd) { span in
                var changed = span
                changed.isItalic.toggle()
                return changed
            }
        }
    }

    func toggleUnderline() {
        let value = textFieldValue
        if value.isCollapsed {
            activeUnderline.toggle()
        } else {
            pushUndo()
            applyFormatting(value.selectionStart, value.selectionEnd) { span in
                var changed = span
                changed.isUnderline.toggle()
                return changed
            }
        }
    }

    func setFontSize(_ size: Int) {
        let value = textFieldValue
        if value.isCollapsed {
            activeFontSize = size
        } else {
            pushUndo()
            applyFormatting(value.selectionStart, value.selectionEnd) { span in
                var changed = span
                changed.fontSize = size
                return changed
            }
        }
    }

    /// The spans cut to the text, without empty ones: what a text view has to draw.
    func visibleSpans() -> [FormattingSpan] {
        let length = textFieldValue.length
        var out: [FormattingSpan] = []
        for span in spans {
            let safeStart = min(max(span.start, 0), length)
            let safeEnd = min(max(span.end, 0), length)
            if safeStart >= safeEnd { continue }
            var cut = span
            cut.start = safeStart
            cut.end = safeEnd
            out.append(cut)
        }
        return out
    }

    func getWordCount() -> Int { DocFormat.wordCount(textFieldValue.text) }

    func getCharCount() -> Int { textFieldValue.length }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(currentSnapshot())
        restore(previous)
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(currentSnapshot())
        restore(next)
    }

    /// The styled text as Word paragraphs, one per line. A line takes the formatting of the first span that touches it.
    func toDocxParagraphs() -> [DocxParagraph] {
        let lines = textFieldValue.text.components(separatedBy: "\n")
        var result: [DocxParagraph] = []
        var offset = 0
        for line in lines {
            let lineStart = offset
            let lineEnd = offset + line.utf16.count
            let firstSpan = spans.first { $0.start < lineEnd && $0.end > lineStart }
            result.append(DocxParagraph(text: line,
                                        isBold: firstSpan?.isBold ?? false,
                                        isItalic: firstSpan?.isItalic ?? false,
                                        isUnderline: firstSpan?.isUnderline ?? false,
                                        fontSize: firstSpan?.fontSize ?? 12,
                                        alignment: "LEFT"))
            offset = lineEnd + 1
        }
        return result
    }

    // MARK: Spans

    private func applyFormatting(_ start: Int, _ end: Int, _ transform: (FormattingSpan) -> FormattingSpan) {
        // The spans inside the range go; one new span, made by the transform, takes their place.
        var template = transform(FormattingSpan(start: start, end: end))
        template.start = start
        template.end = end
        spans = spans.filter { $0.end <= start || $0.start >= end }
        spans.append(template)
    }

    private func shiftSpans(insertAt: Int, delta: Int) {
        for index in spans.indices {
            var span = spans[index]
            if span.end <= insertAt {
                continue
            } else if span.start >= insertAt {
                span.start += delta
                span.end += delta
            } else {
                span.end += delta
            }
            spans[index] = span
        }
    }

    private func removeSpansInRange(_ start: Int, _ end: Int) {
        let delta = -(end - start)
        var updated: [FormattingSpan] = []
        for span in spans {
            if span.end <= start {
                updated.append(span)
            } else if span.start >= end {
                var moved = span
                moved.start += delta
                moved.end += delta
                updated.append(moved)
            } else {
                let newStart = span.start < start ? span.start : start
                let newEnd = span.end + delta
                if newEnd > newStart {
                    var cut = span
                    cut.start = newStart
                    cut.end = newEnd
                    updated.append(cut)
                }
            }
        }
        spans = updated
    }

    private func recomputeActiveFromSelection() {
        let value = textFieldValue
        if !value.isCollapsed { return }
        let position = value.selectionStart
        guard let matching = spans.first(where: { position >= $0.start && position <= $0.end }) else { return }
        activeBold = matching.isBold
        activeItalic = matching.isItalic
        activeUnderline = matching.isUnderline
        activeFontSize = matching.fontSize
    }

    // MARK: History

    private func pushUndo() {
        undoStack.append(currentSnapshot())
        if undoStack.count > maxHistory { undoStack.removeFirst() }
        redoStack.removeAll()
    }

    private func currentSnapshot() -> Snapshot {
        Snapshot(value: textFieldValue, spans: spans)
    }

    private func restore(_ snapshot: Snapshot) {
        textFieldValue = snapshot.value
        spans = snapshot.spans
    }
}
