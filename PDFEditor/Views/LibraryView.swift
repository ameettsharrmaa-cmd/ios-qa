import SwiftUI
import UniformTypeIdentifiers

/// Home: the latest PDF as fanned pages with Sign and Fill, the tool row, then every PDF as a page thumbnail.
struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var path: [EditorRoute] = []
    @State private var showImporter = false
    @State private var showTools = false
    @State private var toolResult: URL?
    @State private var showPaywall = false
    @State private var showSignaturePad = false
    @State private var picking: QuickAction?
    @State private var picked: EditorRoute?
    @State private var signature: SavedSignature?
    @State private var search = ""
    @State private var searching = false
    @FocusState private var searchFocused: Bool
    @State private var renaming: DocItem?
    @State private var newName = ""
    @State private var deleting: DocItem?
    @State private var toast: String?

    private var filtered: [DocItem] {
        search.isEmpty ? library.docs : library.docs.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    private var canAdd: Bool { FreePlan.canAdd(count: library.docs.count, isPro: pro.isPro) }

    var body: some View {
        NavigationStack(path: $path) {
            dialogs
                .navigationTitle("LucyPDF")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: EditorRoute.self) { route in
                    EditorView(url: route.url, startAction: route.action).id(route)
                }
                .onAppear { signature = SignatureStore.load() }
                .onOpenURL { url in Task { await pro.settle(); openIncoming(url) } }
                .toast($toast)
        }
        .saveErrorAlert($library.showSaveError) { library.retrySave() }
        .onChange(of: library.notice) { _, notice in
            guard let notice, library.openDocument == nil else { return } // an open editor shows it itself
            library.notice = nil
            toast = notice
        }
    }

    private var sheets: some View {
        desk
            .safeAreaInset(edge: .bottom, spacing: 0) { importBar }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.pdf], allowsMultipleSelection: true) { result in
                importPDFs(result)
            }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(isPresented: $showTools, onDismiss: openToolResult) { ToolsView { url in toolResult = url } }
            .sheet(item: $picking, onDismiss: openPicked) { action in
                PickPDFSheet(action: action) { url in picked = EditorRoute(url: url, action: action) }
            }
            .sheet(isPresented: $showSignaturePad) {
                SignaturePadView { sig in
                    SignatureStore.save(sig)
                    signature = sig
                    Haptics.success()
                    toast = "Signature saved"
                }
            }
    }

    private var dialogs: some View {
        sheets
            .alert("Rename PDF", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let r = renaming, !library.rename(r, to: newName) { toast = "Couldn't rename the PDF" }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog("Delete this PDF?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible, presenting: deleting) { item in
                Button("Delete \u{201C}\(item.name)\u{201D}", role: .destructive) {
                    library.delete(item)
                    Haptics.success()
                    toast = "PDF deleted"
                }
            } message: { _ in
                Text("It will be removed from this iPhone. This can't be undone.")
            }
    }

    // MARK: Layout

    private var desk: some View {
        DeskPage {
            KitHero(eyebrow: "LucyPDF", title: "Sign, fill, edit") {
                crownButton
            } extra: {
                if let latest = library.docs.first {
                    LatestPDFPanel(doc: latest, locked: !pro.isPro) {
                        path.append(EditorRoute(url: latest.url))
                    } run: { action in
                        start(action, on: latest)
                    }
                }
            }
        } content: {
            if library.docs.isEmpty {
                emptyState
            } else {
                ToolRow(isPro: pro.isPro, run: choose)
                libraryHeader
                if searching { searchField }
                thumbnails
                signatureButton
            }
            if !pro.isPro { usageCard }
        }
    }

    /// Hidden while everything is free: there is nothing to buy.
    @ViewBuilder private var crownButton: some View {
        if !ProStore.everythingFree {
            Button { showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .buttonStyle(.plain)
                .accessibilityLabel(pro.isPro ? "LucyPDF Pro" : "Upgrade to Pro")
                .accessibilityIdentifier("crownButton")
        }
    }

    private var libraryHeader: some View {
        HStack {
            KitSectionTitle("My PDFs")
            Button { toggleSearch() } label: {
                Image(systemName: searching ? "xmark" : "magnifyingglass")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: 44, height: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(searching ? "Close search" : "Search PDFs")
            .accessibilityIdentifier("searchButton")
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search PDFs", text: $search)
                .focused($searchFocused)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("searchField")
        }
        .fieldBox()
        .onAppear { searchFocused = true }
    }

    @ViewBuilder private var thumbnails: some View {
        if filtered.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            LazyVGrid(columns: PageColumns.grid(typeSize), spacing: 20) {
                ForEach(filtered) { doc in
                    NavigationLink(value: EditorRoute(url: doc.url)) { DocCard(doc: doc) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("docCard")
                        .contextMenu { menu(for: doc) }
                }
            }
        }
    }

    private var signatureButton: some View {
        Button {
            if pro.isPro { showSignaturePad = true } else { Haptics.warning(); showPaywall = true }
        } label: {
            SignatureCard(signature: signature, locked: !pro.isPro)
        }
        .buttonStyle(.plain)
        .padding(.top, 8)
        .accessibilityIdentifier("signatureCard")
    }

    private var usageCard: some View {
        let used = min(library.docs.count, FreePlan.documentLimit)
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Free plan · \(used) of \(FreePlan.documentLimit) PDFs")
                    .font(.subheadline.weight(.semibold))
                ProgressView(value: Double(used), total: Double(FreePlan.documentLimit))
                    .tint(Kit.blue)
                    .accessibilityHidden(true)
            }
            Button { showPaywall = true } label: {
                Text("Upgrade")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Kit.gradient, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("upgradeButton")
        }
        .kitCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usageCard")
    }

    private var emptyState: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: "signature", title: "No PDFs yet",
                     message: "Import a PDF to highlight, draw, sign and fill it in.")
            Button { startImport() } label: { Label("Import PDF", systemImage: "plus") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("emptyImportButton")
            Button("Try sample PDFs") { library.addSamples() }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityIdentifier("emptySampleButton")
        }
        .padding(.bottom, 10)
    }

    @ViewBuilder private var importBar: some View {
        if !library.docs.isEmpty && !searching { // it would cover the results above the keyboard
            HStack(spacing: 10) {
                Button { startImport() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.headline.weight(.bold))
                        Text("Import PDF").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Kit.gradient, in: Capsule())
                    .shadow(color: Kit.blue.opacity(0.35), radius: 10, y: 5)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Import PDF")
                .accessibilityIdentifier("importButton")
                Button { Haptics.tap(); showTools = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.grid.2x2.fill").font(.headline.weight(.bold))
                        Text("Tools").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .foregroundStyle(Kit.blue)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Kit.card, in: Capsule())
                    .overlay(Capsule().stroke(Kit.blue.opacity(0.35), lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.08), radius: 8, y: 4)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Tools")
                .accessibilityIdentifier("toolsButton")
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 8)
        }
    }

    @ViewBuilder
    private func menu(for doc: DocItem) -> some View {
        Button("Sign", systemImage: pro.isPro ? "signature" : "lock") { start(.sign, on: doc) }
        Button("Fill Form", systemImage: pro.isPro ? "list.bullet.rectangle" : "lock") { start(.fill, on: doc) }
        Button("Rename", systemImage: "pencil") { renaming = doc; newName = doc.name }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            guard canAdd else { showPaywall = true; return }
            toast = library.duplicate(doc) != nil ? "Copy created" : "Couldn't copy. Check the free space on your iPhone."
        }
        Button("Delete", systemImage: "trash", role: .destructive) { deleting = doc }
    }

    // MARK: Quick actions

    /// A tool from the row: ask which PDF, unless there is only one.
    private func choose(_ action: QuickAction) {
        guard !action.isPro || pro.isPro else { Haptics.warning(); showPaywall = true; return }
        if library.docs.count == 1, let only = library.docs.first {
            start(action, on: only)
        } else {
            picking = action
        }
    }

    private func start(_ action: QuickAction, on doc: DocItem) {
        guard !action.isPro || pro.isPro else { Haptics.warning(); showPaywall = true; return }
        path.append(EditorRoute(url: doc.url, action: action))
    }

    /// Pushes the editor only after the "which PDF?" sheet has gone.
    private func openPicked() {
        guard let route = picked else { return }
        picked = nil
        path.append(route)
    }

    /// Opens the PDF a tool made, once the Tools screen has gone.
    private func openToolResult() {
        guard let url = toolResult else { return }
        toolResult = nil
        path.append(EditorRoute(url: url))
    }

    private func toggleSearch() {
        Haptics.tap()
        searching.toggle()
        if !searching {
            search = ""
            searchFocused = false
        }
    }

    // MARK: Import

    private func startImport() {
        if canAdd { showImporter = true } else { Haptics.warning(); showPaywall = true }
    }

    private func importPDFs(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var added = 0, failed = 0
        for url in urls {
            if let known = library.existing(url) {
                // Already here: open it, or go on with the other files.
                if urls.count > 1 { continue }
                path = [EditorRoute(url: known)]
                return
            }
            guard FreePlan.canAdd(count: library.docs.count, isPro: pro.isPro) else {
                showPaywall = true
                break
            }
            if library.importFile(url) != nil { added += 1 } else { failed += 1 }
        }
        if added > 0 {
            Haptics.success()
            let done = added == 1 ? "PDF imported" : "\(added) PDFs imported"
            toast = failed == 0 ? done : "\(done). \(failed) couldn't be opened."
        } else if failed > 0 {
            toast = failed == 1 ? "That file isn't a readable PDF" : "Those files aren't readable PDFs"
        } else if !urls.isEmpty && !showPaywall {
            toast = "Those PDFs are already here"
        }
    }

    /// "Open in LucyPDF" from another app.
    private func openIncoming(_ url: URL) {
        guard url.pathExtension.lowercased() == "pdf" else { return }
        if let known = library.existing(url) {
            path = [EditorRoute(url: known)]
            return
        }
        guard canAdd else { showPaywall = true; return }
        if let saved = library.importFile(url) {
            path = [EditorRoute(url: saved)]
        } else {
            toast = "That file isn't a readable PDF"
        }
    }
}

extension View {
    /// Shown on whatever is in front: the library, the editor or one of its tool sheets.
    func saveErrorAlert(_ isPresented: Binding<Bool>, retry: @escaping () -> Void) -> some View {
        alert("Your changes aren't saved", isPresented: isPresented) {
            Button("Try Again", action: retry)
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Your iPhone may be out of storage. Free up some space, then tap Try Again. Keep the app open until then, or the changes are lost.")
        }
    }
}
