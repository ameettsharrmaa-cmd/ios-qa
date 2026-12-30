import SwiftUI
import UIKit

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

/// The light colour scheme of `presentation/theme/Theme.kt` (the only one the Android app uses),
/// plus the Material 3 defaults for the roles the app does not set.
enum Palette {
    static let primary = Color(hex: 0x1976D2)
    static let onPrimary = Color.white
    static let primaryContainer = Color(hex: 0xD1E4FF)
    static let onPrimaryContainer = Color(hex: 0x001D36)
    static let secondary = Color(hex: 0x535F70)
    static let secondaryContainer = Color(hex: 0xD7E3F7)
    static let tertiary = Color(hex: 0x6B5778)
    static let tertiaryContainer = Color(hex: 0xFFD8E4)
    static let onTertiaryContainer = Color(hex: 0x31111D)
    static let background = Color(hex: 0xFEFEFE)
    static let onBackground = Color(hex: 0x1A1C1E)
    static let surface = Color(hex: 0xFEFEFE)
    static let onSurface = Color(hex: 0x1A1C1E)
    static let surfaceVariant = Color(hex: 0xF0F0F0)
    static let onSurfaceVariant = Color(hex: 0x43474E)
    static let outline = Color(hex: 0xBDBDBD)
    static let outlineVariant = Color(hex: 0xC3C7CF)
    static let error = Color(hex: 0xBA1A1A)
    static let errorContainer = Color(hex: 0xFFDAD6)
    static let onErrorContainer = Color(hex: 0x410002)
    static let inverseSurface = Color(hex: 0x313033)
    static let inverseOnSurface = Color(hex: 0xF4EFF4)

    // Fixed colours of the viewer and the editor.
    static let ink = Color(hex: 0x1A1C1E)
    static let viewerBackdrop = Color(hex: 0xEEEEEE)
    static let cardBorder = Color(hex: 0xE0E0E0)
    static let formatBar = Color(hex: 0xF5F5F5)
    static let activeToggle = Color(hex: 0xE6F1FB)
    static let editorBottomBar = Color(hex: 0xEEF4FB)
    static let placeholder = Color(hex: 0x999999)
    static let mutedText = Color(hex: 0x9E9E9E)

    /// The tile colour of a file kind in the list.
    static func fileType(_ type: DocFileType) -> Color {
        switch type {
        case .pdf: return Color(hex: 0xD32F2F)
        case .docx, .doc: return Color(hex: 0x1976D2)
        case .xlsx, .xls: return Color(hex: 0x388E3C)
        case .pptx, .ppt: return Color(hex: 0xF57C00)
        case .txt: return Color(hex: 0x616161)
        case .unknown: return Color(hex: 0x9E9E9E)
        }
    }
}

/// System font at the Material sizes, following the text size set in iOS.
enum Typo {
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: UIFontMetrics.default.scaledValue(for: size), weight: weight)
    }

    static let displaySmall = font(36)
    static let headlineMedium = font(28)
    static let headlineSmall = font(24)
    static let titleLarge = font(22, .bold)
    static let titleMedium = font(16, .medium)
    static let titleSmall = font(14, .medium)
    static let bodyLarge = font(16)
    static let bodyMedium = font(14)
    static let bodySmall = font(12)
    static let labelLarge = font(14, .medium)
    static let labelMedium = font(12, .medium)
    static let labelSmall = font(11, .medium)
}

// MARK: Screen frame and top bar

/// A screen of the app: own top bar, the system bar hidden, the status bar strip in the primary blue.
struct ScreenFrame: ViewModifier {
    var background: Color = Palette.background

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background, ignoresSafeAreaEdges: .bottom)
            .background(Palette.primary, ignoresSafeAreaEdges: .top)
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .tint(Palette.primary)
    }
}

extension View {
    func screenFrame(background: Color = Palette.background) -> some View {
        modifier(ScreenFrame(background: background))
    }
}

