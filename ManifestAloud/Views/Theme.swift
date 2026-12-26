import SwiftUI
import UIKit

/// The app's own look: white canvas, sage green accent, no heavy shadows. Light only.
/// Colours are the Material 3 roles made from the seed #6C8C7C.
enum Palette {
    static let primary = Color(hex: 0x1D6B4F)
    static let onPrimary = Color.white
    static let primaryContainer = Color(hex: 0xA7F2CF)
    static let onPrimaryContainer = Color(hex: 0x002115)
    static let secondaryContainer = Color(hex: 0xCFE9DA)
    static let onSecondaryContainer = Color(hex: 0x092017)
    static let onSurface = Color(hex: 0x171D1A)
    static let onSurfaceVariant = Color(hex: 0x404944)
    static let outline = Color(hex: 0x707973)
    static let outlineVariant = Color(hex: 0xBFC9C2)
    static let error = Color(hex: 0xBA1A1A)
    static let onError = Color.white
    static let errorContainer = Color(hex: 0xFFDAD6)
    static let onErrorContainer = Color(hex: 0x410002)
    static let surfaceHighest = Color(hex: 0xDEE4DE)
    static let inverseSurface = Color(hex: 0x2C322E)
    static let onInverseSurface = Color(hex: 0xECF2ED)
    /// App bar text.
    static let ink = Color(hex: 0x1A1C1A)

    // The Affirmations tab and the selected tab are blue.
    static let navy = Color(hex: 0x042C53)
    static let blue = Color(hex: 0x185FA5)
    static let band = Color(hex: 0xE6F1FB)
}

extension Color {
    init(hex: UInt32) {
        let red = Double((hex >> 16) & 0xFF) / 255
        let green = Double((hex >> 8) & 0xFF) / 255
        let blue = Double(hex & 0xFF) / 255
        self.init(red: red, green: green, blue: blue)
    }
}

/// System font at the Material sizes, following the text size set in iOS.
enum Typo {
    static func font(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        Font.system(size: UIFontMetrics.default.scaledValue(for: size), weight: weight)
    }

    static func serif(_ size: CGFloat) -> Font {
        Font.system(size: UIFontMetrics.default.scaledValue(for: size), weight: .regular, design: .serif)
    }

    static let display = font(45, .light)
    static let headline = font(24)
    static let titleLarge = font(22)
    static let titleMedium = font(16, .medium)
    static let bodyLarge = font(16)
    static let bodyMedium = font(14)
    static let bodySmall = font(12)
    static let label = font(14, .medium)
}

// MARK: App bar

/// White bar, 56 points, centred title. `back` adds the back chevron.
struct AppBar<Trailing: View>: View {
    var title: String = ""
    var back: (() -> Void)?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ZStack {
            Text(title)
                .font(Typo.font(20, .semibold))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 96)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                if let back {
                    IconButton(symbol: "chevron.left", label: "Back", id: "backButton", color: Palette.ink, action: back)
                }
                Spacer(minLength: 0)
                trailing()
            }
            .padding(.horizontal, 4)
        }
        .frame(height: 56)
        .frame(maxWidth: .infinity)
        .background(Color.white)
    }
}

extension AppBar where Trailing == EmptyView {
    init(title: String = "", back: (() -> Void)? = nil) {
        self.init(title: title, back: back, trailing: { EmptyView() })
    }
}

/// A 48 point icon button.
struct IconButton: View {
    let symbol: String
    let label: String
    var id: String = ""
    var size: CGFloat = 22
    var frame: CGFloat = 48
    var color: Color = Palette.onSurfaceVariant
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(color.opacity(isEnabled ? 1 : 0.38))
                .frame(width: frame, height: frame)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// The screen under a pushed route: white, own app bar, the system bar hidden.
struct ScreenFrame: ViewModifier {
    var background: Color = .white

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(background.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .navigationBarBackButtonHidden(true)
            .tint(Palette.primary)
    }
}

extension View {
    func screenFrame(background: Color = .white) -> some View {
        modifier(ScreenFrame(background: background))
    }

