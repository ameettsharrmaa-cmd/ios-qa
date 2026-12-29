import SwiftUI
import PDFKit

struct EditorView: View {
    let url: URL
    /// Tool to start as soon as the PDF is open (from the home screen).
    var startAction: QuickAction? = nil
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var doc: PDFDocument?
    @State private var lockedDoc: PDFDocument?
    @State private var password: String?
    @State private var passwordEntry = ""
    @State private var askPassword = false
    @State private var loadFailed = false

    @State private var currentPage = 0
    @State private var version = 0
    @State private var proxy = PDFViewProxy()
    @State private var history = EditHistory()

    @State private var tool: EditTool = .select
    @State private var inkColor: InkColor = .crimson
    @State private var inkWidth: InkWidth = .medium

    @State private var sheet: EditorSheet?
    @State private var showPaywall = false
    @State private var showExportChoices = false
    @State private var toast: String?
    @State private var queuedToast: String?
    @State private var exportFile: ExportFile?
    @State private var confirmFreeExport = false
    /// The export goes to a place the user picks instead of the share sheet.
    @State private var exportToPlace = false
    @State private var saveFile: ExportFile?
    /// nil = the PDF has no original outside the app.
    @State private var originalConsent: OriginalFiles.Consent?
    @State private var askOriginal = false
    @State private var toldAboutOriginal = false
    @State private var pendingText: PagePoint?
    @State private var textEntry = ""
    @State private var inline: InlineTextSession?
    @State private var askAfterSave = false
    @State private var textSize: TextSize = .medium
    @State private var textBold = false
    @State private var placingSignature: SavedSignature?
    @State private var startedAction = false

    enum EditorSheet: String, Identifiable {
        case pages, signature, forms, merge, extract, compress, protect, watermark
        var id: String { rawValue }
    }

    private var title: String { url.deletingPathExtension().lastPathComponent }

    private var textAlert: (title: String, placeholder: String, message: String) {
        if pendingText?.isNote == true {
            return ("Add Note", "Note", "A sticky note appears where you tapped.")
        }
        return ("Add Text", "Text", "The text box starts where you tapped.")
    }

