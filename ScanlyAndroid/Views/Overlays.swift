import SwiftUI
import UIKit

/// The dialogs of the app.
enum AppDialog {
    case confirm(title: String, text: String, confirmLabel: String, onConfirm: () -> Void)
    case rename(initialName: String, onConfirm: (String) -> Void)
    case exportPdf(onGoPremium: () -> Void, onConfirm: (_ watermark: String?, _ password: String?) -> Void)
}

/// Toasts, dialogs and the share sheet: shown once, above every screen.
@MainActor
final class Overlays: ObservableObject {
    @Published var dialog: AppDialog?
    @Published var share: ShareRequest?
    @Published private(set) var toast: String?
    private var toastNumber = 0

    /// Android's Toast: 2 seconds, or 3.5 seconds for a long one. A new one replaces the old one.
    func showToast(_ message: String, long: Bool = false) {
        toastNumber += 1
        let number = toastNumber
        toast = message
        var seconds: Double = long ? 3.5 : 2.0
        if LaunchSetup.slowMessages { seconds = 6.0 }
        let nanos = UInt64(seconds * 1_000_000_000)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: nanos)
            guard let self, self.toastNumber == number else { return }
            self.toast = nil
        }
    }

    func copyToClipboard(_ text: String) {
        ShareUtils.copy(text)
        showToast("Copied to clipboard")
    }

    func openURL(_ text: String) {
        guard let url = ShareUtils.webURL(text) else {
            showToast("No app can open this link")
            return
        }
        if LaunchSetup.noExternal {
            showToast("Opening \(url.absoluteString)")
            return
        }
        UIApplication.shared.open(url, options: [:]) { [weak self] opened in
            if !opened {
                Task { @MainActor in self?.showToast("No app can open this link") }
            }
        }
    }
}

/// Dims the screen and shows the current dialog in the middle.
struct DialogHost: View {
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        if let dialog = overlays.dialog {
            ZStack {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { overlays.dialog = nil }
                    .accessibilityHidden(true)
                content(dialog)
                    .padding(24)
                    .frame(maxWidth: 340)
                    .background(Palette.surfaceContainerHigh, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .padding(.horizontal, 28)
            }
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func content(_ dialog: AppDialog) -> some View {
        switch dialog {
        case .confirm(let title, let text, let confirmLabel, let onConfirm):
            ConfirmDialog(title: title, text: text, confirmLabel: confirmLabel, onConfirm: onConfirm)
        case .rename(let initialName, let onConfirm):
            RenameDialog(initialName: initialName, onConfirm: onConfirm)
        case .exportPdf(let onGoPremium, let onConfirm):
            ExportPdfDialog(onGoPremium: onGoPremium, onConfirm: onConfirm)
        }
    }
}

/// Title, body and the row of text buttons that every dialog shares.
struct DialogFrame<Content: View>: View {
    let title: String
    let confirmLabel: String
    let onConfirm: () -> Void
    let content: Content
    @EnvironmentObject private var overlays: Overlays

    init(title: String, confirmLabel: String, onConfirm: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.confirmLabel = confirmLabel
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title)
                .font(Typo.headlineSmall)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("dialogTitle")
            content
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { overlays.dialog = nil }
                    .buttonStyle(PlainTextButtonStyle())
                    .accessibilityIdentifier("dialogCancel")
                Button(confirmLabel, action: onConfirm)
                    .buttonStyle(PlainTextButtonStyle())
                    .accessibilityIdentifier("dialogConfirm")
            }
        }
    }
}

struct ConfirmDialog: View {
    let title: String
    let text: String
    let confirmLabel: String
    let onConfirm: () -> Void
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        DialogFrame(title: title, confirmLabel: confirmLabel, onConfirm: {
            overlays.dialog = nil
            onConfirm()
        }) {
            Text(text)
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .accessibilityIdentifier("dialogText")
        }
    }
}

struct RenameDialog: View {
    let initialName: String
    let onConfirm: (String) -> Void
    @EnvironmentObject private var overlays: Overlays
    @State private var name = ""

    var body: some View {
        DialogFrame(title: "Rename", confirmLabel: "Save", onConfirm: save) {
            OutlinedField(label: "Name", text: $name, id: "renameField")
                .padding(.top, 4)
        }
        .onAppear { name = initialName }
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        overlays.dialog = nil
        onConfirm(trimmed)
    }
}

/// Export options. Watermark and password are premium features:
/// for free users the rows show a lock and lead to the paywall.
struct ExportPdfDialog: View {
    let onGoPremium: () -> Void
    let onConfirm: (String?, String?) -> Void
    @EnvironmentObject private var overlays: Overlays
    @EnvironmentObject private var prefs: UserPrefs

    @State private var watermarkEnabled = false
    @State private var watermarkText = "CONFIDENTIAL"
    @State private var passwordEnabled = false
    @State private var password = ""

    var body: some View {
        DialogFrame(title: "Export PDF", confirmLabel: "Export & share", onConfirm: confirm) {
            VStack(alignment: .leading, spacing: 8) {
                optionRow(label: "Text watermark", checked: watermarkEnabled, id: "watermarkCheck") {
                    watermarkEnabled.toggle()
                }
                if watermarkEnabled && prefs.isPremium {
                    OutlinedField(label: "Watermark text", text: $watermarkText, id: "watermarkField")
                        .padding(.vertical, 4)
                }
                optionRow(label: "Password", checked: passwordEnabled, id: "passwordCheck") {
                    passwordEnabled.toggle()
                }
                if passwordEnabled && prefs.isPremium {
                    OutlinedField(label: "Password", text: $password, id: "passwordField")
                        .padding(.vertical, 4)
                }
            }
        }
    }

    private func optionRow(label: String, checked: Bool, id: String, toggle: @escaping () -> Void) -> some View {
        let premium = prefs.isPremium
        let on = checked && premium
        return HStack(spacing: 4) {
            Button {
                if premium { toggle() } else { goPremium() }
            } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .font(.system(size: 22))
                    .foregroundStyle(on ? Palette.brandBlue : Palette.onSurfaceVariant)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityValue(on ? "on" : "off")
            .accessibilityIdentifier(id)
            Text(label)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
            Spacer(minLength: 0)
            if !premium {
                Image(systemName: "lock.fill")
                    .foregroundStyle(Palette.brandBlue)
                    .accessibilityLabel("Premium feature")
                    .accessibilityIdentifier("\(id)Lock")
            }
        }
    }

    private func goPremium() {
        overlays.dialog = nil
        onGoPremium()
    }

    private func confirm() {
        // Entitlement double-check: premium options only apply for premium users.
        let premium = prefs.isPremium
        let markOn: Bool = premium && watermarkEnabled
        let blank: Bool = watermarkText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let watermark: String? = (markOn && !blank) ? watermarkText : nil
        let passwordOn: Bool = premium && passwordEnabled
        let pwd: String? = (passwordOn && !password.isEmpty) ? password : nil
        overlays.dialog = nil
        onConfirm(watermark, pwd)
    }
}
