import SwiftUI
import UIKit

/// `EditorScreen.kt`: one text with undo / redo, a format bar that styles the whole text, word and character counts.
@MainActor
struct EditorView: View {
    let documentId: String

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore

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
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
        }
    }

    // MARK: Bars

    private var topBar: some View {
        TopBar(title: document?.fileName ?? "Edit document", titleFont: Typo.font(16, .medium),
               background: Color.white, foreground: Palette.ink, onBack: { router.pop() }) {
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
            Text("\(fontSize) pt")
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.cardBorder, lineWidth: 1))
        }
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
            Text("Words: \(DocFormat.wordCount(text))  ·  Chars: \(text.utf16.count)")
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("editorCounts")
            Spacer()
            BarIconButton(symbol: "square.and.arrow.up", label: "Share", id: "editorShare", color: Palette.ink) { share() }
            BarIconButton(symbol: "doc.richtext", label: "Convert to PDF", id: "editorConvert", color: Palette.ink) {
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
            text = await Task.detached(priority: .userInitiated) { () -> String in
                DocumentTextLoader.editorText(url: url, type: type)
            }.value
        }
        undoStack.removeAll()
        redoStack.removeAll()
        loading = false
    }

    private func save() {
        guard let document = store.getDocument(documentId) else { return }
        EditorSaver.save(text: text, to: store.url(for: document), type: document.fileType,
                         bold: isBold, italic: isItalic, underline: isUnderline, fontSize: fontSize, alignment: alignment)
    }

    private func share() {
        guard let document else { return }
        let url = store.url(for: document)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        shareFile = ShareFile(url: url)
    }
}

/// Writes the editor's text to the file.
enum EditorSaver {
    /// A `.docx` is written as a real Word file, one paragraph per line with the format bar's choices.
    /// Every other kind is written as plain text, as on Android.
    @discardableResult
    static func save(text: String, to url: URL, type: DocFileType, bold: Bool, italic: Bool, underline: Bool,
                     fontSize: Int, alignment: NSTextAlignment) -> Bool {
        if type == .docx {
            return DocxWriter.write(url: url, paragraphs: paragraphs(text: text, bold: bold, italic: italic,
                                                                     underline: underline, fontSize: fontSize,
                                                                     alignment: alignment))
        }
        do {
            try Data(text.utf8).write(to: url, options: .atomic)
            return true
        } catch {
            return false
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
        apply(to: view)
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
