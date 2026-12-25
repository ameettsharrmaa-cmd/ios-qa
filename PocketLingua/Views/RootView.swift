import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var speech: SpeechOutput
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        hosted
            .overlay(alignment: .top) { toast }
            .sheet(isPresented: $model.showPaywall) { PaywallView() }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    readLockedFiles()
                    // A voice or dictation language may have been added in Settings.
                    SpeechListener.checkMissingAgain()
                    speech.checkMissingVoicesAgain()
                    model.refreshQuota()
                    learn.refreshQuota()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
                readLockedFiles()
            }
    }

    private func readLockedFiles() {
        history.reloadIfLocked()
        learn.reloadIfLocked()
    }

    @ViewBuilder private var hosted: some View {
        if let engine = model.appleEngine {
            navigation.modifier(EngineHost(engine: engine))
        } else {
            navigation
        }
    }

    private var navigation: some View {
        NavigationStack(path: $model.path) {
            tabContent
                .safeAreaInset(edge: .bottom, spacing: 0) { tabBar }
                .background(Kit.page.ignoresSafeArea())
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: AppRoute.self) { route in destination(route) }
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch model.tab {
        case .home: HomeView()
        case .learn: LearnView()
        case .history: HistoryView()
        case .settings: SettingsView()
        }
    }

    private var tabBar: some View {
        KitTabBar(tabs: [
            KitTab(AppTab.home, "Home", "house.fill"),
            KitTab(AppTab.learn, "Learn", "graduationcap.fill"),
            KitTab(AppTab.history, "History", "clock.arrow.circlepath"),
            KitTab(AppTab.settings, "Settings", "gearshape.fill"),
        ], selection: $model.tab, actionIcon: "mic.fill", actionLabel: "Mix a sentence", actionID: "micButton") {
            model.open(.mix(listen: true))
        }
    }

    @ViewBuilder private func destination(_ route: AppRoute) -> some View {
        switch route {
        case .mix(let listen): MixView(listenAtStart: listen)
        case .text: TextTranslateView()
        case .voice: VoiceView()
        case .camera: CameraView()
        case .conversation: ConversationView()
        case .packs: PacksView()
        case .phrases: PhrasesView()
        case .review: ReviewView()
        case .entry(let id): EntryView(id: id)
        }
    }

    @ViewBuilder private var toast: some View {
        if let text = model.toast {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(Color(red: 0.06, green: 0.12, blue: 0.27), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .padding(.horizontal, 24)
                .padding(.top, 6)
                .transition(.move(edge: .top).combined(with: .opacity))
                .allowsHitTesting(false)
                .accessibilityIdentifier("toast")
        }
    }
}
