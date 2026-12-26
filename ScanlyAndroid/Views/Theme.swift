import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

/// The Android theme: brand blue plus the Material 3 light defaults.
enum Palette {
    static let brandBlue = Color(hex: 0x2563EB)
    static let onPrimary = Color.white
    static let primaryContainer = Color(hex: 0xDCE4FF)
    static let onPrimaryContainer = Color(hex: 0x0A2472)
    static let surface = Color(hex: 0xFEF7FF)
    static let onSurface = Color(hex: 0x1D1B20)
    static let onSurfaceVariant = Color(hex: 0x49454F)
    static let surfaceVariant = Color(hex: 0xE7E0EC)
    static let surfaceContainer = Color(hex: 0xF3EDF7)
    static let surfaceContainerHigh = Color(hex: 0xECE6F0)
    static let surfaceContainerHighest = Color(hex: 0xE6E0E9)
    static let secondaryContainer = Color(hex: 0xE8DEF8)
    static let outline = Color(hex: 0x79747E)
    static let outlineVariant = Color(hex: 0xCAC4D0)
    static let error = Color(hex: 0xB3261E)
}

/// Material 3 type sizes with the system font.
enum Typo {
    static let headlineMedium = Font.system(size: 28)
    static let headlineSmall = Font.system(size: 24)
    static let titleLarge = Font.system(size: 22)
    static let titleMedium = Font.system(size: 16, weight: .medium)
    static let titleSmall = Font.system(size: 14, weight: .medium)
    static let bodyLarge = Font.system(size: 16)
    static let bodyMedium = Font.system(size: 14)
    static let bodySmall = Font.system(size: 12)
    static let labelLarge = Font.system(size: 14, weight: .medium)
    static let labelMedium = Font.system(size: 12, weight: .medium)
    static let labelSmall = Font.system(size: 11, weight: .medium)
}

// MARK: Buttons

/// Material "Button": filled with the primary colour.
struct FilledButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(enabled ? Palette.onPrimary : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .frame(minHeight: 40)
            .background(enabled ? Palette.brandBlue : Palette.onSurface.opacity(0.12), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}

/// Material "OutlinedButton".
struct OutlinedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(enabled ? Palette.brandBlue : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .frame(minHeight: 40)
            .background(configuration.isPressed ? Palette.brandBlue.opacity(0.1) : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(Palette.outline, lineWidth: 1))
            .contentShape(Capsule())
    }
}

/// Material "TextButton".
struct PlainTextButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(Palette.brandBlue)
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(configuration.isPressed ? Palette.brandBlue.opacity(0.1) : Color.clear, in: Capsule())
            .contentShape(Capsule())
    }
}

/// A 48 pt round icon button, like Material's IconButton.
struct IconButton: View {
    let systemName: String
    let label: String
    var tint: Color = Palette.onSurfaceVariant
    var id: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id ?? label)
    }
}

// MARK: Surfaces

extension View {
    /// Material filled card.
    func cardSurface(_ color: Color = Palette.surfaceContainerHighest) -> some View {
        background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// A screen pushed over the tabs: no system bar, the app's own background.
    func screenFrame() -> some View {
        frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.surface.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
    }
}

/// Material top app bar: back arrow, title, actions.
struct TopBar<Actions: View>: View {
    let title: String
    let onBack: () -> Void
    let actions: Actions

    init(title: String, onBack: @escaping () -> Void, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.onBack = onBack
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 0) {
            IconButton(systemName: "arrow.left", label: "Back", tint: Palette.onSurface, id: "backButton", action: onBack)
            Text(title)
                .font(Typo.titleLarge)
                .foregroundStyle(Palette.onSurface)
                .lineLimit(1)
                .truncationMode(.tail)
                .padding(.leading, 4)
                .accessibilityIdentifier("screenTitle")
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            actions
        }
        .padding(.horizontal, 4)
        .frame(height: 64)
        .background(Palette.surface)
    }
}

extension TopBar where Actions == EmptyView {
    init(title: String, onBack: @escaping () -> Void) {
        self.init(title: title, onBack: onBack) { EmptyView() }
    }
}

/// Material outlined text field with a floating label or a placeholder and an optional leading icon.
struct OutlinedField: View {
    var label: String? = nil
    var placeholder: String = ""
    var icon: String? = nil
    @Binding var text: String
    var id: String
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 18))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .accessibilityHidden(true)
            }
            TextField(placeholder, text: $text)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
                .focused($focused)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .stroke(focused ? Palette.brandBlue : Palette.outline, lineWidth: focused ? 2 : 1)
        )
        .overlay(alignment: .topLeading) { floatingLabel }
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }

    @ViewBuilder
    private var floatingLabel: some View {
        if let label {
            Text(label)
                .font(Typo.bodySmall)
                .foregroundStyle(focused ? Palette.brandBlue : Palette.onSurfaceVariant)
                .padding(.horizontal, 4)
                .background(Palette.surfaceContainerHigh)
                .offset(x: 12, y: -8)
                .accessibilityHidden(true)
        }
    }
}

/// Android's toast: a short message near the bottom of the screen.
struct ToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Typo.bodyMedium)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .background(Color(hex: 0x323232).opacity(0.94), in: Capsule())
            .padding(.horizontal, 32)
            .accessibilityIdentifier("toast")
    }
}

/// A picture from a file, loaded off the main thread and again whenever `stamp` changes.
struct FileImage: View {
    let url: URL
    let stamp: Int64
    var fill: Bool = true
    var maxPixels: CGFloat = 700
    var backdrop: Color = Palette.surfaceVariant

    @State private var image: UIImage?

    private struct Key: Hashable {
        let url: URL
        let stamp: Int64
    }

    var body: some View {
        backdrop
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                }
            }
            .clipped()
            .task(id: Key(url: url, stamp: stamp)) {
                let path = url.path
                let limit = maxPixels
                let loaded: UIImage? = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                    PictureLoader.load(path: path, maxPixels: limit)
                }.value
                image = loaded
            }
    }
}

/// Reads picture files. Not a view, so it can run off the main thread.
enum PictureLoader {
    /// The picture, made smaller when its longer side is over `maxPixels`.
    static func load(path: String, maxPixels: CGFloat) -> UIImage? {
        guard let full = UIImage(contentsOfFile: path) else { return nil }
        let size = ImageFilters.pixelSize(of: full)
        let longest: CGFloat = max(size.width, size.height)
        guard longest > maxPixels, longest > 0 else { return full }
        let ratio: CGFloat = maxPixels / longest
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            full.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