    /// Line height as a multiple of the font size, as the original sets it.
    func lineHeight(_ multiple: CGFloat, size: CGFloat) -> some View {
        lineSpacing(max(0, size * (multiple - 1.2)))
    }
}

// MARK: Buttons

/// Filled button: 14 point corners, generous padding.
struct FilledStyle: ButtonStyle {
    var background: Color = Palette.primary
    var foreground: Color = Palette.onPrimary
    var extraVertical: CGFloat = 0
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .foregroundStyle(isEnabled ? foreground : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .padding(.vertical, 16 + extraVertical)
            .frame(minHeight: 40)
            .background(isEnabled ? background : Palette.onSurface.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

/// Text button in the accent colour.
struct FlatStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .foregroundStyle(isEnabled ? Palette.primary : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 12)
            .frame(minHeight: 40)
            .background(configuration.isPressed ? Palette.primary.opacity(0.1) : Color.clear, in: Capsule())
            .contentShape(Rectangle())
    }
}

/// Outlined pill button.
struct OutlinedStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typo.label)
            .foregroundStyle(isEnabled ? Palette.primary : Palette.onSurface.opacity(0.38))
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .frame(minHeight: 40)
            .background(configuration.isPressed ? Palette.primary.opacity(0.1) : Color.clear, in: Capsule())
            .overlay(Capsule().stroke(Palette.outline, lineWidth: 1))
            .contentShape(Rectangle())
    }
}

/// Round avatar with an icon, as in the list rows and the create sheet.
struct IconAvatar: View {
    let symbol: String
    var diameter: CGFloat = 40
    var iconSize: CGFloat = 18
    var background: Color = Palette.secondaryContainer
    var foreground: Color = Palette.onSecondaryContainer

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: iconSize, weight: .medium))
            .foregroundStyle(foreground)
            .frame(width: diameter, height: diameter)
            .background(background, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The Material switch: a pill track with a thumb that grows when on.
struct MaterialSwitch: View {
    let isOn: Bool
    let label: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Palette.primary : Palette.surfaceHighest)
                    .overlay(Capsule().stroke(isOn ? Color.clear : Palette.outline, lineWidth: 2))
                Circle()
                    .fill(isOn ? Palette.onPrimary : Palette.outline)
                    .frame(width: isOn ? 24 : 16, height: isOn ? 24 : 16)
                    .padding(.horizontal, isOn ? 4 : 8)
            }
            .frame(width: 52, height: 32)
            .animation(.easeInOut(duration: 0.15), value: isOn)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn ? "On" : "Off")
        .accessibilityIdentifier(id)
    }
}

/// Outlined text field with a floating label, as on the Save recording screen.
struct OutlinedField: View {
    let label: String
    let hint: String
    @Binding var text: String
    let id: String
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool

    private var floated: Bool { focused || !text.isEmpty }

    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 4)
                .stroke(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
            TextField("", text: $text, prompt: Text(floated ? hint : label).foregroundColor(Palette.onSurfaceVariant))
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
                .focused($focused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .padding(.horizontal, 16)
                .frame(height: 56)
                .accessibilityIdentifier(id)
            if floated {
                Text(label)
                    .font(Typo.bodySmall)
                    .foregroundStyle(focused ? Palette.primary : Palette.onSurfaceVariant)
                    .padding(.horizontal, 4)
                    .background(Color.white)
                    .offset(x: 12, y: -8)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 56)
    }
}

// MARK: Dialogs and snackbars

/// What the root view draws above everything: one dialog and one snackbar at a time.
@MainActor
final class Overlays: ObservableObject {
    enum Dialog {
        case confirmDelete(name: String, onDelete: () -> Void)
        case editTranscript(text: String, onSave: (String) -> Void)
    }

    @Published var dialog: Dialog?
    @Published private(set) var snack: String?
    private var snackNumber = 0

