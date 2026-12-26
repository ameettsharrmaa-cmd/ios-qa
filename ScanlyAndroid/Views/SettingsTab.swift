import SwiftUI

@MainActor
struct SettingsTab: View {
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var billing: BillingManager
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                planCard
                ToolCard(icon: "arrow.clockwise", title: "Restore purchases",
                         subtitle: "Re-check your App Store subscription",
                         id: "settings-restore") {
                    overlays.showToast("Checking purchases…")
                    Task { await billing.restorePurchases(sync: true) }
                }
                ToolCard(icon: "cart.fill", title: "Manage subscription",
                         subtitle: "Opens App Store subscription settings",
                         id: "settings-manage") {
                    overlays.openURL(AppLinks.manageSubscriptions)
                }
                ToolCard(icon: "info.circle.fill", title: "About Scanly",
                         subtitle: "Version 1.0.0 · Analytics are logged locally only (device log)",
                         id: "settings-about") {}
            }
            .padding(12)
        }
    }

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Image(systemName: "star.fill")
                    .font(.system(size: 22))
                    .foregroundStyle(Palette.brandBlue)
                    .frame(width: 28, height: 28)
                    .padding(.trailing, 12)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(prefs.isPremium ? "Scanly Premium" : "Free plan")
                        .font(Typo.titleMedium)
                        .foregroundStyle(Palette.onSurface)
                        .accessibilityIdentifier("planName")
                    Text(prefs.isPremium ? "Signature, watermark and PDF password are unlocked."
                                         : "Unlock signature, watermark and PDF password.")
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Spacer(minLength: 0)
            }
            if !prefs.isPremium {
                Button("Upgrade to Premium") { router.push(.paywall) }
                    .buttonStyle(WideFilledButtonStyle())
                    .padding(.top, 12)
                    .accessibilityIdentifier("upgradeButton")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .cardSurface()
    }
}
