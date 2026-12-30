import SwiftUI
import UIKit

/// `EditorScreen.kt`: one text with undo / redo, a format bar that styles the whole text, word and character counts.
/// Pages of the notepad (`NotepadNames`) also save by themselves.
@MainActor
struct EditorView: View {
    let documentId: String

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var document: DocItem?
    @State private var text = ""
    @State private var loading = true
    @State private var isBold = false
    @State private var isItalic = false
    @State private var isUnderline = false
    @State private var fontSize = 14
    @State private var alignment: NSTextAlignment = .left
    @State private var undoStack: [String] = []
    @State private var redoStack: [String] = []
    @State private var shareFile: ShareFile?
    /// A page of the notepad.
    @State private var isNotepadPage = false
    /// The page is saved by itself: a notepad page that was written by this app.
    @State private var autosaves = false
    @State private var savedState: EditorState?
    @State private var saveFailed = false
    @State private var autosaveNumber = 0

    static let fontSizes = [10, 12, 14, 16, 18, 20, 24, 28, 32]

    var body: some View {
        VStack(spacing: 0) {
            topBar
            formatBar
            editorBody
            bottomBar
        }
        .screenFrame(background: Color.white)
        .task { await load() }
        .onChange(of: currentState) { _, _ in scheduleAutosave() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { autosaveNow() }
        }
        .onDisappear { autosaveNow() }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
        }
    }

    // MARK: Bars

    private var topBar: some View {
        TopBar(title: document?.fileName ?? "Edit document", titleFont: Typo.font(16, .medium),
               background: Color.white, foreground: Palette.ink, onBack: { leave() }) {
            BarIconButton(symbol: "arrow.uturn.backward", label: "Undo", id: "editorUndo", color: Palette.ink) { undo() }
                .disabled(undoStack.isEmpty)
            BarIconButton(symbol: "arrow.uturn.forward", label: "Redo", id: "editorRedo", color: Palette.ink) { redo() }
                .disabled(redoStack.isEmpty)
            BarIconButton(symbol: "square.and.arrow.down.fill", label: "Save", id: "editorSave", color: Palette.primary) { save() }
        }
    }

    private var formatBar: some View {
        HStack(spacing: 6) {
            FormatToggle(label: "B", active: isBold, id: "formatBold", weight: .bold) { isBold.toggle() }
            FormatToggle(label: "I", active: isItalic, id: "formatItalic", italic: true) { isItalic.toggle() }
            FormatToggle(label: "U", active: isUnderline, id: "formatUnderline", underline: true) { isUnderline.toggle() }
            Spacer().frame(width: 4)
            sizeMenu
            Spacer()
            AlignButton(symbol: "text.alignleft", label: "Align left", id: "alignLeft", active: alignment == .left) { alignment = .left }
            AlignButton(symbol: "text.aligncenter", label: "Align center", id: "alignCenter", active: alignment == .center) { alignment = .center }
            AlignButton(symbol: "text.alignright", label: "Align right", id: "alignRight", active: alignment == .right) { alignment = .right }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Palette.formatBar)
    }

    private var sizeMenu: some View {
        Menu {
            ForEach(EditorView.fontSizes, id: \.self) { size in
                Button("\(size) pt") { fontSize = size }
            }
        } label: {
            NamedMenuLabel(name: "Font size, \(fontSize) pt") {
                Text("\(fontSize) pt")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.cardBorder, lineWidth: 1))
            }
        }
        .accessibilityLabel("Font size, \(fontSize) pt")
        .accessibilityIdentifier("fontSizeMenu")
    }

    @ViewBuilder
    private var editorBody: some View {
        if loading {
            Spinner().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ZStack(alignment: .topLeading) {
                StyledTextView(text: editedText, fontSize: CGFloat(fontSize), bold: isBold, italic: isItalic,
                               underline: isUnderline, alignment: alignment)
                if text.isEmpty {
                    Text("Start typing...")
                        .font(.system(size: CGFloat(fontSize)))
                        .foregroundStyle(Palette.placeholder)
                        .padding(16)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("editorPlaceholder")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.white)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Words: \(DocFormat.wordCount(text))  ·  Chars: \(text.utf16.count)")
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("editorCounts")
                if (isNotepadPage || saveFailed) && !loading {
                    Text(saveStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(saveFailed ? Palette.error : Palette.onSurfaceVariant)
                        .accessibilityIdentifier("editorSaveStatus")
                }
            }
            Spacer()
            BarIconButton(symbol: "square.and.arrow.up", label: "Share", id: "editorShare", color: Palette.ink) { share() }
            BarIconButton(symbol: "doc.richtext", label: "Convert to PDF", id: "editorConvert", color: Palette.ink) {
                autosaveNow()
                router.push(.conversion(documentId))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 64)
        .background(Palette.editorBottomBar)
    }

    // MARK: Text, undo, redo

    /// Every change of the text is one undo step; the list keeps the last 50.
    private var editedText: Binding<String> {
        Binding<String>(
            get: { text },
            set: { newValue in
                if newValue != text {
                    undoStack.append(text)
                    if undoStack.count > AppConstants.maxUndoStackSize { undoStack.removeFirst() }
                    redoStack.removeAll()
                }
                text = newValue
            }
        )
    }

    private func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(text)
        text = previous
    }

    private func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(text)
        text = next
    }

    // MARK: Load, save, share

    /// Runs every time the screen comes to the front, as on Android: text that was not saved before
    /// leaving for the Convert screen is read from the file again.
    private func load() async {
        loading = true
        if let found = store.getDocument(documentId) {
            document = found
            let url = store.url(for: found)
            let type = found.fileType
            let notepadPage: Bool = type == .docx && NotepadNames.isNotepadFile(found.fileName)
            let read = await Task.detached(priority: .userInitiated) { () -> EditorContent in
                EditorContent.read(url: url, type: type, notepadPage: notepadPage)
            }.value
            // The screen was left while the file was read.
            if Task.isCancelled { return }
            if let style = read.style {
                // Else the next autosave would take away the bold, size ... the page was saved with.
                isBold = style.isBold
                isItalic = style.isItalic
                isUnderline = style.isUnderline
                fontSize = style.fontSize
                alignment = EditorContent.textAlignment(style.alignment)
            }
            text = read.text
            isNotepadPage = notepadPage
            autosaves = read.canAutosave
            saveFailed = false
            savedState = currentState
        }
        undoStack.removeAll()
        redoStack.removeAll()
        loading = false
    }

    private func save() {
        guard let document = store.getDocument(documentId) else { return }
        let state: EditorState = currentState
        let written: Bool = EditorSaver.save(text: state.text, to: store.url(for: document), type: document.fileType,
                                             bold: state.isBold, italic: state.isItalic, underline: state.isUnderline,
                                             fontSize: state.fontSize, alignment: state.alignment, since: savedState)
        saveFailed = !written
        if written { savedState = state }
        guard isNotepadPage else { return }
        if written {
            store.fileWasSaved(document.id)
        }
    }

    // MARK: Autosave of notepad pages

    private var currentState: EditorState {
        EditorState(text: text, isBold: isBold, isItalic: isItalic, isUnderline: isUnderline,
                    fontSize: fontSize, alignment: alignment)
    }

    private var saveStatus: String {
        if saveFailed { return "Not saved" }
        if currentState == savedState { return "Saved" }
        return autosaves ? "Saving…" : "Tap Save to keep changes"
    }

    /// Saves when nothing was changed for a moment.
    private func scheduleAutosave() {
        guard autosaves, !loading else { return }
        autosaveNumber += 1
        let number = autosaveNumber
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(AppConstants.autosaveDebounceMs) * 1_000_000)
            if autosaveNumber == number { autosaveNow() }
        }
    }

    /// Saves what is not saved yet. Does nothing for other documents, and while the file is still being read.
    private func autosaveNow() {
        guard autosaves, !loading, currentState != savedState else { return }
        save()
    }

    /// Back: saved before the screen below comes to the front and reads the file.
    private func leave() {
        autosaveNow()
        router.pop()
    }

    private func share() {
        guard let document else { return }
        autosaveNow()
        let url = store.url(for: document)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        shareFile = ShareFile(url: url)
    }
}

