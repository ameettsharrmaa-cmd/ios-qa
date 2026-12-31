import SwiftUI
import UIKit

extension View {
    /// The blue block at the top of a tab: up to the top edge of the screen, with a straight lower edge.
    func blueTop() -> some View {
        background {
            Rectangle()
                .fill(Palette.blueDark)
                .ignoresSafeArea(edges: .top)
                .accessibilityHidden(true)
        }
    }
}

/// The title of a tab in white on the blue block, with a short line under it if there is one.
struct TabTitle: View {
    let title: String
    let titleId: String
    var detail: String? = nil
    var detailId: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(Typo.screenTitle)
                .tracking(-0.5)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier(titleId)
            if let detail {
                Text(detail)
                    .font(Typo.meta)
                    .foregroundStyle(Palette.blueLight)
                    .accessibilityIdentifier(detailId)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// White clock and battery while a blue block is under them. The app is light only, so iOS would draw them black.
/// A clear window that takes no touches decides the colour; hidden, the screens below decide again.
@MainActor
enum StatusBarInk {
    private final class LightController: UIViewController {
        override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    }

    private static var window: UIWindow?

    /// A tab with its blue block is on screen: nothing is pushed over it.
    static var tabIsOpen = false { didSet { apply() } }
    /// The document camera covers the screen and looks after the status bar itself.
    static var cameraIsOpen = false { didSet { apply() } }

    private static func apply() {
        guard tabIsOpen && !cameraIsOpen else {
            window?.isHidden = true
            return
        }
        if window == nil {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            guard let scene = scenes.first else { return }
            let made = UIWindow(windowScene: scene)
            let controller = LightController()
            controller.view.backgroundColor = .clear
            controller.view.isUserInteractionEnabled = false
            made.rootViewController = controller
            made.backgroundColor = .clear
            made.isUserInteractionEnabled = false
            made.accessibilityElementsHidden = true
            made.windowLevel = .normal + 1
            window = made
        }
        window?.isHidden = false
    }
}
