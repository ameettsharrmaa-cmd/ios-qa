import SwiftUI
import UniformTypeIdentifiers

enum CVTab: Hashable {
    case vault, search, gallery, starred
}

/// The app's root: four tabs around the import button, and one navigation stack for what they open.
@MainActor
struct LibraryView: View {
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var path: [CVRoute] = []
    @State private var tab: CVTab = .vault
    /// The keyboard is up on the search tab: the bottom bar makes room for results.
    @State private var typing = false
    @State private var showImporter = false
    @State private var showPaywall = false
    @State private var showSettings = false
    @State private var showHowTo = false
    @State private var importing = false
    @State private var toast: String?
    /// Some files of the last import are missing.
    @State private var importNote: String?
    @State private var pendingDelete: CVChatMeta?
    @State private var renaming: CVChatMeta?
    @State private var newName = ""

    private let tabs = [
        KitTab(CVTab.vault, "Vault", "lock.shield"),
        KitTab(CVTab.search, "Search", "magnifyingglass"),
        KitTab(CVTab.gallery, "Gallery", "photo.on.rectangle"),
        KitTab(CVTab.starred, "Starred", "star"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            tabContent
                .toast($toast)
                .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
                .navigationTitle("Chat Vault")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: CVRoute.self) { route in destination(route) }
        }
        .overlay { if importing { ImportingCard() } }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .plainText, .text],
                      allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { runImport(url) }
        }
        .onOpenURL { url in Task { await pro.settle(); handleOpen(url) } }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .sheet(isPresented: $showSettings) { SettingsView() }
        .sheet(isPresented: $showHowTo) { OnboardingView() }
        .modifier(ChatDeleteDialog(chat: $pendingDelete) { chat in
            store.delete(chat.id)
            Haptics.warning()
            toast = "Chat deleted"
        })
        .alert("Some files are missing", isPresented: Binding(get: { importNote != nil }, set: { if !$0 { importNote = nil } }),
               presenting: importNote) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
        .alert("Rename Chat", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let r = renaming { store.rename(r.id, to: newName) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    // MARK: - Content

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .vault:
            VaultHomeView(actions: homeActions)
        case .search:
            SearchTab(typing: $typing) { route in path.append(route) }
        case .gallery:
            GalleryTab(go: { route in path.append(route) }, onLocked: { showPaywall = true })
        case .starred:
            StarredTab(go: { route in path.append(route) }, onLocked: { showPaywall = true })
        }
    }

    private var homeActions: VaultHomeActions {
        VaultHomeActions(open: { id in path.append(.chat(id, nil)) },
                         importChat: { startImport() },
                         howTo: { showHowTo = true },
                         settings: { showSettings = true },
                         paywall: { showPaywall = true },
                         rename: { chat in
                             newName = chat.title
                             renaming = chat
                         },
                         delete: { chat in pendingDelete = chat })
    }

    @ViewBuilder private var bottomBar: some View {
        if !(tab == .search && typing) {
            KitTabBar(tabs: tabs, selection: $tab, actionIcon: "plus", actionLabel: "Import Chat",
                      actionID: "importButton", action: { startImport() })
        }
    }

    @ViewBuilder private func destination(_ route: CVRoute) -> some View {
        switch route {
        case .chat(let id, let focus): ChatView(chatID: id, focusMessage: focus) { next in path.append(next) }
        case .stats(let id): StatsView(chatID: id)
        case .media(let id): ChatGalleryView(chatID: id) { next in path.append(next) }
        }
    }

    // MARK: - Importing

    private func startImport() {
        guard store.canImport(isPro: pro.isPro) else { showPaywall = true; return }
        showImporter = true
    }

    private func runImport(_ url: URL, removeAfter: Bool = false) {
        importing = true
        Task {
            do {
                let meta = try await store.importChat(from: url)
                importing = false
                Haptics.success()
                toast = "Imported \(meta.messageCount) messages"
                path = [.chat(meta.id, nil)]
                importNote = meta.missingFilesNote
            } catch {
                importing = false
                Haptics.warning()
                toast = (error as? LocalizedError)?.errorDescription ?? "This file couldn't be imported."
            }
            if removeAfter { try? FileManager.default.removeItem(at: url) }
        }
    }

    /// "Open in" / "Copy to Chat Vault" from the share sheet or Files.
    private func handleOpen(_ url: URL) {
        guard url.isFileURL else { return }
        let inbox = url.path.contains("/Inbox/")
        guard store.canImport(isPro: pro.isPro) else {
            if inbox { try? FileManager.default.removeItem(at: url) }
            showPaywall = true
            return
        }
        runImport(url, removeAfter: inbox)
    }
}

/// Asks before a chat is deleted.
struct ChatDeleteDialog: ViewModifier {
    @Binding var chat: CVChatMeta?
    let onDelete: (CVChatMeta) -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("Delete this chat?", isPresented: Binding(
            get: { chat != nil }, set: { if !$0 { chat = nil } }),
            titleVisibility: .visible, presenting: chat) { target in
            Button("Delete \(target.title)", role: .destructive) { onDelete(target) }
                .accessibilityIdentifier("confirmDelete")
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The imported copy and its media are removed from Chat Vault. The original chat is not affected.")
        }
    }
}
