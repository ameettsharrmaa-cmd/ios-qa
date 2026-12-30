import SwiftUI
import UIKit

@main
struct ScanlyAndroidApp: App {
    @StateObject private var prefs: UserPrefs
    @StateObject private var billing: BillingManager
    @StateObject private var repo: DocRepository
    @StateObject private var router = AppRouter()
    @StateObject private var overlays = Overlays()

    init() {
        LaunchSetup.prepareDefaults()
        let prefs = UserPrefs()
        if LaunchSetup.allFree { prefs.setPremium(true, productId: nil) }
        if LaunchSetup.forcePro { prefs.setPremium(true, productId: BillingManager.yearly) }
        _prefs = StateObject(wrappedValue: prefs)
        _billing = StateObject(wrappedValue: BillingManager(prefs: prefs))
        _repo = StateObject(wrappedValue: DocRepository.live())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(prefs)
                .environmentObject(billing)
                .environmentObject(repo)
                .environmentObject(router)
                .environmentObject(overlays)
                // Light only: the approved design has one white look.
                .preferredColorScheme(.light)
                .task { await billing.connect() }
        }
    }
}

/// Every screen that is pushed over the tabs.
enum Route: Hashable {
    case doc(Int64)
    case page(Int64)
    case ocr
    case qr
    case signaturePad
    case protect
    case compress
    case paywall
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Route] = []

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        if !path.isEmpty { path.removeLast() }
    }
}

/// Start: onboarding when it was never finished, then the paywall once, then the tabs.
@MainActor
struct RootView: View {
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    /// True between the end of onboarding and the first close of the paywall.
    @State private var launchPaywall = false

    var body: some View {
        ZStack(alignment: .bottom) {
            stage
            if let message = overlays.toast {
                ToastView(message: message)
                    .padding(.bottom, 112)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            DialogHost()
        }
        .animation(.easeInOut(duration: 0.2), value: overlays.toast)
        .animation(.easeInOut(duration: 0.15), value: overlays.dialog == nil)
        .tint(Palette.blue)
        .sheet(item: $overlays.share) { request in
            ShareSheet(items: request.items)
        }
    }

    @ViewBuilder
    private var stage: some View {
        if !prefs.onboardingDone {
            OnboardingView(onFinished: { launchPaywall = !LaunchSetup.allFree })
        } else if launchPaywall {
            PaywallView(onDismiss: { launchPaywall = false })
        } else {
            NavigationStack(path: $router.path) {
                MainView()
                    .screenFrame()
                    .navigationDestination(for: Route.self) { route in
                        destination(route)
                    }
            }
        }
    }

    @ViewBuilder
    private func destination(_ route: Route) -> some View {
        switch route {
        case .doc(let docId):
            DocDetailView(docId: docId)
        case .page(let pageId):
            PageEditorView(pageId: pageId)
        case .ocr:
            OcrView()
        case .qr:
            QrScanView()
        case .signaturePad:
            SignaturePadView()
        case .compress:
            CompressView()
        case .protect:
            ProtectView()
        case .paywall:
            PaywallView(onDismiss: { router.pop() })
                .toolbar(.hidden, for: .navigationBar)
        }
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
