import SwiftUI

@MainActor
struct SettingsTab: View {
    @EnvironmentObject private var overlays: Overlays
    @State private var showPrinterHelp = false

    var body: some View {
        VStack(spacing: 0) {
        TabTitle(title: "Settings", titleId: "settingsTitle")
            .padding(.horizontal, Metrics.side)
            .padding(.top, 8)
            .padding(.bottom, 18)
            .blueTop()
        ScrollView {
            VStack(spacing: 12) {
                brandCard
                VStack(spacing: 0) {
                    SettingsRow(icon: "printer", title: "Printer help", id: "settings-printer") {
                        showPrinterHelp = true
                    }
                }
                .cardSurface()
                VStack(spacing: 0) {
                    SettingsRow(icon: "shield", title: "Privacy Policy", id: "settings-privacy") {
                        overlays.openURL(AppLinks.privacy.absoluteString)
                    }
                    rule
                    SettingsRow(icon: "doc.text", title: "Terms of Use", id: "settings-terms") {
                        overlays.openURL(AppLinks.terms.absoluteString)
                    }
                    rule
                    // Shows its text only: a tap changes nothing, so it has no arrow.
                    SettingsRow(icon: "info.circle", title: "About Scanner App", value: "Version 1.0.0",
                                arrow: false, id: "settings-about") {}
                }
                .cardSurface()
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 16)
            .padding(.bottom, Metrics.barClearance)
        }
        }
        .sheet(isPresented: $showPrinterHelp) { PrinterHelpSheet() }
    }

    private var rule: some View {
        Palette.hairline
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// The app's card: the mark, the name and what is included.
    private var brandCard: some View {
        HStack(spacing: 14) {
            BrandMark(side: 56)
            VStack(alignment: .leading, spacing: 3) {
                BrandName(font: Typo.heading)
                Text("All tools are free")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.blueDark)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(Palette.blue)
                .accessibilityHidden(true)
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: Metrics.corner))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("brandCard")
    }

}

/// A row of a settings group: icon square, name, an optional value and an arrow.
struct SettingsRow: View {
    let icon: String
    let title: String
    var value: String = ""
    var arrow: Bool = true
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                IconTile(systemName: icon, side: 32, iconSize: 15)
                Text(title)
                    .font(Typo.rowLabel)
                    .foregroundStyle(Palette.ink)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !value.isEmpty {
                    Text(value)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
                if arrow {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Palette.ink2)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value.isEmpty ? title : "\(title), \(value)")
        .accessibilityIdentifier(id)
    }
}
