import SwiftUI
import UniformTypeIdentifiers

enum AppTab: Hashable { case codes, favorites, backup, settings }

/// The unlocked app: four tabs, the raised add button and the pushed code detail.
struct MainView: View {
    @EnvironmentObject var store: AccountStore
    @EnvironmentObject var pro: ProStore
    @State private var tab: AppTab = .codes
    @State private var path: [UUID] = []
    @State private var showAdd = false
    @EnvironmentObject private var draft: AddDraft
    @State private var showPaywall = false
    @State private var toast: String?

    private let tabs = [
        KitTab(AppTab.codes, "Codes", "key.fill"),
        KitTab(AppTab.favorites, "Favorites", "star.fill"),
        KitTab(AppTab.backup, "Backup", "lock.doc.fill"),
        KitTab(AppTab.settings, "Settings", "gearshape.fill"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            page
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    KitTabBar(tabs: tabs, selection: $tab, actionIcon: "plus", actionLabel: "Add account",
                              actionID: "addButton", action: { addTapped() })
                }
                .ignoresSafeArea(.keyboard, edges: .bottom)
                .background(Kit.page.ignoresSafeArea())
                .navigationTitle(tab == .favorites ? "Favorites" : "Codes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: UUID.self) { id in
                    CodeDetailView(accountID: id, flash: { flash($0) })
                }
        }
        .overlay(alignment: .bottom) { toastView }
        .sheet(isPresented: $showAdd) {
            AddAccountView { added in flash("\(added.title) added") }
        }
        // Locking removes this screen. A form that was open then comes back as it was.
        .onAppear { if draft.addOpen { showAdd = true } }
        .onChange(of: showAdd) { _, open in
            // Locking removes this whole screen without closing the sheet, so "closed" here is always the user.
            if open { draft.addOpen = true } else { draft.clear() }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .codes: codes(favoritesOnly: false)
        case .favorites: codes(favoritesOnly: true)
        case .backup: BackupView()
        case .settings: SettingsView()
        }
    }

    private func codes(favoritesOnly: Bool) -> some View {
        CodesView(favoritesOnly: favoritesOnly,
                  onAdd: { addTapped() },
                  onOpen: { path = [$0.id] },
                  onSettings: { tab = .settings },
                  flash: { flash($0) })
            .id(favoritesOnly)
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            Label(toast, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 104)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .accessibilityIdentifier("toast")
        }
    }

    private func addTapped() {
        // Nothing can be saved while the Keychain couldn't be read; the Codes tab explains why.
        if store.loadFailed { tab = .codes; return }
        if store.canAdd(isPro: pro.isPro) { showAdd = true } else { showPaywall = true }
    }

    private func flash(_ text: String) {
        withAnimation { toast = text }
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation { if toast == text { toast = nil } }
        }
    }
}

enum CodeClipboard {
    /// Local only (no Universal Clipboard) and wiped after 60 seconds.
    @MainActor static func copy(_ a: OTPAccount, now: Date) {
        UIPasteboard.general.setItems([[UTType.plainText.identifier: a.code(at: now)]],
                                      options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
}
