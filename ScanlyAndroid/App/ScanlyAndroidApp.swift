import SwiftUI
import UIKit

@main
struct ScanlyAndroidApp: App {
    @StateObject private var prefs: UserPrefs
    @StateObject private var repo: DocRepository
    @StateObject private var router = AppRouter()
    @StateObject private var overlays = Overlays()

    init() {
        #if DEBUG
        HangLog.startIfAsked()
        #endif
        LaunchSetup.prepareDefaults()
        _prefs = StateObject(wrappedValue: UserPrefs())
        _repo = StateObject(wrappedValue: DocRepository.live())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(prefs)
                .environmentObject(repo)
                .environmentObject(router)
                .environmentObject(overlays)
                // Light only: the approved design has one white look.
                .preferredColorScheme(.light)
        }
    }
}

/// Every screen that is pushed over the tabs.
enum Route: Hashable {
    case doc(Int64)
    case page(Int64)
    /// The page editor with the signature ready to place.
    case signPage(Int64)
    case ocr
    // The tools started from a document: it is chosen already.
    case ocrDoc(Int64)
    case protectDoc(Int64)
    case compressDoc(Int64)
    case qr
    case signaturePad
    case protect
    case compress
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var path: [Route] = []
    /// A document that has just come in: "What next?" opens over it once.
    var newDocument: Int64?

    func push(_ route: Route) {
        path.append(route)
    }

    func pop() {
        if !path.isEmpty { path.removeLast() }
    }
}

/// Start: onboarding when it was never finished, then the tabs.
@MainActor
struct RootView: View {
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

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
            OnboardingView(onFinished: {})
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
        case .signPage(let pageId):
            PageEditorView(pageId: pageId, signFirst: true)
        case .ocr:
            OcrView()
        case .ocrDoc(let docId):
            OcrView(startDoc: docId)
        case .protectDoc(let docId):
            ProtectView(startDoc: docId)
        case .compressDoc(let docId):
            CompressView(startDoc: docId)
        case .qr:
            QrScanView()
        case .signaturePad:
            SignaturePadView()
        case .compress:
            CompressView()
        case .protect:
            ProtectView()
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
