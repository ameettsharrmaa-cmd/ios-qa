import SwiftUI
import UIKit

/// A window above everything, open sheets included, that hides the codes while the app is
/// locked or shown in the app switcher.
@MainActor
final class CoverWindow {
    private var window: UIWindow?

    func show(_ content: AnyView) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let w = UIWindow(windowScene: scene)
        w.windowLevel = UIWindow.Level.alert + 1
        w.rootViewController = UIHostingController(rootView: content)
        w.isHidden = false
        window = w
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}
