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
            if searchOpen { searchBar }
            document
            DocxFormatBar(paragraph: active) { vm.edit($0) }
        }
        .background(Pal.surfaceWhite)
        .overlay { if vm.exporting { exportingOverlay } }
        .alert("Insert link", isPresented: linkShown) {
            TextField("Text to show", text: $linkText).accessibilityIdentifier("linkTextField")
            TextField("URL", text: $linkURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("linkURLField")
            Button("Insert") { insertLink() }
            Button(L10n.t("action_cancel"), role: .cancel) { linkAnchor = nil }
        }
        .alert("Insert table", isPresented: tableShown) {
            TextField("Rows", text: $tableRows).keyboardType(.numberPad).accessibilityIdentifier("tableRowsField")
            TextField("Columns", text: $tableCols).keyboardType(.numberPad).accessibilityIdentifier("tableColsField")
            Button("Insert") { insertTable() }
            Button(L10n.t("action_cancel"), role: .cancel) { tableAnchor = nil }
        }
    }

    private var linkShown: Binding<Bool> {
        Binding(get: { linkAnchor != nil }, set: { if !$0 { linkAnchor = nil } })
    }

    private var tableShown: Binding<Bool> {
        Binding(get: { tableAnchor != nil }, set: { if !$0 { tableAnchor = nil } })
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
            BarTextButton(title: L10n.t("action_save") + lock, id: "editorSave") {
                focused = nil
                vm.save(isSubscribed: app.entitled, asCopy: false)
            }
            moreMenu
        })
    }

    private var downloadMenu: some View {
        Menu {
            Button { vm.downloadAsWord(isSubscribed: app.entitled) } label: {
                Label("Download as Word (.docx)" + lock, systemImage: "doc.text.fill")
            }
            Button { Task { await vm.downloadAsPdf(isSubscribed: app.entitled) } } label: {
                Label("Download as PDF" + lock, systemImage: "doc.richtext.fill")
            }
        } label: {
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(Color.white)
                .frame(width: 40, height: 48)
                .contentShape(Rectangle())
                .accessibilityLabel("Download")
        }
        .accessibilityIdentifier("editorDownload")
    }

    private var moreMenu: some View {
        Menu {
            Button { saveAs() } label: { Label(L10n.t("action_save_as") + lock, systemImage: "folder") }
            Button { shareEdited() } label: { Label(L10n.t("action_share"), systemImage: "square.and.arrow.up") }
            Button { app.signOpenDocx() } label: { Label(L10n.t("action_add_signature"), systemImage: "signature") }
            Divider()
            Button { vm.insertAfter(activeId) } label: { Label("Insert paragraph below", systemImage: "plus") }
            Button { vm.duplicate(activeId) } label: { Label("Duplicate paragraph", systemImage: "doc.on.doc") }
            Button {
                linkText = ""
                linkURL = "https://"
                linkAnchor = activeId
            } label: {
                Label("Insert link", systemImage: "link")
            }
            Button {
                tableRows = "2"
                tableCols = "2"
                tableAnchor = activeId
            } label: {
                Label("Insert table", systemImage: "tablecells")
            }
            Button(role: .destructive) {
                vm.delete(activeId)
                selected = -1
            } label: {
                Label("Delete paragraph", systemImage: "trash")
            }
        } label: {
            MoreLabel()
        }
        .accessibilityIdentifier("editorMore")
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
        if let file = vm.exportCopyFile() { app.share(file) }
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.white)
                TextField("", text: $query, prompt: Text("Find in document").foregroundColor(Color.white.opacity(0.7)))
                    .foregroundStyle(Color.white)
                    .tint(Color.white)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("editorSearchField")
                    .onChange(of: query) { _, value in runSearch(value) }
            }
            .padding(.horizontal, 12)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 4).stroke(Color.white.opacity(0.5), lineWidth: 1))
            BarIcon(symbol: "xmark", label: "Close search", id: "editorSearchClose") {
                searchOpen = false
                query = ""
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Pal.docxBlueDark)
    }

    /// Jumps to the first paragraph that contains the query.
    private func runSearch(_ q: String) {
        if q.trimmingCharacters(in: .whitespaces).isEmpty { return }
        if let found = vm.paras.first(where: { $0.text.range(of: q, options: .caseInsensitive) != nil }) {
            selected = found.id
            jumpTo = found.id
        }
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
            ParagraphRow(paragraph: p, index: index, isSelected: selected == p.id, prefix: prefixes[p.id] ?? "",
                         focused: $focused, onText: { text in
                var changed = p
                changed.text = text
                vm.edit(changed)
            })
        }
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
            .font(.system(size: size, weight: paragraph.bold || isHeading ? .bold : .regular, design: design))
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