/// Everything the editor writes into the file.
struct EditorState: Equatable {
    var text: String
    var isBold: Bool
    var isItalic: Bool
    var isUnderline: Bool
    var fontSize: Int
    var alignment: NSTextAlignment
}

/// What the editor reads from the file.
struct EditorContent {
    var text: String
    /// The look a file of this app was saved with, when all its paragraphs look alike.
    var style: DocxParagraph?
    var canAutosave: Bool

    /// Only a notepad page that this app wrote is saved by itself. A file with such a name from another program,
    /// or one that cannot be read, is changed by the Save button only.
    static func read(url: URL, type: DocFileType, notepadPage: Bool) -> EditorContent {
        let text: String = DocumentTextLoader.editorText(url: url, type: type)
        guard type == .docx, let data = try? Data(contentsOf: url), DocxWriter.wroteFile(data) else {
            return EditorContent(text: text, style: nil, canAutosave: false)
        }
        let paragraphs: [DocxParagraph] = DocxParser.parse(data: data).paragraphs
        // Paragraphs that look different keep their own look when saved; the format bar cannot show them all.
        let style: DocxParagraph? = EditorSaver.lookAlike(paragraphs) ? paragraphs.first { !$0.text.isEmpty } : nil
        return EditorContent(text: text, style: style, canAutosave: notepadPage)
    }

