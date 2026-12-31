import PhotosUI
import SwiftUI
import UIKit

/// The Word editor. Blue top bar (file name, undo / redo / search / download / save / more), the paragraphs to
/// tap and edit, and a pinned format toolbar. All formatting is saved into the .docx by `DocxEditor`.
@MainActor
struct DocxEditorView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: EditorViewModel

    @State private var selected = -1
    @State private var searchOpen = false
    @State private var query = ""
    @State private var linkAnchor: Int?
    @State private var linkText = ""
    @State private var linkURL = "https://"
    @State private var tableAnchor: Int?
    @State private var tableRows = "2"
    @State private var tableCols = "2"
    @State private var jumpTo: Int?
    /// The paragraph after which the chosen picture goes.
    @State private var pictureAnchor = 0
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @FocusState private var focused: Int?

    private var lock: String { app.entitled ? "" : " 🔒" }

    /// The paragraph the bottom toolbar acts on: the selected one, else the first that is not a table.
    private var active: DocxEditor.EditableParagraph? {
        vm.paras.first { $0.id == selected && $0.tableRows == 0 } ?? vm.paras.first { $0.tableRows == 0 }
    }

    private var activeId: Int { active?.id ?? vm.paras.last?.id ?? 0 }

    /// Leading marks for list paragraphs ("•" or "1." "2." …): display only.
    private var prefixes: [Int: String] {
        var out: [Int: String] = [:]
        var n = 0
        for p in vm.paras {
            switch p.listType {
            case .bullet:
                out[p.id] = "•   "
                n = 0
            case .number:
                n += 1
                out[p.id] = "\(n).   "
            case .none:
                n = 0
            }
        }
        return out
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if searchOpen {
                DocxFindBar(vm: vm, query: $query, onShow: { id in
                    selected = id
                    jumpTo = id
                }, onClose: {
                    searchOpen = false
                    query = ""
                })
            }
            document
            DocxFormatBar(paragraph: active, defaultSize: vm.defaultSize) { vm.edit($0) }
        }
        .background(Pal.surfaceWhite)
        .overlay { if vm.exporting { exportingOverlay } }
        .overlay { dialogs }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            if let item { loadPhoto(item) }
        }
    }

    /// "Insert picture". In a test run an invented page stands in for the photo library, which is never opened.
    private func choosePicture() {
        pictureAnchor = activeId
        focused = nil
        if LaunchSetup.mockPicker || LaunchSetup.sampleScan {
            insertPicture(ScanEngine.samplePage(1))
        } else {
            showPhotos = true
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem) {
        photoItem = nil
        Task {
            if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                insertPicture(image)
            } else {
                app.showToast("This picture could not be opened")
            }
        }
    }

    private func insertPicture(_ image: UIImage) {
        if let id = vm.insertPicture(afterId: pictureAnchor, image) {
            selected = id
            jumpTo = id
        }
    }

    @ViewBuilder private var dialogs: some View {
        if linkAnchor != nil {
            InputDialog(title: "Insert link",
                        fields: [DialogField(id: "linkTextField", placeholder: "Text to show", text: $linkText),
                                 DialogField(id: "linkURLField", placeholder: "URL", text: $linkURL)],
                        confirm: "Insert",
                        onConfirm: { insertLink() },
                        onCancel: { linkAnchor = nil })
        } else if tableAnchor != nil {
            InputDialog(title: "Insert table",
                        fields: [DialogField(id: "tableRowsField", placeholder: "Rows", text: $tableRows, numbers: true),
                                 DialogField(id: "tableColsField", placeholder: "Columns", text: $tableCols, numbers: true)],
                        confirm: "Insert",
                        onConfirm: { insertTable() },
                        onCancel: { tableAnchor = nil })
        }
    }

    private func insertLink() {
        let url = linkURL.trimmingCharacters(in: .whitespaces)
        if let anchor = linkAnchor, url.count > 4 {
            vm.insertLink(afterId: anchor, text: linkText.trimmingCharacters(in: .whitespaces), url: url)
        }
        linkAnchor = nil
    }

    private func insertTable() {
        let rows: Int = min(max(Int(tableRows.filter { $0.isNumber }) ?? 2, 1), 50)
        let cols: Int = min(max(Int(tableCols.filter { $0.isNumber }) ?? 2, 1), 20)
        if let anchor = tableAnchor { vm.insertTable(afterId: anchor, rows: rows, cols: cols) }
        tableAnchor = nil
    }

    // MARK: Top bar

    private var topBar: some View {
        TopBar(title: vm.fileName, titleSize: 15, titleID: "editorTitle", onBack: { app.home() }, actions: {
            BarIcon(symbol: "arrow.uturn.backward", label: "Undo", id: "editorUndo", enabled: vm.canUndo) { vm.undo() }
            BarIcon(symbol: "arrow.uturn.forward", label: "Redo", id: "editorRedo", enabled: vm.canRedo) { vm.redo() }
            BarIcon(symbol: "magnifyingglass", label: "Search", id: "editorSearch") {
                searchOpen.toggle()
                if !searchOpen { query = "" }
            }
            downloadMenu
            BarTextButton(title: L10n.t("action_save"), id: "editorSave") {
                focused = nil
                vm.save(isSubscribed: app.entitled, asCopy: false)
            }
            moreMenu
        })
    }

    private var downloadMenu: some View {
        PopupMenuButton(name: "Download", id: "editorDownload", items: {
            [
                PopupItem("Download as Word (.docx)" + lock, symbol: "doc.text.fill") { vm.downloadAsWord(isSubscribed: app.entitled) },
                PopupItem("Download as PDF" + lock, symbol: "doc.richtext.fill") {
                    Task { await vm.downloadAsPdf(isSubscribed: app.entitled) }
                },
            ]
        }) {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white)
                .frame(width: 44, height: 48)
                .padding(.horizontal, -2)
        }
    }

    private var moreMenu: some View {
        PopupMenuButton(name: "More", id: "editorMore", items: { moreItems }) {
            MoreLabel()
        }
    }

    private var moreItems: [PopupItem] {
        var items: [PopupItem] = []
        items.append(PopupItem(L10n.t("action_save_as") + lock, symbol: "folder") { saveAs() })
        items.append(PopupItem(L10n.t("action_share"), symbol: "square.and.arrow.up") { shareEdited() })
        items.append(PopupItem(L10n.t("action_add_signature"), symbol: "signature") { app.signOpenDocx() })
        items.append(PopupItem("Insert paragraph below", symbol: "plus", dividerBefore: true) { vm.insertAfter(activeId) })
        items.append(PopupItem("Duplicate paragraph", symbol: "doc.on.doc") { vm.duplicate(activeId) })
        items.append(PopupItem("Insert picture", symbol: "photo") { choosePicture() })
        items.append(PopupItem("Insert link", symbol: "link") {
            // The paragraph gives up the keyboard first, so that it does not compete with the dialog's fields.
            let anchor = activeId
            focused = nil
            linkText = ""
            linkURL = "https://"
            linkAnchor = anchor
        })
        items.append(PopupItem("Insert table", symbol: "tablecells") {
            let anchor = activeId
            focused = nil
            tableRows = "2"
            tableCols = "2"
            tableAnchor = anchor
        })
        items.append(PopupItem("Delete paragraph", symbol: "trash", destructive: true) {
            vm.delete(activeId)
            selected = -1
        })
        return items
    }

    /// "Save As": the system's save screen picks the place.
    private func saveAs() {
        guard let file = vm.fileForSaveAs(isSubscribed: app.entitled) else { return }
        if LaunchSetup.mockPicker {
            // Tests: no system screen; the file goes to Downloads.
            if let data = try? Data(contentsOf: file), (try? FileStore.saveToDownloads(fileName: file.lastPathComponent, data: data)) != nil {
                vm.didSaveAs()
            }
            return
        }
        app.saveRequest = SaveRequest(url: file, onSaved: { vm.didSaveAs() })
    }

    private func shareEdited() {
        focused = nil
        // Sending unsaved edits is saving them.
        if vm.canUndo, !app.entitled {
            app.showPaywall()
            return
        }
        if let file = vm.fileForExport() { app.openExport(file, name: file.lastPathComponent, format: .docx) }
    }

    // MARK: Paragraphs

    private var document: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(vm.paras.enumerated()), id: \.element.id) { index, p in
                        row(p, index: index).id(p.id)
                    }
                }
                .padding(16)
            }
            .onChange(of: jumpTo) { _, target in
                if let target {
                    withAnimation { proxy.scrollTo(target, anchor: .top) }
                    jumpTo = nil
                }
            }
        }
        .screenBackground()
        .onChange(of: focused) { _, value in
            if let value { selected = value }
        }
    }

    @ViewBuilder private func row(_ p: DocxEditor.EditableParagraph, index: Int) -> some View {
        if p.isTable {
            tablePlaceholder(p)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                // A paragraph that is only a picture has no text field; a tap selects it.
                if p.pictures.isEmpty || !p.text.isEmpty || !p.originalText.isEmpty || focused == p.id { textRow(p, index: index) }
                ForEach(Array(p.pictures.enumerated()), id: \.offset) { number, picture in
                    pictureRow(p, picture, id: "paraPicture-\(index)-\(number)")
                }
            }
        }
    }

    private func pictureRow(_ p: DocxEditor.EditableParagraph, _ picture: DocxPicture, id: String) -> some View {
        Button {
            focused = nil
            selected = p.id
        } label: {
            DocxPictureView(picture: picture, id: id)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: p.align == .center ? .center : (p.align == .right ? .trailing : .leading))
                .background(selected == p.id ? Pal.fillBlue : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Picture")
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected == p.id ? .isSelected : [])
    }

    private func textRow(_ p: DocxEditor.EditableParagraph, index: Int) -> some View {
        ParagraphRow(paragraph: p, index: index, isSelected: selected == p.id, prefix: prefixes[p.id] ?? "",
                     focused: $focused, onText: { text in
            var changed = p
            changed.text = text
            vm.edit(changed)
        })
    }

    private func tablePlaceholder(_ p: DocxEditor.EditableParagraph) -> some View {
        Button { selected = p.id } label: {
            HStack(spacing: 10) {
                Image(systemName: "tablecells").font(.system(size: 20)).foregroundStyle(Pal.xlsxGreen)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Table \(p.tableRows) × \(p.tableCols)").font(.system(size: 15, weight: .medium)).foregroundStyle(Pal.textPrimary)
                    Text("Saved into the document. Tap to select, then Delete to remove.")
                        .font(.system(size: 11))
                        .foregroundStyle(Pal.textSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected == p.id ? Pal.fillBlue : Pal.surfaceGray))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tablePlaceholder")
    }

    private var exportingOverlay: some View {
        ZStack {
            Color.black.opacity(0.53).ignoresSafeArea()
            HStack(spacing: 14) {
                ProgressView().tint(Pal.docxBlue)
                Text("Converting to PDF…").foregroundStyle(Pal.textPrimary)
            }
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 12).fill(Pal.surfaceWhite))
        }
        .accessibilityIdentifier("editorExporting")
    }
}

