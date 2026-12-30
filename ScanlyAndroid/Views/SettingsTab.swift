import SwiftUI

@MainActor
struct SettingsTab: View {
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var billing: BillingManager
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Text("Settings")
                    .font(Typo.screenTitle)
                    .tracking(-0.5)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("settingsTitle")
                if LaunchSetup.allFree {
                    brandCard
                }
                if !LaunchSetup.allFree {
                planCard
                VStack(spacing: 0) {
                    SettingsRow(icon: "arrow.counterclockwise", title: "Restore purchases", id: "settings-restore") {
                        overlays.showToast("Checking purchases…")
                        Task { await billing.restorePurchases(sync: true) }
                    }
                    rule
                    SettingsRow(icon: "creditcard", title: "Manage subscription", id: "settings-manage") {
                        overlays.openURL(AppLinks.manageSubscriptions)
                    }
                }
                .cardSurface(radius: 18)
                }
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
                    SettingsRow(icon: "info.circle", title: "About Scanly", value: "Version 1.0.0",
                                arrow: false, id: "settings-about") {}
                }
                .cardSurface(radius: 18)
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 8)
            .padding(.bottom, Metrics.barClearance)
        }
    }

    private var rule: some View {
        Palette.hairline
            .frame(height: 1)
            .accessibilityHidden(true)
    }

    /// The free app's card: the mark, the name and what is included.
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
        .background(Palette.blueTint, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("brandCard")
    }

    /// The dark Premium card: what Premium unlocks, and "Upgrade" until it is bought.
    private var planCard: some View {
        let premium: Bool = prefs.isPremium
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: premium ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.gold)
                        .accessibilityHidden(true)
                    Text("Scanly Premium")
                        .font(Typo.heading)
                        .foregroundStyle(Color.white)
                        .accessibilityIdentifier("planName")
                }
                Text(premium ? "Active. Signature, watermark and PDF password are unlocked."
                             : "Signature, watermark and PDF password")
                    .font(Typo.meta)
                    .foregroundStyle(Palette.line)
                    .multilineTextAlignment(.leading)
                    .accessibilityIdentifier("planStatus")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if !premium {
                Button {
                    router.push(.paywall)
                } label: {
                    Text("Upgrade")
                        .font(Typo.font(14, .bold))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 44)
                        .background(Palette.gold, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Upgrade to Premium")
                .accessibilityIdentifier("upgradeButton")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: 96)
        .background(Palette.ink, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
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
                IconTile(systemName: icon, side: 32, radius: 10, iconSize: 15)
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