/// An icon button of a bar, 48 points square.
struct BarIconButton: View {
    let symbol: String
    let label: String
    var id: String = ""
    var color: Color = Palette.onSurfaceVariant
    var size: CGFloat = 22
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .regular))
                .foregroundStyle(color.opacity(isEnabled ? 1 : 0.38))
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// The Material top app bar: optional back arrow, title, actions on the right.
struct TopBar<Actions: View>: View {
    let title: String
    var titleFont: Font = Typo.titleLarge
    var background: Color = Palette.surface
    var foreground: Color = Palette.onSurface
    var onBack: (() -> Void)? = nil
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 0) {
            if let onBack {
                BarIconButton(symbol: "arrow.left", label: "Back", id: "backButton", color: foreground, action: onBack)
                    .padding(.leading, 4)
            }
            Text(title)
                .font(titleFont)
                .foregroundStyle(foreground)
                .lineLimit(1)
                .padding(.leading, onBack == nil ? 16 : 4)
                .accessibilityIdentifier("screenTitle")
            Spacer(minLength: 8)
            actions()
        }
        .padding(.trailing, 4)
        .frame(height: 64)
        .background(background)
    }
}


// MARK: Buttons

/// Material filled button: primary pill.
struct FilledButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(isEnabled ? Palette.onPrimary : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .background(isEnabled ? Palette.primary : Palette.onSurface.opacity(0.12), in: Capsule())
            .opacity(configuration.isPressed ? 0.85 : 1)
            .contentShape(Capsule())
    }
}

/// Material outlined button: outline pill, primary text.
struct OutlinedButtonStyle: ButtonStyle {
    var height: CGFloat = 40
    var fullWidth = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.labelLarge)
            .foregroundStyle(isEnabled ? Palette.primary : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .frame(height: height)
            .overlay(Capsule().stroke(Palette.outline, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}

// MARK: Fields and cards

/// Material outlined text field: a rounded outline with the label as the prompt.
struct OutlinedField: View {
    let label: String
    @Binding var text: String
    var id: String = ""
    var keyboard: UIKeyboardType = .default
    var secure = false

    var body: some View {
        Group {
            if secure {
                SecureField(label, text: $text)
            } else {
                TextField(label, text: $text)
                    .keyboardType(keyboard)
            }
        }
        .font(Typo.bodyLarge)
        .foregroundStyle(Palette.onSurface)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled(true)
        .accessibilityIdentifier(id)
        .padding(.horizontal, 16)
        .frame(height: 56)
        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Palette.onSurfaceVariant.opacity(0.6), lineWidth: 1))
    }
}

/// The filled, read-only field of a Material dropdown: small label, value, arrow.
struct DropdownField: View {
    var label: String? = nil
    let value: String

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                if let label {
                    Text(label)
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Text(value)
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurface)
            }
            Spacer()
            Image(systemName: "arrowtriangle.down.fill")
                .font(.system(size: 10))
                .foregroundStyle(Palette.onSurfaceVariant)
        }
        .padding(.horizontal, 16)
        .frame(height: 56)
        .background(Palette.surfaceVariant)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.onSurfaceVariant).frame(height: 1)
        }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
        .contentShape(Rectangle())
    }
}

/// A grey rounded card (Material `Surface` in surfaceVariant).
struct SurfaceCard<Content: View>: View {
    var color: Color = Palette.surfaceVariant
    var radius: CGFloat = 12
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: radius))
    }
}

/// Material circular progress, in the primary colour.
struct Spinner: View {
    var color: Color = Palette.primary

    var body: some View {
        ProgressView()
            .progressViewStyle(.circular)
            .tint(color)
            .accessibilityIdentifier("spinner")
    }
}

/// The label of a menu drawn by the app itself. The name comes from the title of a `Label`, which is the one
/// place where VoiceOver reliably finds the name of a menu button; only the "icon" (our own view) is shown.
struct NamedMenuLabel<Icon: View>: View {
    let name: String
    @ViewBuilder var icon: () -> Icon

    var body: some View {
        Label {
            Text(name)
        } icon: {
            icon()
        }
        .labelStyle(.iconOnly)
    }
}

// MARK: Snackbar, share sheet

struct SnackbarView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Typo.bodyMedium)
            .foregroundStyle(Palette.inverseOnSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Palette.inverseSurface, in: RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("snackbar")
    }
}

struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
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