/// One editable paragraph, shown with its formatting.
@MainActor
struct ParagraphRow: View {
    let paragraph: DocxEditor.EditableParagraph
    let index: Int
    let isSelected: Bool
    let prefix: String
    var focused: FocusState<Int?>.Binding
    let onText: (String) -> Void

    private var size: CGFloat {
        // A size of its own counts for a heading too.
        if isHeading && paragraph.fontSize > 14 { return CGFloat(paragraph.fontSize) }
        switch paragraph.heading {
        case 1: return 22
        case 2: return 18
        case 3: return 16
        default: return CGFloat(paragraph.fontSize)
        }
    }

    private var isHeading: Bool { paragraph.heading >= 1 && paragraph.heading <= 3 }

    private var design: Font.Design {
        let name = paragraph.fontFamily.lowercased()
        if name.isEmpty { return .default }
        if name.contains("times") || name.contains("georgia") || name.contains("serif") { return .serif }
        if name.contains("courier") || name.contains("consol") || name.contains("mono") { return .monospaced }
        return .default
    }

    private static let installed: Set<String> = Set(UIFont.familyNames)

    /// The paragraph's own font when the iPhone has it, else the nearest kind of system font.
    private var font: Font {
        let weight: Font.Weight = paragraph.bold || isHeading ? .bold : .regular
        if ParagraphRow.installed.contains(paragraph.fontFamily) {
            return Font.custom(paragraph.fontFamily, fixedSize: size).weight(weight)
        }
        return Font.system(size: size, weight: weight, design: design)
    }

