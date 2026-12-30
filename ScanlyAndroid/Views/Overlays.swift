import SwiftUI
import UIKit

/// The dialogs of the app.
enum AppDialog {
    case confirm(title: String, text: String, confirmLabel: String, onConfirm: () -> Void)
    case rename(initialName: String, onConfirm: (String) -> Void)
    case exportPdf(fileName: String, pageCount: Int, onGoPremium: () -> Void,
                   onConfirm: (_ watermark: String?, _ password: String?) -> Void)

    /// The export options come up from the bottom; the others sit in the middle.
    var isSheet: Bool {
        if case .exportPdf = self { return true }
        return false
    }
}

/// Toasts, dialogs and the share sheet: shown once, above every screen.
@MainActor
final class Overlays: ObservableObject {
    @Published var dialog: AppDialog?
    @Published var share: ShareRequest?
    @Published private(set) var toast: String?
    private var toastNumber = 0

    /// A short message: 2 seconds, or 3.5 seconds for a long one. A new one replaces the old one.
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

    /// Opens the Files "save here" screen for this file. In a test run it only says what it would save.
    func saveToFiles(_ file: URL) {
        if LaunchSetup.noExternal && !LaunchSetup.realSavePicker {
            showToast("Saving \(file.lastPathComponent) to Files")
            return
        }
        let shown = SaveToFiles.shared.present(file) { [weak self] saved in
            if saved { self?.showToast("Saved to Files") }
        }
        if !shown { share = ShareUtils.pdfRequest(file) }
    }