    /// Floating message at the bottom, gone after four seconds. A new one replaces the old one.
    func showSnack(_ message: String) {
        snackNumber += 1
        let number = snackNumber
        snack = message
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard let self, self.snackNumber == number else { return }
            self.snack = nil
        }
    }

    func confirmDelete(_ entry: Entry, onDelete: @escaping () -> Void) {
        dialog = .confirmDelete(name: entry.name, onDelete: onDelete)
    }
}

struct SnackbarView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(Typo.bodyMedium)
            .foregroundStyle(Palette.onInverseSurface)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Palette.inverseSurface, in: RoundedRectangle(cornerRadius: 4))
            .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
            .padding(.horizontal, 16)
            .accessibilityIdentifier("snackbar")
    }
}

/// White card on a dark scrim. A tap outside closes it without acting.
struct DialogHost: View {
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        if let dialog = overlays.dialog {
            ZStack {
                Color.black.opacity(0.54)
                    .ignoresSafeArea()
                    .onTapGesture { overlays.dialog = nil }
                    .accessibilityHidden(true)
                Group {
                    switch dialog {
                    case .confirmDelete(let name, let onDelete):
                        DeleteDialog(name: name, onDelete: onDelete)
                    case .editTranscript(let text, let onSave):
                        TranscriptDialog(initial: text, onSave: onSave)
                    }
                }
                .padding(24)
                .frame(maxWidth: 560)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal, 40)
                .accessibilityElement(children: .contain)
                .accessibilityAddTraits(.isModal)
            }
            .transition(.opacity)
        }
    }
}

/// Confirms permanent deletion of one entry.
struct DeleteDialog: View {
    let name: String
    let onDelete: () -> Void
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Delete \"\(name)\"?")
                .font(Typo.headline)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("deleteDialogTitle")
            Text("This affirmation will be permanently deleted from this device. This cannot be undone.")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Keep") { overlays.dialog = nil }
                    .buttonStyle(FlatStyle())
                    .accessibilityIdentifier("deleteKeep")
                Button("Delete") {
                    overlays.dialog = nil
                    onDelete()
                }
                .buttonStyle(FilledStyle(background: Palette.error, foreground: Palette.onError))
                .accessibilityIdentifier("deleteConfirm")
            }
            .padding(.top, 8)
        }
    }
}

struct TranscriptDialog: View {
    let initial: String
    let onSave: (String) -> Void
    @EnvironmentObject private var overlays: Overlays
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Edit transcript")
                .font(Typo.headline)
                .foregroundStyle(Palette.onSurface)
            TextField("", text: $text, axis: .vertical)
                .lineLimit(3...6)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
                .focused($focused)
                .padding(12)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(focused ? Palette.primary : Palette.outline, lineWidth: focused ? 2 : 1)
                )
                .accessibilityIdentifier("transcriptField")
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { overlays.dialog = nil }
                    .buttonStyle(FlatStyle())
                    .accessibilityIdentifier("transcriptCancel")
                Button("Save") {
                    overlays.dialog = nil
                    onSave(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .buttonStyle(FilledStyle())
                .accessibilityIdentifier("transcriptSave")
            }
            .padding(.top, 8)
        }
        .onAppear { text = initial }
    }
}

/// Shown when the microphone (or speech recognition) was refused.
struct DeniedView: View {
    let message: String
    let permanentlyDenied: Bool
    let onNotNow: () -> Void
    let onRetry: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 48))
                .foregroundStyle(Palette.error)
                .accessibilityHidden(true)
            Text("Microphone access is needed")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .accessibilityIdentifier("deniedTitle")
            Text(message)
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            HStack(spacing: 12) {
                Button("Not now", action: onNotNow)
                    .buttonStyle(FlatStyle())
                    .accessibilityIdentifier("deniedNotNow")
                Button(permanentlyDenied ? "Open settings" : "Try again") {
                    if permanentlyDenied {
                        Permissions.openSettings()
                    } else {
                        onRetry()
                    }
                }
                .buttonStyle(FilledStyle())
                .accessibilityIdentifier("deniedAction")
            }
            .padding(.top, 24)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
