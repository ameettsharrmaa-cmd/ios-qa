import SwiftUI
import UniformTypeIdentifiers

enum HomeTab: Hashable {
    case home, files, templates, settings
}

/// What a document card can do. The dialogs and the free limit live in `RootView`.
struct DocActions {
    let open: (DocItem) -> Void
    let rename: (DocItem) -> Void
    let duplicate: (DocItem) -> Void
    let delete: (DocItem) -> Void
}

/// The four tabs, the bottom bar, and everything they share: creating, importing, renaming, deleting.
struct RootView: View {
    @EnvironmentObject var library: DocumentLibrary
    @EnvironmentObject var pro: ProStore
    @State private var path: [URL] = []
    @State private var tab: HomeTab = .home
    @State private var showNew = false
    @State private var showImporter = false
    @State private var showPaywall = false
    @State private var pendingDelete: DocItem?
    @State private var renaming: DocItem?
    @State private var newName = ""
    @State private var toast: String?
    @FocusState private var searching: Bool

    private static let tabs: [KitTab<HomeTab>] = [
        KitTab(.home, "Home", "house"),
        KitTab(.files, "Files", "folder"),
        KitTab(.templates, "Templates", "square.grid.2x2"),
        KitTab(.settings, "Settings", "gearshape"),
    ]

    private var canAddDocument: Bool { pro.isPro || library.docs.count < DocumentLibrary.freeLimit }

    private var actions: DocActions {
        DocActions(open: { doc in openDocument(doc.url) },
                   rename: { doc in newName = doc.name; renaming = doc },
                   duplicate: { doc in duplicate(doc) },
                   delete: { doc in pendingDelete = doc })
    }

    private var isDeleting: Binding<Bool> {
        Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })
    }

    private var isRenaming: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    var body: some View {
        NavigationStack(path: $path) {
            presentations
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: URL.self) { url in
                    // A document opened from outside replaces the open one: it needs its own editor.
                    EditorView(url: url).id(url)
                }
                .tint(Kit.blue)
        }
        // The editor's back button sits on a blue bar and takes its colour from the stack.
        .tint(.white)
        .alert("Your changes aren't saved", isPresented: $library.showSaveError) {
            Button("Try Again") { library.retrySave() }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("Your iPhone may be out of storage. Free up some space, then tap Try Again. Keep the app open until then, or the changes are lost.")
        }
        .onChange(of: library.notice) { _, notice in
            guard let notice else { return }
            library.notice = nil
            flash(notice)
        }
    }

    // MARK: Tabs

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .home:
            HomeView(searching: $searching, actions: actions,
                     onBlank: { create(.blank) },
                     onOpenFile: { showImporter = true },
                     onTemplates: { tab = .templates },
                     onSeeAll: { tab = .files },
                     onCrown: { if pro.isPro { tab = .settings } else { showPaywall = true } })
        case .files:
            FilesView(searching: $searching, actions: actions)
        case .templates:
            TemplatesTab(isPro: pro.isPro) { template in create(template) }
        case .settings:
            SettingsView(onUpgrade: { showPaywall = true }, onMessage: { flash($0) })
        }
    }

    private var screen: some View {
        tabContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) {
                // Out of the way while the search keyboard is up.
                if !searching { bottomBar }
            }
            .toast(toast)
    }

    private var bottomBar: some View {
        KitTabBar(tabs: Self.tabs, selection: $tab, actionIcon: "plus", actionLabel: "New Document",
                  actionID: "newDocButton", action: { newDocument() })
    }

    // MARK: Sheets and dialogs

    private var sheets: some View {
        screen
            .sheet(isPresented: $showNew) {
                TemplatePickerView { template in
                    showNew = false
                    create(template, afterSheet: true)
                }
                .environmentObject(pro)
            }
            .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(pro) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.docxDocument, .plainText],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { importFile(url) }
            }
    }

    private var presentations: some View {
        sheets
            .confirmationDialog("Delete this document?", isPresented: isDeleting,
                                titleVisibility: .visible, presenting: pendingDelete) { doc in
                Button("Delete \u{201C}\(doc.name)\u{201D}", role: .destructive) {
                    library.delete(doc)
                    Haptics.warning()
                    flash("Document deleted")
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("This can't be undone.")
            }
            .alert("Rename Document", isPresented: isRenaming) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let item = renaming, library.rename(item, to: newName) != nil { flash("Renamed") }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .onAppear { if let url = library.incoming { handleIncoming(url) } }
            .onChange(of: library.incoming) { _, url in
                if let url { handleIncoming(url) }
            }
    }

    // MARK: Actions

    private func openDocument(_ url: URL) {
        searching = false
        path = [url]
    }

    private func newDocument() {
        guard canAddDocument else {
            showPaywall = true
            return
        }
        showNew = true
    }

    private func create(_ template: DocTemplate, afterSheet: Bool = false) {
        guard canAddDocument, !template.isPro || pro.isPro else {
            showPaywall = true
            return
        }
        guard let url = library.create(name: template.defaultName, model: template.model()) else {
            flash("Couldn't create the document")
            return
        }
        Haptics.success()
        guard afterSheet else {
            openDocument(url)
            return
        }
        // Let the template sheet finish dismissing before pushing the editor.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { openDocument(url) }
    }

    private func duplicate(_ doc: DocItem) {
        guard canAddDocument else {
            showPaywall = true
            return
        }
        flash(library.duplicate(doc) != nil ? "Duplicated" : "Couldn't duplicate the document")
    }

    private func importFile(_ url: URL) {
        if let document = library.existing(url) {
            openDocument(document)
            return
        }
        guard canAddDocument else {
            flash("The free plan holds 3 documents")
            showPaywall = true
            return
        }
        if let dest = library.importFile(url) {
            Haptics.success()
            openDocument(dest)
        } else {
            flash("That file couldn't be opened")
        }
    }

    private func handleIncoming(_ url: URL) {
        library.incoming = nil
        importFile(url)
    }

    private func flash(_ message: String) {
        toast = message
        DispatchQueue.main.asyncAfter(deadline: .now() + ToastModifier.duration) {
            if toast == message { toast = nil }
        }
    }
}