    var body: some View {
        workspace
        .sheet(item: $sheet, onDismiss: flushQueuedToast) { s in
            sheetView(s).saveErrorAlert($library.showSaveErrorInSheet) { library.retrySave() }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(item: $exportFile) { f in ShareSheet(items: [f.url]) }
        .sheet(item: $saveFile) { f in
            SaveToPicker(files: [f.url]) { places in
                saveFile = nil
                Haptics.success()
                // The save screen is still closing; an alert can only open after it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { askAfterSave = true }
                // A free export has a footer, so it isn't the same document.
                if pro.isPro, let place = places.first, let data = try? Data(contentsOf: f.url) {
                    library.linkSaved(url, to: place, contents: data)
                    originalConsent = library.originals.link(for: url)?.consent
                }
            }
            .ignoresSafeArea()
        }
        .confirmationDialog("Export PDF", isPresented: $confirmFreeExport, titleVisibility: .visible) {
            Button("Export with Footer") { export() }
            Button("Remove Footer with Pro") { showPaywall = true }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Free exports include a small \u{201C}\(PDFOps.footerText)\u{201D} footer on each page.")
        }
        .alert(textAlert.title,
               isPresented: Binding(get: { pendingText != nil }, set: { if !$0 { pendingText = nil } })) {
            TextField(textAlert.placeholder, text: $textEntry)
            Button("Add") { addPendingText() }
            Button("Cancel", role: .cancel) { pendingText = nil }
        } message: {
            Text(textAlert.message)
        }
        .alert("Saved", isPresented: $askAfterSave) {
            Button("Keep Editing", role: .cancel) {}
            Button("Done") { dismiss() }
        } message: {
            Text("Your PDF is saved. Do you want to keep editing it?")
        }
        .alert("Password Protected", isPresented: $askPassword) {
            SecureField("Password", text: $passwordEntry)
            Button("Open") { unlock() }
            Button("Cancel", role: .cancel) { if doc == nil { dismiss() } }
        } message: {
            Text("\u{201C}\(title)\u{201D} is locked.")
        }
    }

    private var workspace: some View {
        VStack(spacing: 0) {
            if let doc {
                ZStack {
                    PDFKitView(document: doc, version: version, proxy: proxy, currentPage: $currentPage)
                        .accessibilityIdentifier("pdfView")
                    if tool.usesCanvas && placingSignature == nil {
                        DrawingOverlay(tool: tool, color: inkColor.uiColor, width: inkWidth.points) { handle($0) }
                    }
                    if let inline {
                        InlineTextOverlay(session: inline) { [weak view = proxy.pdfView] in
                            view?.convert(inline.block.bounds, from: inline.page)
                        }
                    }
                    if let sig = placingSignature {
                        SignaturePlacementOverlay(signature: sig,
                                                  onCancel: { placingSignature = nil },
                                                  onRedraw: { placingSignature = nil; sheet = .signature },
                                                  onPlace: { rect in place(sig, viewRect: rect) })
                    }
                }
                statusBar(doc)
                toolTray
            } else if loadFailed {
                KitEmpty(systemName: "exclamationmark.triangle", title: "Can't open this PDF",
                         message: "The file may be damaged.")
            } else if lockedDoc != nil {
                lockedState
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { topBar }
        .toast($toast)
        .onAppear {
            library.openDocument = url
            load()
            originalConsent = library.originals.link(for: url)?.consent
            askSoon()
            // Something the original missed last time.
            if library.originals.updateDue(url) { updateOriginal() }
        }
        .askAboutOriginal($askOriginal, name: library.originals.link(for: url)?.name ?? title,
                          passwordChange: library.originals.link(for: url)?.passwordChange) { allowOriginal($0) }
        .onChange(of: cover) { _, now in library.editorCover = now }
        .onChange(of: library.notice) { _, notice in
            guard let notice, library.openDocument == url else { return }
            library.notice = nil
            flash(notice)
        }
        .onDisappear {
            library.editorCover = .none
            if library.openDocument == url { library.openDocument = nil }
            saveFormEditsIfNeeded()
        }
        .onChange(of: scenePhase) { _, phase in if phase == .inactive { saveFormEditsIfNeeded() } }
    }

    private var lockedState: some View {
        VStack(spacing: 0) {
            KitEmpty(systemName: "lock.doc", title: "Password required",
                     message: "Enter the password to open this PDF.")
            Button("Enter Password") { askPassword = true }
                .buttonStyle(KitPrimaryButtonStyle())
                .padding(.horizontal, 32)
        }
    }

    // MARK: Bars

    @ToolbarContentBuilder
    private var topBar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { undo() } label: { Image(systemName: "arrow.uturn.backward") }
                .disabled(!history.canUndo)
                .accessibilityLabel("Undo")
                .accessibilityIdentifier("undoButton")
            Button { redo() } label: { Image(systemName: "arrow.uturn.forward") }
                .disabled(!history.canRedo)
                .accessibilityLabel("Redo")
                .accessibilityIdentifier("redoButton")
            Menu {
                Section {
                    Button { startExport(toPlace: true) } label: { Label("Save to\u{2026}", systemImage: "folder") }
                    if let originalConsent {
                        Toggle(isOn: Binding(get: { originalConsent == .yes }, set: { switchOriginal($0) })) {
                            Label("Update Original File", systemImage: "arrow.triangle.2.circlepath")
                        }
                    }
                }
                Section {
                    menuButton("Fill Form", "list.bullet.rectangle") { sheet = .forms }
                    menuButton("Pages", "square.grid.2x2") { sheet = .pages }
                    menuButton("Merge PDFs", "doc.on.doc") { sheet = .merge }
                    menuButton("Extract or Split", "scissors") { sheet = .extract }
                }
                Section {
                    menuButton("Compress", "arrow.down.right.and.arrow.up.left") { sheet = .compress }
                    menuButton(password == nil ? "Add Password" : "Remove Password", password == nil ? "lock" : "lock.open") { sheet = .protect }
                    menuButton("Watermark", "drop") { sheet = .watermark }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More tools")
            .accessibilityIdentifier("moreMenu")
            .disabled(doc == nil)
            Button { startExport(toPlace: false) } label: { Image(systemName: "square.and.arrow.up") }
                .disabled(doc == nil)
                .accessibilityLabel("Export")
                .accessibilityIdentifier("shareButton")
        }
    }

    private func menuButton(_ title: String, _ icon: String, _ run: @escaping () -> Void) -> some View {
        Button {
            requirePro(run)
        } label: {
            Label(title, systemImage: pro.isPro ? icon : "lock")
        }
    }

    private func statusBar(_ doc: PDFDocument) -> some View {
        HStack(spacing: 8) {
            Text("Page \(min(currentPage + 1, doc.pageCount)) of \(doc.pageCount)")
                .fontWeight(.semibold)
                .monospacedDigit()
                .foregroundStyle(Kit.blue)
                .padding(.horizontal, 11)
                .padding(.vertical, 5)
                .background(Kit.tint, in: Capsule())
                .accessibilityIdentifier("pageIndicator")
            if password != nil {
                Image(systemName: "lock.fill").foregroundStyle(Kit.blue).accessibilityLabel("Password protected")
            }
            Spacer()
            Text(hint).lineLimit(1).minimumScaleFactor(0.8)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
    }

    private var hint: String {
        switch tool {
        case .select: return "Long-press text to select it"
        case .highlight, .underline, .strikeout: return "Select text, then tap the tool"
        case .pen: return "Draw on the page · tap the hand to scroll"
        case .rectangle, .oval, .arrow: return "Drag to draw · tap the hand to scroll"
        case .text: return "Tap where the text should go"
        case .editText: return "Tap any text to change it"
        case .note: return "Tap to pin a sticky note"
        }
    }

    /// White tray under the page: colours and widths for drawing tools, then the tools themselves.
    private var toolTray: some View {
        VStack(spacing: 0) {
            if tool.usesInk {
                palette
                Rectangle().fill(Kit.line).frame(height: 1).padding(.horizontal, 16)
            }
            toolStrip
        }
        .padding(.top, 6)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.08), radius: 10, y: -3)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var palette: some View {
        HStack(spacing: 0) {
            ForEach(InkColor.allCases) { c in
                Button { inkColor = c; Haptics.tap() } label: { swatch(c) }
                    .accessibilityLabel(c.name)
                    .accessibilityAddTraits(inkColor == c ? .isSelected : [])
                    .accessibilityIdentifier("color-\(c.rawValue)")
            }
            Rectangle().fill(Kit.line).frame(width: 1, height: 28).padding(.horizontal, 4)
            if tool.usesTextStyle {
                if tool == .text {
                    ForEach(TextSize.allCases) { s in
                        Button { textSize = s; Haptics.tap() } label: { styleMark(s.label, on: textSize == s, bold: false) }
                            .accessibilityLabel(s.name)
                            .accessibilityAddTraits(textSize == s ? .isSelected : [])
                            .accessibilityIdentifier("size-\(s.rawValue)")
                    }
                }
                Button { textBold.toggle(); Haptics.tap() } label: { styleMark("B", on: textBold, bold: true) }
                    .accessibilityLabel("Bold")
                    .accessibilityAddTraits(textBold ? .isSelected : [])
                    .accessibilityIdentifier("textBold")
            } else {
                ForEach(InkWidth.allCases) { w in
                    Button { inkWidth = w; Haptics.tap() } label: { widthMark(w) }
                        .accessibilityLabel(w.label)
                        .accessibilityAddTraits(inkWidth == w ? .isSelected : [])
                        .accessibilityIdentifier("width-\(w.rawValue)")
                }
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
    }

    private func swatch(_ c: InkColor) -> some View {
        Circle()
            .fill(Color(uiColor: c.uiColor))
            .overlay(Circle().stroke(Kit.line))
            .frame(width: 26, height: 26)
            .padding(4)
            .overlay(Circle().stroke(inkColor == c ? Kit.blue : Color.clear, lineWidth: 2.5))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func styleMark(_ label: String, on: Bool, bold: Bool) -> some View {
        Text(label)
            .font(.system(size: 14, weight: bold ? .heavy : .semibold))
            .foregroundStyle(on ? Kit.blue : Color.secondary)
            .frame(width: 30, height: 30)
            .background(on ? Kit.tint : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    private func widthMark(_ w: InkWidth) -> some View {
        Capsule()
            .fill(inkWidth == w ? Kit.blue : Color.secondary)
            .frame(width: 20, height: w.points)
            .frame(width: 36, height: 34)
            .background(inkWidth == w ? Kit.tint : Color.clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
    }

    /// Annotation tools scroll; Sign stays pinned on the right. Pages and Fill Form live in the ••• menu.
    private var toolStrip: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(EditTool.allCases) { t in
                        stripButton(t.title, t.icon, id: "tool-\(t.rawValue)", locked: t.isPro && !pro.isPro,
                                    selected: tool == t && !t.isMarkup) { choose(t) }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .accessibilityIdentifier("toolStrip")
            Rectangle().fill(Kit.line).frame(width: 1, height: 44)
            exportButton
            signButton
        }
        .confirmationDialog("Export PDF", isPresented: $showExportChoices, titleVisibility: .visible) {
            Button("Share\u{2026}") { startExport(toPlace: false) }
            Button("Save to Files\u{2026}") { startExport(toPlace: true) }
            Button("Cancel", role: .cancel) {}
        }
    }

    /// Export is what people look for when they are done, so it sits in the tray next to Sign.
    private var exportButton: some View {
        Button { showExportChoices = true } label: {
            VStack(spacing: 3) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 20, weight: .semibold))
                Text("Export").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Kit.blue)
            .frame(width: 64, height: 58)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, 10)
        .accessibilityLabel("Export")
        .accessibilityIdentifier("footerExport")
    }

    private func stripButton(_ title: String, _ icon: String, id: String, locked: Bool, selected: Bool,
                             _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 4) {
                KitIconBox(systemName: icon, solid: selected, size: 42)
                    .overlay(alignment: .topTrailing) {
                        if locked { LockBadge().offset(x: 4, y: -4) }
                    }
                Text(title)
                    .font(.caption2.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Kit.blue : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.top, 3)
            .frame(width: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier(id)
    }

    /// The main job of the app, so it's the one filled button in the tray.
    private var signButton: some View {
        Button { requirePro(startSignature) } label: {
            VStack(spacing: 3) {
                Image(systemName: "signature").font(.system(size: 21, weight: .semibold))
                Text("Sign").font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(.white)
            .frame(width: 72, height: 58)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(alignment: .topTrailing) {
                if !pro.isPro { LockBadge().overlay(Circle().stroke(Kit.card, lineWidth: 1.5)).offset(x: 4, y: -4) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .accessibilityLabel("Sign")
        .accessibilityAddTraits(placingSignature != nil ? .isSelected : [])
        .accessibilityIdentifier("signButton")
    }

    @ViewBuilder
    private func sheetView(_ s: EditorSheet) -> some View {
        if let doc {
            switch s {
            case .pages:
                PageGridView(doc: doc, password: password) { message, change in mutate(message, reload: true, change) }
            case .signature:
                SignaturePadView { sig in
                    SignatureStore.save(sig)
                    tool = .select
                    placingSignature = sig
                }
            case .forms:
                FormsView(doc: doc) { message, change in mutate(message, reload: true, change) }
            case .merge:
                MergeView(currentURL: url) { message, change in mutate(message, reload: true, change) }
            case .extract:
                ExtractSplitView(doc: doc, password: password, baseName: title) { files in
                    let saved = files.filter { file in
                        withPassword(file.0).flatMap { library.save($0, name: file.1) } != nil
                    }.count
                    guard saved == files.count else {
                        Haptics.warning()
                        flash("Couldn't save every new PDF. Check the free space on your iPhone.")
                        return
                    }
                    Haptics.success()
                    flash(files.count == 1 ? "Saved as a new PDF" : "Saved \(files.count) new PDFs")
                }
            case .compress:
                CompressView(doc: doc, originalBytes: fileSize) { data in
                    if withPassword(data).flatMap({ library.save($0, name: "\(title) (compressed)") }) != nil {
                        Haptics.success()
                        flash("Compressed copy saved")
                    } else {
                        Haptics.warning()
                        flash("Couldn't save the copy. Check the free space on your iPhone.")
                    }
                }
            case .protect:
                ProtectView(isProtected: password != nil, onProtect: { protect(with: $0) }, onRemove: removePassword)
            case .watermark:
                WatermarkView(doc: doc, password: password, pageIndex: min(currentPage, max(doc.pageCount - 1, 0))) { text in mutate("Watermark added", reload: true) { PDFOps.addWatermark(text, to: $0) } }
            }
        }
    }

    // MARK: Loading

    private func load() {
        guard doc == nil, lockedDoc == nil, !loadFailed else { return }
        // Changes that couldn't be written yet are newer than the file.
        guard let d = library.unsavedData(for: url).flatMap({ PDFDocument(data: $0) }) ?? PDFDocument(url: url) else { loadFailed = true; return }
        if d.isLocked {
            lockedDoc = d
            askPassword = true
        } else {
            doc = d
            runStartAction()
        }
    }

    /// Starts the tool chosen on the home screen, once, after the push (or password alert) has finished.
    private func runStartAction() {
        guard let action = startAction, !startedAction else { return }
        startedAction = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            perform(action)
        }
    }

    private func perform(_ action: QuickAction) {
        switch action {
        case .draw: choose(.pen)
        case .sign: requirePro(startSignature)
        case .fill: requirePro { sheet = .forms }
        case .pages: requirePro { sheet = .pages }
        case .merge: requirePro { sheet = .merge }
        case .split: requirePro { sheet = .extract }
        case .compress: requirePro { sheet = .compress }
        case .protect: requirePro { sheet = .protect }
        case .watermark: requirePro { sheet = .watermark }
        }
    }

    private func unlock() {
        guard let d = lockedDoc else { return }
        if d.unlock(withPassword: passwordEntry) {
            password = passwordEntry
            passwordEntry = ""
            lockedDoc = nil
            doc = d
            Haptics.success()
            runStartAction()
        } else {
            passwordEntry = ""
            Haptics.warning()
            flash("Wrong password")
        }
    }

    // MARK: Editing

    /// Shows a toast now, or right after the open sheet closes (a toast behind a sheet can't be seen).
    private func flash(_ message: String) {
        if sheet != nil { queuedToast = message } else { toast = message }
    }

    private func flushQueuedToast() {
        askSoon()
        guard let message = queuedToast else { return }
        queuedToast = nil
        toast = message
    }

    private func requirePro(_ run: () -> Void) {
        if pro.isPro { run() } else { Haptics.warning(); showPaywall = true }
    }

    private func choose(_ t: EditTool) {
        guard !t.isPro || pro.isPro else { Haptics.warning(); showPaywall = true; return }
        if t.isMarkup {
            applyMarkup(t)
        } else {
            tool = t
            Haptics.tap()
        }
    }

    /// Saves a snapshot for undo, applies the change and writes the file.
    private func mutate(_ message: String?, reload: Bool = false, _ change: (PDFDocument) -> Void) {
        guard let doc, let before = doc.dataRepresentation() else { return }
        history.record(before)
        change(doc)
        if reload { version += 1 }
        guard persist() else { return }
        Haptics.tap()
        if let message { flash(message) }
    }

    /// Writes the file. When that fails the changes are kept for another try, unless `keep` is false.
    /// `passwordChange` is set when only the password changes: the original then waits for a new answer.
    @discardableResult
    private func persist(keep: Bool = true, passwordChange: OriginalFiles.PasswordChange? = nil) -> Bool {
        guard let doc else { return false }
        let contents = PDFOps.data(of: doc, password: password)
        guard let data = contents, library.overwrite(url, with: data) else {
            flash("Couldn't save. Check the free space on your iPhone.")
            if keep, let contents { library.keepUnsaved(contents, for: url) }
            return false
        }
        if let passwordChange {
            library.originals.passwordChanged(url, passwordChange)
            originalConsent = library.originals.link(for: url)?.consent
        }
        updateOriginal()
        return true
    }

    /// New PDFs made from a protected one get the same password. nil = that failed, so nothing may be saved.
    private func withPassword(_ data: Data) -> Data? {
        guard password != nil else { return data }
        return PDFDocument(data: data).flatMap { PDFOps.data(of: $0, password: password) }
    }

    /// What lies above the page now.
    private var cover: LibraryStore.EditorCover {
        if sheet != nil { return .toolSheet }
        let other = showPaywall || exportFile != nil || saveFile != nil || confirmFreeExport
            || pendingText != nil || inline != nil || askAfterSave || askPassword || askOriginal
        return other ? .other : .none
    }

    // MARK: The file outside the app

    /// Passes saved changes on to the original, if the user allowed that.
    private func updateOriginal() {
        if library.originals.needsAnswer(url) {
            askSoon()
            return
        }
        Task { @MainActor in
            guard let problem = await library.originals.update(url)?.problem, !toldAboutOriginal else { return }
            toldAboutOriginal = true
            if library.openDocument == url { flash(problem) } else { library.notice = problem }
        }
    }

    private func askSoon() {
        guard library.originals.needsAnswer(url) else { return }
        Task { @MainActor in
            // An alert can't open while a sheet or another alert is still closing.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard library.originals.needsAnswer(url), doc != nil, sheet == nil, pendingText == nil, inline == nil,
                  exportFile == nil, saveFile == nil, !showPaywall, !confirmFreeExport else { return }
            askOriginal = true
        }
    }

    /// The switch in the menu. After a password change the question comes first: it says what happens to the original.
    private func switchOriginal(_ on: Bool) {
        if on && library.originals.link(for: url)?.passwordChange != nil { askOriginal = true } else { allowOriginal(on) }
    }

    private func allowOriginal(_ allowed: Bool) {
        library.originals.setConsent(allowed ? .yes : .no, for: url)
        originalConsent = allowed ? .yes : .no
        toldAboutOriginal = false
        if allowed { updateOriginal() }
    }

    private func undo() {
        guard let doc, let current = doc.dataRepresentation(), let previous = history.undo(current: current) else { return }
        if restore(previous) { flash("Undone") }
    }

    private func redo() {
        guard let doc, let current = doc.dataRepresentation(), let next = history.redo(current: current) else { return }
        if restore(next) { flash("Redone") }
    }

    /// false = shown, but not saved.
    private func restore(_ data: Data) -> Bool {
        guard let restored = PDFDocument(data: data) else { return false }
        if restored.isLocked, let password { _ = restored.unlock(withPassword: password) }
        doc = restored
        version += 1
        guard persist() else { return false }
        Haptics.tap()
        return true
    }

    private func applyMarkup(_ t: EditTool) {
        guard let subtype = Annotations.markupSubtype(for: t) else { return }
        guard let v = proxy.pdfView, let selection = v.currentSelection,
              !(selection.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            Haptics.warning()
            flash("Select text first: long-press a word")
            return
        }
        tool = .select
        mutate("\(t.title) added") { _ in
            _ = Annotations.markup(selection, subtype: subtype, color: Annotations.markupColor(for: t))
        }
        v.clearSelection()
    }

    private func handle(_ event: CanvasEvent) {
        guard let v = proxy.pdfView, let doc else { return }
        let width = max(0.5, inkWidth.points / max(v.scaleFactor, 0.01))
        let color = inkColor.uiColor
        switch event {
        case .stroke(let points):
            guard let first = points.first, let page = v.page(for: first, nearest: true) else { return }
            let pagePoints = points.map { v.convert($0, to: page) }
            mutate(nil) { _ in _ = Annotations.addInk(points: pagePoints, to: page, color: color, width: width) }
        case .shape(let start, let end):
            guard let page = v.page(for: start, nearest: true) else { return }
            let a = v.convert(start, to: page), b = v.convert(end, to: page)
            let shape: Annotations.Shape = tool == .oval ? .oval : tool == .arrow ? .arrow : .rectangle
            mutate(nil) { _ in _ = Annotations.addShape(shape, from: a, to: b, on: page, color: color, width: width) }
        case .tap(let point):
            guard let page = v.page(for: point, nearest: true) else { return }
            let index = doc.index(for: page)
            guard index != NSNotFound else { return }
            let pagePoint = v.convert(point, to: page)
            if tool == .editText {
                beginTextEdit(at: pagePoint, on: page)
                return
            }
            textEntry = ""
            pendingText = PagePoint(pageIndex: index, point: v.convert(point, to: page), isNote: tool == .note)
        }
    }

    private func addPendingText() {
        guard let target = pendingText, let doc, let page = doc.page(at: target.pageIndex) else { return }
        let text = textEntry
        pendingText = nil
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let color = inkColor.uiColor
        if target.isNote {
            mutate("Note added") { _ in _ = Annotations.addNote(text, at: target.point, on: page) }
        } else {
            let size = textSize.points, bold = textBold
            mutate("Text added") { _ in
                _ = Annotations.addTextBox(text, at: target.point, on: page, color: color, fontSize: size, bold: bold)
            }
        }
    }

    // MARK: Changing the text of the page

    private func beginTextEdit(at point: CGPoint, on page: PDFPage) {
        guard inline == nil else { return }
        guard Annotations.turn(of: page) == 0 else {
            Haptics.warning()
            flash("Text on a turned page can’t be changed yet")
            return
        }
        if let block = TextEditing.block(at: point, on: page) {
            startTextEdit(block, on: page)
            return
        }
        // No text in the file here: a scan or a photo. Read it from the picture of the page.
        toast = "Reading the page…"
        Task { @MainActor in
            let found = await TextEditing.scannedBlock(at: point, on: page)
            guard inline == nil, tool == .editText else { return }
            if let found {
                toast = nil
                startTextEdit(found, on: page)
            } else {
                Haptics.warning()
                flash("No text here to change")
            }
        }
    }

    private func startTextEdit(_ block: TextBlock, on page: PDFPage) {
        guard let v = proxy.pdfView else { return }
        let paper = Annotations.paperColor(near: block.bounds, on: page)
        // Bring the text to the upper part of the screen, clear of the keyboard.
        let above: CGFloat = min(160, max(0, page.bounds(for: .mediaBox).maxY - block.bounds.maxY))
        v.go(to: CGRect(x: block.bounds.minX, y: block.bounds.minY, width: block.bounds.width, height: block.bounds.height + above), on: page)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            guard inline == nil, let v = proxy.pdfView else { return }
            let onScreen = v.convert(block.bounds, from: page)
            let scale: CGFloat = block.bounds.width > 0 ? onScreen.width / block.bounds.width : v.scaleFactor
            let session = InlineTextSession(block: block, page: page, scale: scale, paper: paper)
            session.onDone = { finishTextEdit(session, remove: false) }
            session.onDelete = { finishTextEdit(session, remove: true) }
            session.onCancel = { endTextEdit(session) }
            inline = session
        }
    }

    private func endTextEdit(_ session: InlineTextSession) {
        session.textView?.resignFirstResponder()
        if inline === session { inline = nil }
    }

    private func finishTextEdit(_ session: InlineTextSession, remove: Bool) {
        guard inline === session else { return }
        let text: NSAttributedString = remove ? NSAttributedString() : session.result
        let untouched = !remove && !session.changed
        endTextEdit(session)
        guard !untouched else { return }
        let empty = text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        mutate(empty ? "Text removed" : "Text changed") { _ in
            _ = TextEditing.replace(session.block, with: text, on: session.page, paper: session.paper)
        }
    }

    private func startSignature() {
        if let saved = SignatureStore.load() {
            tool = .select
            placingSignature = saved
        } else {
            sheet = .signature
        }
    }

    private func place(_ signature: SavedSignature, viewRect: CGRect) {
        placingSignature = nil
        guard let v = proxy.pdfView,
              let page = v.page(for: CGPoint(x: viewRect.midX, y: viewRect.midY), nearest: true) else { return }
        let pageRect = v.convert(viewRect, to: page).standardized
        mutate("Signature placed") { _ in _ = Annotations.addSignature(signature, to: page, in: pageRect) }
        Haptics.success()
    }

    // MARK: Password

    private func protect(with newPassword: String) {
        let oldPassword = password
        password = newPassword
        guard persist(keep: false, passwordChange: .added) else { password = oldPassword; return }
        history.reset()
        Haptics.success()
        flash("Password added")
    }

    private func removePassword() {
        guard let doc else { return }
        let oldPassword = password
        self.doc = PDFOps.unlockedCopy(doc)
        password = nil
        guard persist(keep: false, passwordChange: .removed) else {
            self.doc = doc
            password = oldPassword
            return
        }
        history.reset()
        version += 1
        Haptics.success()
        flash("Password removed")
    }

    // MARK: Export

    private var fileSize: Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    private func startExport(toPlace: Bool) {
        exportToPlace = toPlace
        if pro.isPro { export() } else { confirmFreeExport = true }
    }

    private func export() {
        guard let doc else { return }
        let out = pro.isPro ? doc : PDFOps.footerStamped(doc, password: password)
        // Every export gets a folder of its own: the share or save screen of the export before may still be
        // reading its file, so that one is never replaced under it. iOS empties this place by itself.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("export-" + UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let tmp = folder.appendingPathComponent(url.lastPathComponent)
        guard let data = PDFOps.data(of: out, password: password), (try? data.write(to: tmp)) != nil else {
            Haptics.warning()
            flash("Couldn't export. Check the free space on your iPhone.")
            return
        }
        if exportToPlace { saveFile = ExportFile(url: tmp) } else { exportFile = ExportFile(url: tmp) }
    }

    /// Form fields can also be typed into directly on the page; keep those edits.
    private func saveFormEditsIfNeeded() {
        guard let doc else { return }
        let values = FormFields.values(in: doc)
        // Only looking at a form must not count as a change. After a failed save, try again.
        if library.unsavedData(for: url) == nil {
            guard !values.isEmpty else { return }
            if let saved = PDFDocument(url: url) {
                if saved.isLocked, let password { saved.unlock(withPassword: password) }
                if FormFields.values(in: saved) == values { return }
            }
        }
        persist()
    }
}
