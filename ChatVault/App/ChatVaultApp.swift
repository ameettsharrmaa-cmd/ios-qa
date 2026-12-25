import SwiftUI

@main
struct ChatVaultApp: App {
    @StateObject private var store = ChatStore()
    @StateObject private var pro = ProStore()
    @StateObject private var lock = VaultLock()

    init() { ChatExporter.clearTemp() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(lock)
                .task { await pro.load() }
        }
    }
}

@MainActor
struct RootView: View {
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var lock: VaultLock
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboardingDone") private var onboardingDone = false
    @State private var showOnboarding = false
    @State private var cover = CVCoverWindow()
    @State private var returningFromBackground = false

    var body: some View {
        LibraryView()
            .tint(CVTheme.accent)
            .onAppear {
                let args = ProcessInfo.processInfo.arguments
                if args.contains("-resetData") { onboardingDone = false }
                if !onboardingDone && !args.contains("-sampleData") { showOnboarding = true }
                updateCover()
                if lock.isLocked { Task { await lock.unlock() } }
            }
            .sheet(isPresented: $showOnboarding, onDismiss: { onboardingDone = true }) {
                OnboardingView()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background {
                    lock.lockIfEnabled()
                    returningFromBackground = true
                }
                updateCover(phase)
                // Prompt once per return; a failed or cancelled prompt leaves the Unlock button.
                if phase == .active && returningFromBackground {
                    returningFromBackground = false
                    if lock.isLocked { Task { await lock.unlock() } }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
                store.clearCache()
            }
            .onChange(of: lock.isLocked) { _, _ in updateCover() }
            .onChange(of: lock.enabled) { _, _ in updateCover() }
    }

    /// Covers the app (above sheets) while locked, and hides it in the app switcher when the lock is on.
    private func updateCover(_ phase: ScenePhase? = nil) {
        let current = phase ?? scenePhase
        let needsCover = lock.isLocked || (lock.enabled && current != .active && !lock.authenticating)
        if needsCover {
            cover.show(AnyView(VaultCoverView().environmentObject(lock)))
        } else {
            cover.hide()
        }
    }
}

@MainActor
struct VaultCoverView: View {
    @EnvironmentObject var lock: VaultLock

    var body: some View {
        ZStack {
            Kit.gradient.ignoresSafeArea()
            VStack(spacing: 14) {
                Spacer()
                VaultDoor(size: 190, symbol: "lock.fill")
                    .padding(.bottom, 14)
                Text("Chat Vault").font(.largeTitle.bold())
                if lock.isLocked {
                    Text(lock.problem ?? "Your chats are locked.").opacity(0.9).multilineTextAlignment(.center)
                }
                Spacer()
                if lock.isLocked { unlockButton }
            }
            .foregroundStyle(.white)
            .padding(24)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("vaultCover")
    }

    private var unlockIcon: String {
        switch lock.methodName {
        case "Face ID": return "faceid"
        case "Touch ID": return "touchid"
        default: return "lock.open.fill"
        }
    }

    private var unlockButton: some View {
        Button {
            Task { await lock.unlock() }
        } label: {
            Label("Unlock with \(lock.methodName)", systemImage: unlockIcon)
                .font(.headline)
                .foregroundStyle(Kit.blue)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("unlockButton")
    }
}
