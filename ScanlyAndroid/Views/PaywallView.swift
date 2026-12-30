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

    /// The three App Store subscriptions. The price is the store's once it has answered;
    /// until then (and in a test run) the price the plan is set up with.
    private let plans = [
        PlanSpec(productId: BillingManager.monthly, title: "Monthly", fallbackPrice: "₹99", period: "Billed every month", badge: nil),
        PlanSpec(productId: BillingManager.quarterly, title: "Quarterly", fallbackPrice: "₹269", period: "Billed every 3 months", badge: "Popular"),
        PlanSpec(productId: BillingManager.yearly, title: "Yearly", fallbackPrice: "₹599", period: "Billed every year", badge: "Best value"),
    ]

    private let premiumFeatures = [
        "Signature on any page",
        "Text watermark",
        "PDF password",
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                IconButton(systemName: "xmark", label: "Close paywall", id: "paywallClose", size: 20, weight: .semibold, action: onDismiss)
                    .padding(.leading, -8)
                header
                    .padding(.top, 8)
                featureList
                    .padding(.top, 16)
                planList
                    .padding(.top, 16)
                actions
                legal
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.page.ignoresSafeArea())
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
        HStack(spacing: 14) {
            Image(systemName: "star.fill")
                .font(.system(size: 26))
                .foregroundStyle(Palette.gold)
                .frame(width: 56, height: 56)
                .background(Palette.ink, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Scanly Premium")
                    .font(Typo.screenTitle)
                    .tracking(-0.5)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("paywallTitle")
                Text("Unlock every tool")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.ink2)
            }
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(premiumFeatures, id: \.self) { feature in
                HStack(spacing: 12) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Palette.blueDark)
                        .frame(width: 24, height: 24)
                        .background(Palette.blueLight, in: Circle())
                        .accessibilityHidden(true)
                    Text(feature)
                        .font(Typo.rowLabel)
                        .foregroundStyle(Palette.ink)
                        .multilineTextAlignment(.leading)
                }
                .frame(minHeight: 32)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var planList: some View {
        VStack(spacing: 10) {
            ForEach(plans) { plan in
                planCard(plan)
            }
        }
    }

    private func planCard(_ plan: PlanSpec) -> some View {
        let selected: Bool = selectedPlan == plan.productId
        let price: String = billing.displayPrice(plan.productId) ?? plan.fallbackPrice
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        var spoken: String = plan.title
        if let badge = plan.badge { spoken += ", \(badge)" }
        spoken += ", \(price), \(plan.period)"
        return Button {
            selectedPlan = plan.productId
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .strokeBorder(selected ? Palette.blue : Palette.muted, lineWidth: 2)
                    Circle()
                        .fill(selected ? Palette.blue : Color.clear)
                        .frame(width: 10, height: 10)
                }
                .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(plan.title)
                            .font(Typo.heading)
                            .foregroundStyle(Palette.ink)
                        if let badge = plan.badge {
                            Text(badge)
                                .font(Typo.chip)
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Palette.blueDark, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                    Text(plan.period)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(price)
                    .font(Typo.buttonLarge)
                    .foregroundStyle(Palette.ink)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(selected ? Palette.blueTint : Palette.page, in: shape)
            .overlay(shape.strokeBorder(selected ? Palette.blue : Palette.line, lineWidth: 2))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(spoken)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("plan-\(plan.productId)")
    }

    private var actions: some View {
        VStack(spacing: 0) {
            Button("Subscribe") { subscribe() }
                .buttonStyle(PrimaryButtonStyle(height: 56, radius: 18))
                .disabled(billing.purchasing)
                .padding(.top, 18)
                .accessibilityIdentifier("paywallSubscribe")
            Button("Continue with free version", action: onDismiss)
                .buttonStyle(QuietButtonStyle())
                .padding(.top, 4)
                .accessibilityIdentifier("paywallContinueFree")
        }
        .frame(maxWidth: .infinity)
    }

    /// Required by the App Store on a subscription screen.
    private var legal: some View {
        VStack(spacing: 4) {
            Text("Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(Typo.small)
                .foregroundStyle(Palette.ink2)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("paywallRenewText")
            HStack(spacing: 0) {
                Button("Restore purchases") { restore() }
                    .accessibilityIdentifier("paywallRestore")
                Spacer(minLength: 4)
                Button("Terms of Use") { overlays.openURL(AppLinks.terms.absoluteString) }
                    .accessibilityIdentifier("paywallTerms")
                Spacer(minLength: 4)
                Button("Privacy Policy") { overlays.openURL(AppLinks.privacy.absoluteString) }
                    .accessibilityIdentifier("paywallPrivacy")
            }
            .buttonStyle(QuietButtonStyle(color: Palette.blueDark, font: Typo.barLabel))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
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
