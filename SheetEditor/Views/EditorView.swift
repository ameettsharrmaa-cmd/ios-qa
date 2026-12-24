import SwiftUI
import UIKit

@MainActor
struct EditorView: View {
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var store: WorkbookStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var model: EditorModel
    @StateObject private var toast = ToastCenter()
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @FocusState private var focus: Field?

    @State private var draft = ""
    /// The cell's contents when `draft` was filled in. Different from `draft` = typed but not stored yet.
    @State private var draftBase = ""
    @State private var nameDraft = ""
    @State private var panel: Panel?
    @State private var showPaywall = false
    @State private var renamingSheet: Int?
    @State private var sheetNameDraft = ""
    @State private var deletingSheet: Int?
    @State private var renamingWorkbook = false
    @State private var workbookNameDraft = ""
    @State private var formulaField = FormulaFieldHandle()
    @State private var showFormat = false
    /// Range to chart as soon as the editor is on screen (opened from the Charts tab).
    @State private var pendingChart: CellRange?

    enum Field: Hashable { case name, formula }

    enum Panel: String, Identifiable {
        case chart, sort, find, export
        var id: String { rawValue }
    }

    /// The workbook is loaded once, when the editor's model is created.
    init(id: UUID, store: WorkbookStore, chartRange: CellRange? = nil) {
        _pendingChart = State(initialValue: chartRange)
        _model = StateObject(wrappedValue: EditorModel.open(id, in: store))
    }