    /// Opens the iPhone's print screen for this PDF. In a test run it only says what it would print.
    func printPdf(_ file: URL) {
        if LaunchSetup.noExternal && !LaunchSetup.realSavePicker {
            showToast("Printing \(file.lastPathComponent)")
            return
        }
        guard UIPrintInteractionController.isPrintingAvailable, UIPrintInteractionController.canPrint(file) else {
            showToast("Printing is not available on this iPhone")
            return
        }
        let info = UIPrintInfo.printInfo()
        info.jobName = file.deletingPathExtension().lastPathComponent
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = file
        controller.present(animated: true) { [weak self] _, printed, error in
            Task { @MainActor in
                if printed {
                    self?.showToast("Sent to the printer")
                } else if error != nil {
                    self?.showToast("The document could not be printed", long: true)
                }
            }
        }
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

/// Dims the screen and shows the current dialog: in the middle, or as a sheet at the bottom.
struct DialogHost: View {
    @EnvironmentObject private var overlays: Overlays
    @State private var contentHeight: CGFloat = 600

    var body: some View {
        if let dialog = overlays.dialog {
            ZStack {
                Palette.ink.opacity(0.6)
                    .ignoresSafeArea()
                    .onTapGesture { overlays.dialog = nil }
                    .accessibilityHidden(true)
                if dialog.isSheet {
                    sheet(dialog)
                } else {
                    content(dialog)
                        .padding(20)
                        .frame(maxWidth: 350)
                        .background(Palette.page, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                        .padding(.horizontal, 20)
                }
            }
            .transition(.opacity)
        }
    }

    private func sheet(_ dialog: AppDialog) -> some View {
        let corners = UnevenRoundedRectangle(topLeadingRadius: 28, bottomLeadingRadius: 0,
                                             bottomTrailingRadius: 0, topTrailingRadius: 28, style: .continuous)
        return VStack(spacing: 0) {
            Spacer(minLength: 24)
            VStack(spacing: 0) {
                Capsule()
                    .fill(Palette.faint)
                    .frame(width: 40, height: 5)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
                    .accessibilityHidden(true)
                ScrollView {
                    content(dialog)
                        .padding(.horizontal, Metrics.side)
                        .padding(.bottom, 12)
                        // The content's height: a sheet taller than the room above the keyboard scrolls.
                        .background(GeometryReader { geo in
                            Color.clear
                                .onAppear { contentHeight = geo.size.height }
                                .onChange(of: geo.size.height) { _, height in contentHeight = height }
                        })
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: contentHeight)
            }
            .frame(maxWidth: .infinity)
            .background {
                corners
                    .fill(Palette.page)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
    }

    @ViewBuilder
    private func content(_ dialog: AppDialog) -> some View {
        switch dialog {
        case .confirm(let title, let text, let confirmLabel, let onConfirm):
            ConfirmDialog(title: title, text: text, confirmLabel: confirmLabel, onConfirm: onConfirm)
        case .rename(let initialName, let onConfirm):
            RenameDialog(initialName: initialName, onConfirm: onConfirm)
        case .exportPdf(let fileName, let pageCount, let onGoPremium, let onConfirm):
            ExportPdfDialog(fileName: fileName, pageCount: pageCount, onGoPremium: onGoPremium, onConfirm: onConfirm)
        }
    }
}

/// Title, body and the two buttons that every dialog shares.
struct DialogFrame<Content: View>: View {
    let title: String
    let confirmLabel: String
    var confirmIcon: String? = nil
    var destructive: Bool = false
    let onConfirm: () -> Void
    let content: Content
    @EnvironmentObject private var overlays: Overlays

    init(title: String, confirmLabel: String, confirmIcon: String? = nil, destructive: Bool = false,
         onConfirm: @escaping () -> Void, @ViewBuilder content: () -> Content) {
        self.title = title
        self.confirmLabel = confirmLabel
        self.confirmIcon = confirmIcon
        self.destructive = destructive
        self.onConfirm = onConfirm
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(Typo.sheetTitle)
                .foregroundStyle(Palette.ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("dialogTitle")
            content
            HStack(spacing: 10) {
                Button("Cancel") { overlays.dialog = nil }
                    .buttonStyle(SecondaryButtonStyle())
                    .frame(width: 116)
                    .accessibilityIdentifier("dialogCancel")
                Button(action: onConfirm) {
                    HStack(spacing: 8) {
                        if let confirmIcon {
                            Image(systemName: confirmIcon)
                                .font(.system(size: 16, weight: .semibold))
                        }
                        Text(confirmLabel)
                    }
                }
                .buttonStyle(ConfirmButtonStyle(destructive: destructive))
                .accessibilityLabel(confirmLabel)
                .accessibilityIdentifier("dialogConfirm")
            }
            .padding(.top, 4)
        }
    }
}

/// The confirming button of a dialog: blue, or red when it deletes.
struct ConfirmButtonStyle: ButtonStyle {
    var destructive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        let normal: Color = destructive ? Palette.danger : Palette.blue
        let pressed: Color = destructive ? Color(hex: 0x991B1B) : Palette.blueDark
        return configuration.label
            .font(Typo.font(16, .bold))
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(configuration.isPressed ? pressed : normal, in: shape)
            .contentShape(shape)
    }
}

struct ConfirmDialog: View {
    let title: String
    let text: String
    let confirmLabel: String
    let onConfirm: () -> Void
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        DialogFrame(title: title, confirmLabel: confirmLabel, destructive: confirmLabel == "Delete", onConfirm: {
            overlays.dialog = nil
            onConfirm()
        }) {
            Text(text)
                .font(Typo.body)
                .foregroundStyle(Palette.ink2)
                .frame(maxWidth: .infinity, alignment: .leading)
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
            LabeledField(label: "Name", text: $name, id: "renameField")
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

/// The switch of the design: 52 x 32, blue when on. A button, so a locked one can lead to the paywall.
struct SwitchButton: View {
    let label: String
    let on: Bool
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(on ? Palette.blue : Palette.muted)
                .frame(width: 52, height: 32)
                .overlay(alignment: on ? .trailing : .leading) {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 26, height: 26)
                        .padding(3)
                }
                .frame(width: 52, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(on ? "on" : "off")
        .accessibilityIdentifier(id)
    }
}

/// Export options. Watermark and password are premium features:
/// for free users the switches lead to the paywall.
struct ExportPdfDialog: View {
    let fileName: String
    let pageCount: Int
    let onGoPremium: () -> Void
    let onConfirm: (String?, String?) -> Void
    @EnvironmentObject private var overlays: Overlays
    @EnvironmentObject private var prefs: UserPrefs

    @State private var watermarkEnabled = false
    @State private var watermarkText = "CONFIDENTIAL"
    @State private var passwordEnabled = false
    @State private var password = ""

    var body: some View {
        let premium: Bool = prefs.isPremium
        DialogFrame(title: "Export PDF", confirmLabel: "Export & share", confirmIcon: "square.and.arrow.up", onConfirm: confirm) {
            VStack(spacing: 10) {
                VStack(spacing: 0) {
                    optionRow(icon: "doc.text", label: "Text watermark", checked: watermarkEnabled, id: "watermarkCheck") {
                        watermarkEnabled.toggle()
                    }
                    if watermarkEnabled && premium {
                        LabeledField(placeholder: "Watermark text", text: $watermarkText, id: "watermarkField", spaced: true)
                            .padding(.bottom, 14)
                    }
                }
                .padding(.horizontal, 14)
                .cardSurface(radius: 18)
                VStack(spacing: 0) {
                    optionRow(icon: "lock", label: "Password", checked: passwordEnabled, id: "passwordCheck") {
                        passwordEnabled.toggle()
                    }
                    if passwordEnabled && premium {
                        LabeledField(placeholder: "Password", text: $password, id: "passwordField")
                            .padding(.bottom, 14)
                    }
                }
                .padding(.horizontal, 14)
                .cardSurface(radius: 18)
                fileRow
            }
        }
    }

    private func optionRow(icon: String, label: String, checked: Bool, id: String, toggle: @escaping () -> Void) -> some View {
        let premium = prefs.isPremium
        let on = checked && premium
        return HStack(spacing: 12) {
            IconTile(systemName: icon, side: 36, radius: 12, iconSize: 17)
            HStack(spacing: 8) {
                Text(label)
                    .font(Typo.rowTitle)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                // The PRO chip is on both plans; for a free user it stands for the lock.
                ProChip()
                    .accessibilityIdentifier(premium ? "\(id)Pro" : "\(id)Lock")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SwitchButton(label: label, on: on, id: id) {
                if premium {
                    withAnimation(.easeInOut(duration: 0.15)) { toggle() }
                } else {
                    goPremium()
                }
            }
        }
        .frame(minHeight: 60)
    }

    /// What will be shared: the file's name and its number of pages.
    private var fileRow: some View {
        HStack(spacing: 12) {
            IconTile(systemName: "doc", side: 36, radius: 12, iconSize: 17)
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName)
                    .font(Typo.rowTitle)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .accessibilityIdentifier("exportFileName")
                Text(ScanFormat.pagesText(pageCount))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: 64)
        .cardSurface(radius: 18)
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
