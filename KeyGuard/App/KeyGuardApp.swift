import SwiftUI

@main
struct KeyGuardApp: App {
    @StateObject private var store = AccountStore()
    @StateObject private var pro = ProStore()
    @StateObject private var lock = AppLock()
    @StateObject private var draft = AddDraft()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(lock)
                .environmentObject(draft)
                .task { await pro.load() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AccountStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var lock: AppLock
    @Environment(\.scenePhase) private var phase
    @State private var cover = CoverWindow()
    @State private var returning = false

    var body: some View {
        ZStack {
            // While locked the code list isn't built at all, so nothing (not even VoiceOver) can read it.
            if !lock.locked {
                MainView().accessibilityHidden(phase != .active)
            }
            if lock.locked {
                LockView().transition(.opacity)
            } else if phase != .active {
                // Hides codes in the app switcher.
                PrivacyCover()
            }
        }
        .onAppear { askToUnlock() }
        .onChange(of: phase) { _, p in
            if p == .background { lock.lockIfNeeded(); returning = true }
            updateCover(p)
            guard p == .active else { return }
            store.reloadIfFailed()
            // Asked once per return, and only now: iOS shows no Face ID to an app in the background.
            if returning { returning = false; askToUnlock() }
        }
        .onChange(of: lock.locked) { _, _ in updateCover(phase) }
    }

    /// The views above can't cover a sheet that is open, this can.
    private func updateCover(_ phase: ScenePhase) {
        let paying = phase == .inactive && pro.purchasing // Apple's payment sheet is in front
        if lock.locked || (phase != .active && !paying) {
            cover.show(AnyView(CoverContent().environmentObject(lock)))
        } else {
            cover.hide()
        }
    }

    private func askToUnlock() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-showLock") { return }
        #endif
        if lock.locked { Task { await lock.unlock() } }
    }
}

private struct CoverContent: View {
    @EnvironmentObject var lock: AppLock

    var body: some View {
        if lock.locked { LockView() } else { PrivacyCover() }
    }
}

struct PrivacyCover: View {
    var body: some View {
        ZStack {
            Kit.gradient.ignoresSafeArea()
            Image(systemName: "lock.shield.fill").font(.system(size: 60)).foregroundStyle(.white)
        }
    }
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct ExportFile: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