    static func textAlignment(_ name: String) -> NSTextAlignment {
        switch name {
        case "CENTER": return .center
        case "RIGHT": return .right
        default: return .left
        }
    }
}

/// Writes the editor's text to the file.
enum EditorSaver {
    /// A Word file keeps everything the editor does not show (tables, pictures, styles ...): only changed lines, and the
    /// choices of the format bar that differ from `since`, are written into it (`DocxPatcher`). Without `since` all
    /// choices are written. A new page, and one of this app in one look, is written anew, one paragraph per line.
    /// Text files are written as text. Every other kind is refused: text would destroy it.
    @discardableResult
    static func save(text: String, to url: URL, type: DocFileType, bold: Bool, italic: Bool, underline: Bool,
                     fontSize: Int, alignment: NSTextAlignment, since: EditorState? = nil) -> Bool {
        let exists: Bool = FileManager.default.fileExists(atPath: url.path)
        if type == .docx {
            if exists {
                guard let data = try? Data(contentsOf: url) else { return false }
                let isPlainPage: Bool = DocxWriter.wroteFile(data) && lookAlike(DocxParser.parse(data: data).paragraphs)
                if !isPlainPage {
                    var format = DocxPatcher.Format()
                    if since?.isBold != bold { format.bold = bold }
                    if since?.isItalic != italic { format.italic = italic }
                    if since?.isUnderline != underline { format.underline = underline }
                    if since?.fontSize != fontSize { format.fontSize = fontSize }
                    if since?.alignment != alignment { format.justify = justifyName(alignment) }
                    guard let patched = DocxPatcher.patched(data, text: text, format: format) else { return false }
                    return (try? patched.write(to: url, options: .atomic)) != nil
                }
            }
            return DocxWriter.write(url: url, paragraphs: paragraphs(text: text, bold: bold, italic: italic,
                                                                     underline: underline, fontSize: fontSize,
                                                                     alignment: alignment))
        }
        if exists && !DocumentTextLoader.canEdit(url: url, type: type) { return false }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// True when every paragraph with text has the same formatting: what the format bar can show and write.
    static func lookAlike(_ paragraphs: [DocxParagraph]) -> Bool {
        let looks: [DocxParagraph] = paragraphs.filter { !$0.text.isEmpty }.map { paragraph in
            var look = paragraph
            look.text = ""
            return look
        }
        return looks.allSatisfy { $0 == looks.first }
    }

    private static func justifyName(_ alignment: NSTextAlignment) -> String {
        switch alignment {
        case .center: return "center"
        case .right: return "right"
        default: return "left"
        }
    }

    static func paragraphs(text: String, bold: Bool, italic: Bool, underline: Bool, fontSize: Int,
                           alignment: NSTextAlignment) -> [DocxParagraph] {
        let name: String
        switch alignment {
        case .center: name = "CENTER"
        case .right: name = "RIGHT"
        default: name = "LEFT"
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        return lines.map { line in
            DocxParagraph(text: line, isBold: bold, isItalic: italic, isUnderline: underline, fontSize: fontSize, alignment: name)
        }
    }
}

/// A square toggle of the format bar with a letter.
struct FormatToggle: View {
    let label: String
    let active: Bool
    let id: String
    var weight: Font.Weight = .regular
    var italic = false
    var underline = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 16, weight: weight))
                .italic(italic)
                .underline(underline)
                .foregroundStyle(active ? Palette.primary : Palette.ink)
                .frame(width: 36, height: 36)
                .background(active ? Palette.activeToggle : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "on" : "off")
        .accessibilityIdentifier(id)
    }
}