    var body: some View {
        if model.isUnreadable {
            KitEmpty(systemName: "exclamationmark.triangle", title: "This spreadsheet can't be opened",
                     message: "Its file is damaged or can't be read right now. Nothing was changed. Close the app, open it again and try once more.")
                .frame(maxHeight: .infinity)
                .background(Kit.page.ignoresSafeArea())
                .navigationTitle(model.workbook.name)
                .blueNavigationBar()
        } else {
            editor
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            formulaBar
            Rectangle().fill(Kit.line).frame(height: 1)
            grid
            if !model.selection.isSingleCell { selectionStats }
            if model.isStale(model.active) { staleNote }
            bottomPanel
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(model.workbook.name)
        .blueNavigationBar()
        .toolbarTitleMenu {
            Button("Rename Spreadsheet", systemImage: "pencil") {
                workbookNameDraft = model.workbook.name
                renamingWorkbook = true
            }
        }
        .toolbar { toolbarContent }
        .overlay(alignment: .top) {
            if let message = toast.message { ToastView(text: message) }
        }
        .onAppear { syncDraft() }
        .task { await openPendingChart() }
        .onDisappear { saveEverything() }
        .onChange(of: scenePhase) { _, phase in
            // The app can be closed without notice once it is in the background.
            if phase == .background { saveEverything() } else if phase == .inactive { model.saveNow() }
        }
        .onChange(of: model.active) { _, _ in
            syncDraft()
            if focus == .formula { formulaField.selectAllSoon() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UITextField.textDidBeginEditingNotification)) { note in
            // Starting to edit a cell selects its contents, so typing replaces the value like in other spreadsheets.
            guard let field = note.object as? UITextField else { return }
            DispatchQueue.main.async {
                guard focus == .formula else { return }
                formulaField.field = field
                field.selectAll(nil)
            }
        }
        // Undo, paste and the like change the cell under the formula bar; text being typed stays.
        .onChange(of: model.revision) { _, _ in if !hasPendingDraft { syncDraft() } }
        .onChange(of: focus) { oldValue, newValue in
            if newValue == .name { nameDraft = "" }
            // Leaving the field in any way keeps what was typed; only the Cancel button drops it.
            if oldValue == .formula, newValue != .formula { commitIfEditing() }
        }
        .sheet(item: $panel) { p in panelView(p) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .alert("Rename Sheet", isPresented: Binding(get: { renamingSheet != nil }, set: { if !$0 { renamingSheet = nil } })) {
            TextField("Sheet name", text: $sheetNameDraft)
            Button("Save") {
                if let i = renamingSheet { model.renameSheet(i, to: sheetNameDraft) }
                renamingSheet = nil
            }
            Button("Cancel", role: .cancel) { renamingSheet = nil }
        }
        .alert("Rename Spreadsheet", isPresented: $renamingWorkbook) {
            TextField("Name", text: $workbookNameDraft)
            Button("Save") { renameWorkbook() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this sheet?", isPresented: Binding(get: { deletingSheet != nil }, set: { if !$0 { deletingSheet = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Sheet", role: .destructive) {
                if let i = deletingSheet, commitIfEditing() { model.deleteSheet(i); toast.show("Sheet deleted") }
                deletingSheet = nil
            }
            Button("Cancel", role: .cancel) { deletingSheet = nil }
        } message: {
            Text("Its cells are removed. You can undo this until you leave the spreadsheet.")
        }
        .tint(Kit.blue)
    }

    private var grid: some View {
        GridRepresentable(
            model: model,
            colorScheme: colorScheme,
            dynamicTypeSize: dynamicTypeSize,
            onTapCell: handleTap,
            onTapColumn: { col in if commitIfEditing() { model.selectColumn(col) } },
            onTapRow: { row in if commitIfEditing() { model.selectRow(row) } },
            onTapCorner: { if commitIfEditing(), let used = model.sheet.usedRange { model.select(used) } },
            onSelectRange: { range, anchor in if commitIfEditing() { model.select(range, active: anchor) } },
            onResizeColumn: { col, width in model.setColumnWidth(col, width) }
        )
    }

    /// Format tray (when open), tools and sheet tabs on one white panel.
    private var bottomPanel: some View {
        VStack(spacing: 0) {
            // Out of the way while the keyboard is up.
            if showFormat && focus != .formula {
                FormatTray(model: model) { showFormat = false }
            }
            toolStrip
            sheetTabs
        }
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.08), radius: 10, y: -2)
                .ignoresSafeArea(.container, edges: .bottom)
        }
    }

    // MARK: Formula bar

    private var formulaBar: some View {
        HStack(spacing: 8) {
            // The fields themselves are one text line tall: the boxes around them take taps too.
            HStack(spacing: 0) {
                TextField(model.selection.name, text: $nameDraft)
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Kit.blue)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .name)
                    .submitLabel(.go)
                    .onSubmit(goToName)
                    .accessibilityLabel("Name box, \(model.selection.name)")
                    .accessibilityIdentifier("nameBox")
            }
            .frame(width: 84)
            .frame(minHeight: 44)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture { focus = .name }

            HStack(spacing: 8) {
                Image(systemName: "function")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .accessibilityHidden(true)

                TextField("Value or =formula", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .formula)
                    .submitLabel(.next)
                    .onSubmit { commitDraft(move: (1, 0), keepEditing: true) }
                    .accessibilityLabel("Contents of \(model.active.name)")
                    .accessibilityIdentifier("formulaField")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(Kit.page, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(focus == .formula ? Kit.blue : Kit.line, lineWidth: focus == .formula ? 2 : 1))
            .contentShape(Rectangle())
            .onTapGesture { focus = .formula }

            if focus == .formula || hasPendingDraft {
                Button {
                    syncDraft()
                    focus = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 36, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Cancel")
                .accessibilityIdentifier("cancelEditButton")
                Button {
                    commitDraft(move: nil, keepEditing: false)
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.white)
                        .frame(width: 44, height: 44)
                        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                }
                .accessibilityLabel("Enter")
                .accessibilityIdentifier("commitButton")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(Kit.card)
    }

    // MARK: Status, tools and tabs

    private var selectionStats: some View {
        let numbers = model.selection.cellCount <= 50_000
            ? model.selection.cells.compactMap { model.value(at: $0).number } : []
        let sum = numbers.reduce(0, +)
        func shown(_ n: Double) -> String { CellFormatter.display(.number(n), format: .general) }
        let text = numbers.isEmpty
            ? "\(model.selection.name)"
            : "Sum \(shown(sum))  ·  Average \(shown(sum / Double(numbers.count)))  ·  Count \(numbers.count)"
        return Text(text)
            .font(.caption.monospacedDigit().weight(.semibold))
            .foregroundStyle(Kit.blue)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(Kit.tint)
            .accessibilityIdentifier("selectionStats")
    }

    private var staleNote: some View {
        Label("This value may be out of date. Open the file in Excel to update it.", systemImage: "exclamationmark.triangle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.orange)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Kit.card)
            .accessibilityIdentifier("staleNote")
    }

    private var toolStrip: some View {
        HStack(spacing: 0) {
            toolButton("Format", "paintbrush", id: "formatButton", locked: !pro.isPro, active: showFormat) { toggleFormat() }
            toolButton("Chart", "chart.bar.xaxis", id: "chartButton", locked: !pro.isPro) { openPro(.chart) }
            toolButton("Sort", "arrow.up.arrow.down", id: "sortButton") { open(.sort) }
            toolButton("Find", "magnifyingglass", id: "findButton") { open(.find) }
            Menu {
                Section("Rows") {
                    Button("Insert Row Above", systemImage: "arrow.up.to.line") { structural { model.insertRow(below: false) } }
                    Button("Insert Row Below", systemImage: "arrow.down.to.line") { structural { model.insertRow(below: true) } }
                    Button(model.selection.rowCount > 1 ? "Delete \(model.selection.rowCount) Rows" : "Delete Row",
                           systemImage: "trash", role: .destructive) { structural { model.deleteRows() } }
                }
                Section("Columns") {
                    Button("Insert Column Left", systemImage: "arrow.left.to.line") { structural { model.insertColumn(right: false) } }
                    Button("Insert Column Right", systemImage: "arrow.right.to.line") { structural { model.insertColumn(right: true) } }
                    Button(model.selection.colCount > 1 ? "Delete \(model.selection.colCount) Columns" : "Delete Column",
                           systemImage: "trash", role: .destructive) { structural { model.deleteColumns() } }
                    Button("Auto-Fit Width", systemImage: "arrow.left.and.right") { structural { model.autoFitColumns() } }
                }
            } label: {
                toolLabel("Rows", "tablecells", locked: false)
            }
            .accessibilityIdentifier("rowsColsMenu")
            Menu {
                Button("Copy", systemImage: "doc.on.doc") { copy() }
                Button("Paste", systemImage: "doc.on.clipboard") { paste() }
                Button("Clear", systemImage: "eraser", role: .destructive) {
                    if commitIfEditing() { model.clearSelection(); toast.show("Cleared \(model.selection.name)") }
                }
            } label: {
                toolLabel("Edit", "doc.on.clipboard", locked: false)
            }
            .accessibilityIdentifier("editMenu")
        }
        .padding(.horizontal, 6)
        .padding(.top, 8)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    private func toolButton(_ title: String, _ icon: String, id: String, locked: Bool = false, active: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) { toolLabel(title, icon, locked: locked, active: active) }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
            .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func toolLabel(_ title: String, _ icon: String, locked: Bool, active: Bool = false) -> some View {
        VStack(spacing: 3) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(active ? Color.white : Kit.blue)
                    .frame(width: 44, height: 32)
                    .background(active ? Kit.blue : Kit.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                if locked { ProBadge().offset(x: 8, y: -6) }
            }
            Text(title).font(.caption2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
        }
        .foregroundStyle(Color.primary)
        .frame(maxWidth: .infinity, minHeight: 50)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(locked ? "\(title), Pro" : title)
        .accessibilityAddTraits(.isButton)
    }

    private var sheetTabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(Array(model.workbook.sheets.enumerated()), id: \.element.id) { index, sheet in
                    let selected = index == model.sheetIndex
                    Button {
                        if commitIfEditing() { model.selectSheet(index) }
                    } label: {
                        Text(sheet.name)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .lineLimit(1)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 36)
                            .background(selected ? Kit.blue : Kit.page, in: Capsule())
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("sheetTab-\(sheet.name)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .contextMenu {
                        Button("Rename", systemImage: "pencil") {
                            sheetNameDraft = sheet.name
                            renamingSheet = index
                        }
                        Button("Duplicate", systemImage: "plus.square.on.square") { if commitIfEditing() { model.duplicateSheet(index) } }
                        if model.workbook.sheets.count > 1 {
                            Button("Delete", systemImage: "trash", role: .destructive) { deletingSheet = index }
                        }
                    }
                }
                Button {
                    if commitIfEditing() {
                        model.addSheet()
                        Haptics.tap()
                    }
                } label: {
                    Image(systemName: "plus")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Kit.blue)
                        .frame(width: 36, height: 36)
                        .background(Kit.tint, in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add Sheet")
                .accessibilityIdentifier("addSheetButton")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { if commitIfEditing() { model.undo() } } label: { barIcon("arrow.uturn.backward", enabled: model.canUndo) }
                .disabled(!model.canUndo)
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("undoButton")
            Button { if commitIfEditing() { model.redo() } } label: { barIcon("arrow.uturn.forward", enabled: model.canRedo) }
                .disabled(!model.canRedo)
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("redoButton")
            Button { open(.export) } label: {
                // A text label so the button still reads "Export" if iOS moves it into the toolbar overflow.
                Label("Export", systemImage: "square.and.arrow.up").foregroundStyle(Color.white)
            }
            .accessibilityLabel("Export")
            .accessibilityIdentifier("exportMenu")
            if !pro.isPro {
                Button { showPaywall = true } label: {
                    barIcon("crown.fill")
                }
                .accessibilityLabel("Go Pro")
                .accessibilityIdentifier("goProButton")
            }
        }
        ToolbarItemGroup(placement: .keyboard) {
            if focus == .formula {
                ForEach(["=", "(", ")", ":", ","], id: \.self) { key in
                    Button(key) { draft += key }
                        .font(.body.monospaced().weight(.semibold))
                }
                Button("SUM") { draft += draft.isEmpty ? "=SUM(" : "SUM(" }
                Spacer()
                Button("Done") { commitDraft(move: nil, keepEditing: false) }
                    .fontWeight(.semibold)
            }
        }
    }

    private func barIcon(_ name: String, enabled: Bool = true) -> some View {
        Image(systemName: name).foregroundStyle(Color.white.opacity(enabled ? 1 : 0.45))
    }

    @ViewBuilder
    private func panelView(_ p: Panel) -> some View {
        switch p {
        case .chart:
            ChartPanel(model: model)
        case .sort:
            SortPanel(model: model).presentationDetents([.medium, .large])
        case .find:
            FindPanel(model: model).presentationDetents([.medium, .large])
        case .export:
            ExportSheet(title: model.workbook.name, sheetName: model.sheet.name, sheetCount: model.workbook.sheets.count,
                        grid: GridPreview.make(sheet: model.sheet) { model.value(at: $0) },
                        makeFile: { kind in exportFile(kind) })
        }
    }

    // MARK: Actions

    private func syncDraft() {
        draft = model.editText(at: model.active)
        draftBase = draft
    }

    private var hasPendingDraft: Bool { draft != draftBase }

    /// Stores what is being typed and writes the file. Shows nothing: the user is on the way out.
    private func saveEverything() {
        if hasPendingDraft, model.commit(draft, at: model.active, isPro: pro.isPro) != .needsPro { syncDraft() }
        model.saveNow()
        store.retrySave()
    }

    private func handleTap(_ ref: CellRef) {
        // While typing a formula after an operator, tapping a cell inserts its address.
        if focus == .formula, draft.hasPrefix("="), let last = draft.last, "=(,+-*/^&:<>".contains(last) {
            draft += ref.name
            return
        }
        if focus == .formula {
            guard commitIfEditing() else { return }
            model.select(ref)
            return
        }
        if ref == model.active && model.selection.isSingleCell {
            focus = .formula
        } else {
            guard commitIfEditing() else { return }
            focus = nil
            model.select(ref)
        }
    }

    /// Commits the formula bar if it is being edited. Returns false when the entry needs Pro.
    @discardableResult
    private func commitIfEditing() -> Bool {
        guard hasPendingDraft else { return true }
        return commit()
    }

    private func commit() -> Bool {
        switch model.commit(draft, at: model.active, isPro: pro.isPro) {
        case .needsPro:
            Haptics.warning()
            showPaywall = true
            return false
        case .saved:
            Haptics.tap()
            syncDraft()
            return true
        case .unchanged:
            syncDraft()
            return true
        }
    }

    private func commitDraft(move: (Int, Int)?, keepEditing: Bool) {
        guard commit() else { return }
        if let move { model.moveActive(rows: move.0, cols: move.1) }
        if keepEditing {
            DispatchQueue.main.async { focus = .formula }
        } else {
            focus = nil
        }
    }

    private func goToName() {
        let text = nameDraft
        nameDraft = ""
        focus = nil
        if !text.isEmpty, !model.goTo(text) {
            toast.show("Type a cell like B7 or a range like A1:C9")
        }
    }

    private func open(_ p: Panel) {
        guard commitIfEditing() else { return }
        focus = nil
        panel = p
    }

    private func openPro(_ p: Panel) {
        guard pro.isPro else {
            showPaywall = true
            return
        }
        open(p)
    }

    private func toggleFormat() {
        guard pro.isPro else {
            showPaywall = true
            return
        }
        guard commitIfEditing() else { return }
        focus = nil
        showFormat.toggle()
        // The tray makes the grid shorter: keep the active cell in sight.
        if showFormat { DispatchQueue.main.async { model.reveal() } }
    }

    private func openPendingChart() async {
        guard let range = pendingChart else { return }
        pendingChart = nil
        model.select(range)
        // Let the push finish before presenting the chart.
        try? await Task.sleep(nanoseconds: 600_000_000)
        panel = .chart
    }

    private func structural(_ action: () -> Void) {
        guard commitIfEditing() else { return }
        action()
        Haptics.tap()
    }

    private func copy() {
        guard commitIfEditing() else { return }
        UIPasteboard.general.string = model.copySelection()
        toast.show(model.selection.isSingleCell ? "Copied \(model.selection.name)" : "Copied \(model.selection.cellCount) cells")
    }

    private func paste() {
        guard commitIfEditing() else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else {
            toast.show("Nothing to paste")
            return
        }
        let n = model.paste(text)
        toast.show(n == 1 ? "Pasted 1 cell" : "Pasted \(n) cells")
    }

    private func renameWorkbook() {
        let name = workbookNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        model.rename(to: name)
    }

    /// Writes the workbook (or the current sheet) to a temporary file. Nil when that fails.
    private func exportFile(_ kind: ExportKind) -> URL? {
        guard !kind.isPro || pro.isPro else { return nil }
        let sheetTitle = "\(model.workbook.name) - \(model.sheet.name)"
        switch kind {
        case .xlsx: return try? ExportWriter.write(model.xlsxData(), name: model.workbook.name, ext: "xlsx")
        case .csv: return try? ExportWriter.write(model.csvData(), name: sheetTitle, ext: "csv")
        case .pdf: return try? ExportWriter.write(model.pdfData(), name: sheetTitle, ext: "pdf")
        }
    }
}

/// Weak handle to the formula bar's UITextField, used to select its text when editing starts.
@MainActor
final class FormulaFieldHandle {
    weak var field: UITextField?

    func selectAllSoon() {
        DispatchQueue.main.async { [weak self] in
            guard let field = self?.field, field.isFirstResponder else { return }
            field.selectAll(nil)
        }
    }
}