    private var textColor: Color {
        Pal.color(hexString: paragraph.colorHex) ?? (isHeading ? Pal.docxBlue : Pal.textPrimary)
    }

    private var container: Color {
        if let highlight = DocxFormatBar.highlightColor(paragraph.highlight) { return highlight }
        return isSelected ? Pal.fillBlue : Color.white
    }

    private var alignment: TextAlignment {
        switch paragraph.align {
        case .center: return .center
        case .right: return .trailing
        case .left, .justify: return .leading
        }
    }

    private var baseline: CGFloat {
        switch paragraph.vertAlign {
        case .superscript: return size * 0.35
        case .subscript: return -size * 0.2
        case .none: return 0
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 2) {
            if !prefix.isEmpty {
                Text(prefix)
                    .font(.system(size: size))
                    .foregroundStyle(Pal.textPrimary)
                    .padding(.top, 16)
            }
            field
        }
    }

    private var field: some View {
        let binding = Binding<String>(get: { paragraph.text }, set: { value in
            if value != paragraph.text { onText(value) }
        })
        return TextField("Empty paragraph", text: binding, axis: .vertical)
            .font(font)
            .italic(paragraph.italic)
            .underline(paragraph.underline)
            .strikethrough(paragraph.strikethrough)
            .baselineOffset(baseline)
            .foregroundStyle(textColor)
            .multilineTextAlignment(alignment)
            .tint(Pal.docxBlue)
            .focused(focused, equals: paragraph.id)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(container)
            .accessibilityIdentifier("para-\(index)")
    }
}