/// A square button of the format bar with an alignment icon.
struct AlignButton: View {
    let symbol: String
    let label: String
    let id: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18))
                .foregroundStyle(active ? Palette.primary : Palette.ink)
                .frame(width: 36, height: 36)
                .background(active ? Palette.activeToggle : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "on" : "off")
        .accessibilityIdentifier(id)
    }
}

/// The text area of the editor: one style for the whole text.
struct StyledTextView: UIViewRepresentable {
    @Binding var text: String
    let fontSize: CGFloat
    let bold: Bool
    let italic: Bool
    let underline: Bool
    let alignment: NSTextAlignment

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.backgroundColor = .white
        view.textContainerInset = UIEdgeInsets(top: 16, left: 12, bottom: 16, right: 12)
        view.autocorrectionType = .no
        view.autocapitalizationType = .none
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.tintColor = UIColor(red: 0x19 / 255.0, green: 0x76 / 255.0, blue: 0xD2 / 255.0, alpha: 1)
        view.accessibilityIdentifier = "editorText"
        view.text = text
        apply(to: view)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.parent = self
        if view.text != text {
            view.text = text
        }
        // Restyling must not move the cursor.
        let selection = view.selectedRange
        apply(to: view)
        if view.selectedRange != selection { view.selectedRange = selection }
    }

    private var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineSpacing = fontSize * 0.4
        var out: [NSAttributedString.Key: Any] = [
            .font: TextStyling.font(size: fontSize, bold: bold, italic: italic),
            .foregroundColor: UIColor(red: 0x1A / 255.0, green: 0x1C / 255.0, blue: 0x1E / 255.0, alpha: 1),
            .paragraphStyle: paragraph,
        ]
        if underline {
            out[.underlineStyle] = NSUnderlineStyle.single.rawValue
        }
        return out
    }

    /// Styles everything that is typed and everything that will be typed.
    func apply(to view: UITextView) {
        let style = attributes
        let full = NSRange(location: 0, length: view.textStorage.length)
        view.textStorage.setAttributes(style, range: full)
        view.typingAttributes = style
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: StyledTextView

        init(_ parent: StyledTextView) { self.parent = parent }

        func textViewDidChange(_ textView: UITextView) {
            parent.text = textView.text ?? ""
            textView.typingAttributes = parent.attributes
        }

        func textViewDidChangeSelection(_ textView: UITextView) {
            textView.typingAttributes = parent.attributes
        }
    }
}
