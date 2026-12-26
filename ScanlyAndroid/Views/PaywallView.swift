import SwiftUI

private struct PlanSpec: Identifiable {
    let productId: String
    let title: String
    let fallbackPrice: String
    let period: String
    let badge: String?

    var id: String { productId }
}

@MainActor
struct PaywallView: View {
    let onDismiss: () -> Void
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var billing: BillingManager
    @EnvironmentObject private var overlays: Overlays
    @State private var selectedPlan = BillingManager.yearly

    private let plans = [
        PlanSpec(productId: BillingManager.monthly, title: "Monthly", fallbackPrice: "₹99", period: "per month", badge: nil),
        PlanSpec(productId: BillingManager.quarterly, title: "Quarterly", fallbackPrice: "₹269", period: "every 3 months", badge: "Popular"),
        PlanSpec(productId: BillingManager.yearly, title: "Yearly", fallbackPrice: "₹599", period: "per year", badge: "Best value"),
    ]

    private let premiumFeatures = [
        "Draw and place your signature on pages",
        "Tiled text watermark on exported PDFs",
        "Password-protect PDFs",
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    IconButton(systemName: "xmark", label: "Close paywall", tint: Palette.onSurface, id: "paywallClose", action: onDismiss)
                    Spacer()
                }
                .padding(8)
                VStack(spacing: 0) {
                    header
                    featureList
                    planList
                    actions
                    legal
                }
                .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface.ignoresSafeArea())
        .onAppear {
            Analytics.log("paywall_view")
            if prefs.isPremium { onDismiss() }
        }
        .onChange(of: prefs.isPremium) { _, premium in
            if premium { onDismiss() }
        }
        .task { await billing.connect() }
    }

    private var header: some View {
        VStack(spacing: 8) {
            Image(systemName: "star.fill")
                .font(.system(size: 46))
                .foregroundStyle(Palette.brandBlue)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            Text("Scanly Premium")
                .font(Typo.headlineMedium)
                .foregroundStyle(Palette.onSurface)
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(premiumFeatures, id: \.self) { feature in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.brandBlue)
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(feature)
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Palette.onSurface)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 16)
    }

    private var planList: some View {
        VStack(spacing: 8) {
            ForEach(plans) { plan in
                planCard(plan)
            }
        }
    }

    private func planCard(_ plan: PlanSpec) -> some View {
        let selected: Bool = selectedPlan == plan.productId
        let price: String = billing.displayPrice(plan.productId) ?? plan.fallbackPrice
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button {
            selectedPlan = plan.productId
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.title)
                        .font(Typo.titleMedium)
                        .foregroundStyle(Palette.onSurface)
                    if let badge = plan.badge {
                        Text(badge)
                            .font(Typo.labelSmall)
                            .foregroundStyle(Palette.brandBlue)
                    }
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(price)
                        .font(Typo.titleMedium)
                        .foregroundStyle(Palette.onSurface)
                    Text(plan.period)
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity)
            .background(selected ? Palette.primaryContainer : Palette.surfaceVariant, in: shape)
            .overlay(shape.stroke(selected ? Palette.brandBlue : Color.clear, lineWidth: 2))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier("plan-\(plan.productId)")
    }

    private var actions: some View {
        VStack(spacing: 4) {
            Button("Subscribe") { subscribe() }
                .buttonStyle(WideFilledButtonStyle())
                .disabled(billing.purchasing)
                .padding(.top, 16)
                .accessibilityIdentifier("paywallSubscribe")
            Button("Continue with free version", action: onDismiss)
                .buttonStyle(PlainTextButtonStyle())
                .padding(.top, 4)
                .accessibilityIdentifier("paywallContinueFree")
        }
    }

    /// Required by the App Store on a subscription screen; the Android screen has none of this.
    private var legal: some View {
        VStack(spacing: 6) {
            Text("Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(.system(size: 11))
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("paywallRenewText")
            HStack(spacing: 16) {
                Button("Restore purchases") { restore() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("paywallRestore")
                Button("Terms of Use") { overlays.openURL(AppLinks.terms.absoluteString) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("paywallTerms")
                Button("Privacy Policy") { overlays.openURL(AppLinks.privacy.absoluteString) }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("paywallPrivacy")
            }
            .font(.system(size: 13))
            .foregroundStyle(Palette.brandBlue)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 24)
    }

    private func subscribe() {
        guard let product = billing.product(selectedPlan) else {
            overlays.showToast("Billing is not available right now. Please try again later.")
            return
        }
        Task { _ = await billing.purchase(product) }
    }

    private func restore() {
        overlays.showToast("Checking purchases…")
        Task { await billing.restorePurchases(sync: true) }
    }
}
