import SwiftUI
import UIKit

@main
struct ManifestAloudApp: App {
    @StateObject private var store = EntryStore.live()
    @StateObject private var router = AppRouter()
    @StateObject private var overlays = Overlays()
    @StateObject private var pro = ProStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(router)
                .environmentObject(overlays)
                .environmentObject(pro)
                .task { await pro.load() }
                // Light only: the app does not follow the system dark setting.
                .preferredColorScheme(.light)
        }
    }
}

/// Every screen that is pushed over the tabs.
enum Route: Hashable {
    case record
    case saveRecording(url: URL, durationMs: Int)
    case write(kind: EntryType, existingID: String?, initialText: String?)
    case dictate
    case voiceDetail(String)
    case writtenDetail(String)
    case reading(category: String, index: Int)
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Route] = []
    /// True for a moment after a save: Home tints its newest row.
    @Published private(set) var flashTop = false
    /// Shows the Pro plans.
    @Published var showPaywall = false
    private var flashNumber = 0

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        if !path.isEmpty { path.removeLast() }
    }

    func popToRoot() {
        path.removeAll()
    }

    /// Back to Home after a new entry was saved, with the newest row tinted for 1.6 s.
    func finishSaved() {
        popToRoot()
        flashNumber += 1
        let number = flashNumber
        flashTop = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard let self, self.flashNumber == number else { return }
            self.flashTop = false
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationStack(path: $router.path) {
                TabScaffold()
                    .screenFrame()
                    .navigationDestination(for: Route.self) { route in
                        destination(route)
                    }
            }
            if let message = overlays.snack {
                SnackbarView(message: message)
                    // Above the tab bar on the tabs, near the bottom edge on pushed screens.
                    .padding(.bottom, router.path.isEmpty ? 72 : 16)
                    .transition(.opacity)
            }
            DialogHost()
        }
        .sheet(isPresented: $router.showPaywall) {
            PaywallView()
        }
        .animation(.easeInOut(duration: 0.2), value: overlays.snack)
        .animation(.easeInOut(duration: 0.15), value: overlays.dialog == nil)
        .tint(Palette.primary)
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .record:
            RecordView()
        case .saveRecording(let url, let durationMs):
            SaveRecordingView(audioURL: url, durationMs: durationMs)
        case .write(let kind, let existingID, let initialText):
            WriteView(kind: kind, existing: existingID.flatMap { store.entry(id: $0) }, initialText: initialText)
        case .dictate:
            DictateView()
        case .voiceDetail(let id):
            VoiceDetailView(entryID: id)
        case .writtenDetail(let id):
            WrittenDetailView(entryID: id)
        case .reading(let category, let index):
            ReadingView(category: category, initialIndex: index)
        }
    }
}

/// The two tabs with the bar under them. Each tab keeps its chosen filter while the other one is shown.
/// Only the shown tab is on screen, so VoiceOver cannot reach the other one.
struct TabScaffold: View {
    @State private var tab = 0
    @State private var homeFilter: EntryType?
    @State private var topic: String?

    var body: some View {
        VStack(spacing: 0) {
            Group {
                if tab == 0 {
                    HomeView(filter: $homeFilter)
                } else {
                    AffirmationsView(selected: $topic)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            bar
        }
        .ignoresSafeArea(.keyboard)
    }

    private var bar: some View {
        HStack(spacing: 0) {
            item(0, "Home", "house", "house.fill")
            item(1, "Affirmations", "sparkles", "sparkles")
        }
        .frame(height: 56)
        .background(
            Color.white
                .shadow(color: .black.opacity(0.12), radius: 4, y: -1)
                .ignoresSafeArea(edges: .bottom)
        )
    }

    private func item(_ index: Int, _ title: String, _ symbol: String, _ activeSymbol: String) -> some View {
        let selected = tab == index
        return Button {
            tab = index
        } label: {
            VStack(spacing: 2) {
                Image(systemName: selected ? activeSymbol : symbol)
                    .font(.system(size: 20, weight: selected ? .semibold : .regular))
                    .frame(height: 24)
                Text(title)
                    .font(Typo.font(selected ? 14 : 12))
            }
            .foregroundStyle(selected ? Palette.blue : Palette.onSurfaceVariant)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("tab-\(title)")
    }
}

/// The system bar is hidden on every screen, which would switch the swipe-back gesture off. This keeps it.
extension UINavigationController: UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
