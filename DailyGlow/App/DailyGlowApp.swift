import SwiftUI
import UIKit

@main
struct DailyGlowApp: App {
    @StateObject private var store = JournalStore()
    @StateObject private var pro = ProStore()
    @StateObject private var settings = AppSettings()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(settings)
                .task { await pro.load() }
        }
    }
}

enum GlowTab: Hashable {
    case today, journal, affirm, insights

    var title: String {
        switch self {
        case .today: return "Today"
        case .journal: return "Journal"
        case .affirm: return "Affirm"
        case .insights: return "Insights"
        }
    }
}

enum GlowRoute: Hashable {
    case write
    case entry(UUID)
}

struct RootView: View {
    @EnvironmentObject var store: JournalStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var draft = TodayDraft()
    @State private var locked = true
    @State private var tab: GlowTab = .today
    @State private var path: [GlowRoute] = []
    @State private var keyboardUp = false

    /// Doesn't wait for the purchase check: the journal must never be visible first. (Only Pro can switch the lock on.)
    private var lockActive: Bool { settings.lockOn && locked }
    /// Hides the journal in the app switcher.
    private var coverActive: Bool { settings.lockOn && !locked && scenePhase != .active }

    private let tabs = [
        KitTab(GlowTab.today, "Today", "sun.max"),
        KitTab(GlowTab.journal, "Journal", "calendar"),
        KitTab(GlowTab.affirm, "Affirm", "quote.bubble"),
        KitTab(GlowTab.insights, "Insights", "chart.line.uptrend.xyaxis"),
    ]

    var body: some View {
        stack
            // Behind the lock nothing can be tapped or read out.
            .allowsHitTesting(!lockActive)
            .accessibilityHidden(lockActive || coverActive)
            .overlay {
                if lockActive {
                    LockView { locked = false }
                } else if coverActive {
                    SkyScene(ground: 260).ignoresSafeArea()
                }
            }
            .onAppear {
                if !settings.lockOn { locked = false }
                draft.restore(from: store)
                draft.refresh(from: store)
            }
            .onChange(of: store.entries) { _, _ in draft.refresh(from: store) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { locked = settings.lockOn }
                if phase == .active { wake() } else { draft.keep(in: store) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in wake() }
            .alert("Your journal", isPresented: problemShown, presenting: store.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                keyboardUp = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardUp = false
            }
    }

    private var problemShown: Binding<Bool> {
        Binding(get: { store.problem != nil }, set: { if !$0 { store.problem = nil } })
    }

    /// Follows the time zone and the date. A page left from an earlier day goes to the journal, so its screen closes.
    private func wake() {
        if store.wake() { draft.restore(from: store) }
        if draft.refresh(from: store) { path.removeAll { $0 == .write } }
    }

    private var stack: some View {
        NavigationStack(path: $path) {
            tabContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // Out of the way while typing an affirmation.
                    if !keyboardUp { bottomBar }
                }
                .navigationTitle(tab.title)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: GlowRoute.self) { route in destination(route) }
        }
    }

    private var bottomBar: some View {
        KitTabBar(tabs: tabs, selection: $tab, actionIcon: "pencil", actionLabel: "Write today's entry",
                  actionID: "writeButton", action: write)
    }

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .today: TodayView(draft: draft, write: write, open: open, showAffirmations: { tab = .affirm })
        case .journal: JournalView(write: write, open: open)
        case .affirm: AffirmationsView()
        case .insights: InsightsView()
        }
    }

    @ViewBuilder private func destination(_ route: GlowRoute) -> some View {
        switch route {
        case .write: WriteView(draft: draft, done: { path = [] })
        case .entry(let id): EntryDetailView(entryID: id)
        }
    }

    private func write() {
        guard path.isEmpty else { return }
        path = [.write]
    }

    private func open(_ id: UUID) {
        guard path.isEmpty else { return }
        path = [.entry(id)]
    }
}

struct LockView: View {
    let onUnlock: () -> Void
    @State private var message: String?
    @State private var asked = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "lock.fill")
                .font(.system(size: 42, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 104, height: 104)
                .background(Kit.card, in: Circle())
                .accessibilityHidden(true)
            Text("Daily Glow is locked").font(.title2.bold()).foregroundStyle(Sky.ink)
            if let message { Text(message).font(.footnote).foregroundStyle(Sky.ink) }
            Spacer()
            Button("Unlock") { unlock() }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("unlockButton")
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { SkyScene(ground: 260).ignoresSafeArea() }
        .contentShape(Rectangle())
        // Keeps VoiceOver out of the journal behind the lock.
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        // Face ID can't be shown while the app is in the background. Asked once: the button asks again.
        .task(id: scenePhase) {
            guard scenePhase == .active, !asked else { return }
            asked = true
            unlock()
        }
    }

    private func unlock() {
        Task {
            switch await AppLock.authenticate(reason: "Unlock your journal") {
            case .done: onUnlock()
            case .refused: message = "Couldn't unlock. Try again."
            case .noPasscode: message = "Set a passcode in iPhone Settings to open your journal."
            }
        }
    }
}
