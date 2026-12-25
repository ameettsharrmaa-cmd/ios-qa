import SwiftUI
import PhotosUI

struct EditorView: View {
    let url: URL
    @EnvironmentObject var library: DocumentLibrary
    @EnvironmentObject var pro: ProStore
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var editor = EditorController()

    @State private var initial: NSAttributedString?
    @State private var loadError: String?
    @State private var saveState: SaveState = .saved
    @State private var saveTask: Task<Void, Never>?
    /// Asked once while typing, not at every pause; asked again when leaving.
    @State private var toldNotSaved = false
    @State private var sheet: EditorSheet?
    @State private var showPaywall = false
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var toast: String?
    /// nil = the document has no original outside the app.
    @State private var originalConsent: OriginalFiles.Consent?
    @State private var askOriginal = false
    @State private var toldAboutOriginal = false

    enum SaveState { case saved, editing, failed }

    enum EditorSheet: String, Identifiable {
        case find, stats, table, export
        var id: String { rawValue }
    }

    private var title: String { url.deletingPathExtension().lastPathComponent }

    var body: some View {
        workspace
        .sheet(item: $sheet) { which in
            switch which {
            case .find:
                FindReplaceView(editor: editor) { n in
                    flash(n == 0 ? "No matches found" : (n == 1 ? "Replaced 1 match" : "Replaced \(n) matches"))
                }
                .presentationDetents([.height(360), .large])
            case .stats:
                WordCountView(stats: editor.stats()).presentationDetents([.medium])
            case .table:
                InsertTableView { rows in
                    editor.insertTable(rows)
                    flash("Table inserted")
                }
            case .export:
                ExportSheet(title: title, sketch: SketchRow.rows(for: editor.opening().blocks),
                            makeFile: { exportFile($0) },
                            onSaved: { format, place in
                                guard format == .word else { return }
                                library.linkSaved(url, to: place)
                                originalConsent = library.originals.link(for: url)?.consent
                            })
                    .environmentObject(pro)
            }
        }
        .sheet(item: $editor.editingTable) { edit in
            EditTableView(table: edit.table, onKeep: { table in
                // The app is leaving the screen: the typed cells go into the document and are saved with it.
                editor.updateTable(table, at: edit.location, quiet: true)
                saveIfNeeded()
            }) { table in
                editor.updateTable(table, at: edit.location)
                flash("Table updated")
            }
        }
        .askAboutOriginal($askOriginal, name: library.originals.link(for: url)?.name ?? title) { allowOriginal($0) }
        .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(pro) }
        .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    editor.insertImage(image)
                    flash("Image inserted")
                } else {
                    flash("That image couldn't be loaded")
                }
                photoItem = nil
            }
        }
        .tint(Kit.blue)
    }

    private var workspace: some View {
        ZStack {
            Kit.page.ignoresSafeArea()
            if let initial {
                RichTextEditor(controller: editor, initial: initial)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    // The shadow belongs to a plain shape, not the text view, so long documents scroll cheaply.
                    .background {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white)
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
            } else if let loadError {
                ContentUnavailableView("Can't open this document", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else {
                ProgressView("Opening…")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if initial != nil {
                FormatToolbar(editor: editor, isPro: pro.isPro,
                              onImage: { showPhotos = true },
                              onTable: { sheet = .table },
                              onLocked: { showPaywall = true })
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { barItems }
        .toolbarBackground(Kit.gradient, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toast(toast)
        .task { load() }
        .onAppear { library.openDocument = url }
        .onDisappear {
            if library.openDocument == url { library.openDocument = nil }
            saveIfNeeded()
        }
        // "Try Again" worked.
        .onChange(of: library.unsaved[url] == nil) { _, isSaved in
            guard isSaved, saveState == .failed else { return }
            editor.markSaved()
            saveState = .saved
            toldNotSaved = false
            updateOriginal()
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { saveIfNeeded() } }
    }

    @ToolbarContentBuilder private var barItems: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            VStack(spacing: 1) {
                Text(title).font(.headline).foregroundStyle(Color.white).lineLimit(1)
                Text(statusLine).font(.caption2).foregroundStyle(Color.white.opacity(0.9))
                    .accessibilityIdentifier("wordCount")
            }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            moreMenu
            Button {
                editor.dismissKeyboard()
                sheet = .export
            } label: {
                Image(systemName: "square.and.arrow.up").foregroundStyle(Color.white)
            }
            .accessibilityLabel("Export")
            .accessibilityIdentifier("exportButton")
            .disabled(initial == nil)
        }
    }

    private var moreMenu: some View {
        Menu {
            Button { requirePro { sheet = .find } } label: {
                Label("Find & Replace", systemImage: pro.isPro ? "magnifyingglass" : "lock")
            }
            Button { sheet = .stats } label: { Label("Word Count", systemImage: "number") }
            Button {
                editor.dismissKeyboard()
                sheet = .export
            } label: { Label("Save to\u{2026}", systemImage: "folder") }
            if let originalConsent {
                Toggle(isOn: Binding(get: { originalConsent == .yes }, set: { allowOriginal($0) })) {
                    Label("Update Original File", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("updateOriginal")
            }
            if !pro.isPro {
                Button { showPaywall = true } label: { Label("Upgrade to Pro", systemImage: "crown") }
                    .accessibilityIdentifier("editorProButton")
            }
        } label: {
            Image(systemName: "ellipsis.circle").foregroundStyle(Color.white)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("moreMenu")
        .disabled(initial == nil)
    }

    private var statusLine: String {
        let words = editor.wordCount == 1 ? "1 word" : "\(editor.wordCount) words"
        switch saveState {
        case .saved: return "\(words) · Saved"
        case .editing: return "\(words) · Editing"
        case .failed: return "\(words) · Not saved"
        }
    }

    // MARK: Loading and saving

    private func load() {
        guard initial == nil, loadError == nil else { return }
        do {
            initial = try library.load(url)
            if library.unsaved[url] != nil { saveState = .failed }
            editor.onChange = { scheduleSave() }
            originalConsent = library.originals.link(for: url)?.consent
            // Edited last time, but the question could no longer be shown.
            if library.originals.needsAnswer(url) { askSoon() }
        } catch {
            loadError = "This file isn't a valid .docx document, or it was damaged."
        }
    }

    private func scheduleSave() {
        saveState = .editing
        saveTask?.cancel()
        saveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            saveNow(ask: !toldNotSaved)
        }
    }

    private func saveNow(ask: Bool = true) {
        guard initial != nil, let text = editor.snapshot() else { return }
        if library.save(text, to: url, ask: ask) {
            editor.markSaved()
            saveState = .saved
            toldNotSaved = false
            updateOriginal()
        } else {
            saveState = .failed
            toldNotSaved = true
        }
    }

    private func saveIfNeeded() {
        saveTask?.cancel()
        if editor.isDirty || library.unsaved[url] != nil { saveNow() }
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
        Task { @MainActor in
            // An alert can't open while a sheet is still closing.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard library.originals.needsAnswer(url), sheet == nil, editor.editingTable == nil,
                  !showPaywall, !showPhotos else { return }
            askOriginal = true
        }
    }

    private func allowOriginal(_ allowed: Bool) {
        library.originals.setConsent(allowed ? .yes : .no, for: url)
        originalConsent = allowed ? .yes : .no
        toldAboutOriginal = false
        guard allowed else { return }
        if editor.isDirty { saveIfNeeded() } else { updateOriginal() }
    }

    // MARK: Export

    private func requirePro(_ action: () -> Void) {
        if pro.isPro { action() } else { showPaywall = true }
    }

    /// Writes the document in the chosen format to a temporary file. nil = failed.
    private func exportFile(_ format: ExportFormat) -> URL? {
        let data: Data?
        switch format {
        case .word:
            saveIfNeeded()
            // After a failed save the file is still the old one.
            guard !editor.isDirty, library.unsaved[url] == nil else { return nil }
            data = try? Data(contentsOf: url)
        case .pdf:
            data = pro.isPro ? editor.snapshot().map { Exporter.pdf($0) } : nil
        case .richText:
            data = editor.snapshot().flatMap { Exporter.rtf($0) }
        case .plainText:
            data = editor.snapshot().flatMap { Exporter.plainText($0) }
        }
        guard let data else { return nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Export", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent(DocumentLibrary.safeName(title)).appendingPathExtension(format.ext)
        try? FileManager.default.removeItem(at: file)
        do {
            try data.write(to: file, options: .atomic)
            return file
        } catch {
            return nil
        }
    }

    private func flash(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + ToastModifier.duration) {
            if toast == message { toast = nil }
        }
    }
}
