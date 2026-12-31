import SwiftUI

/// The plans. Shown once after the first start, and whenever a Premium feature is used without a plan.
/// Closing it goes back to where the user was, with the work as it was.
@MainActor
struct PaywallView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var store: ProStore
    @EnvironmentObject private var subscription: Subscription
    @State private var chosen: Plan = .yearly

    private let features: [String] = ["paywall_feat_edits", "paywall_feat_convert", "paywall_feat_sign"]

    private var offer: PlanOffer? {
        store.offers.first { $0.plan == chosen } ?? store.offers.last
    }

    var body: some View {
        VStack(spacing: 0) {
            closeRow
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    featureList
                    plans.padding(.top, 22)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
            }
            bottom
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0xEEF3FF).ignoresSafeArea())
        .task { if store.offers.isEmpty { await store.loadPlans() } }
        .onChange(of: subscription.isSubscribed) { _, on in
            // Bought, restored, or approved by a parent meanwhile.
            if on { app.closePaywall() }
        }
        .alert("Purchases", isPresented: messageShown) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.message ?? "")
        }
    }

    private var messageShown: Binding<Bool> {
        Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })
    }

    private var closeRow: some View {
        HStack {
            Spacer()
            Button { app.closePaywall() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Pal.textPrimary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color.white))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("paywallClose")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text("OFC Premium")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(Pal.docxBlue)
                .accessibilityIdentifier("paywallTitle")
            Text(L10n.t("paywall_read_free"))
                .font(.system(size: 14))
                .foregroundStyle(Pal.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(features, id: \.self) { key in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Pal.xlsxGreen)
                    Text(L10n.t(key)).font(.system(size: 15)).foregroundStyle(Pal.textPrimary)
                }
            }
        }
    }

    @ViewBuilder private var plans: some View {
        if store.offers.isEmpty {
            VStack(spacing: 12) {
                if store.loading {
                    ProgressView()
                } else {
                    Text(L10n.t("paywall_no_plans"))
                        .font(.system(size: 14))
                        .foregroundStyle(Pal.textSecondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("paywallNoPlans")
                    OutlineButton(title: L10n.t("paywall_try_again"), id: "paywallRetry") { Task { await store.loadPlans() } }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 24)
        } else {
            VStack(spacing: 12) {
                ForEach(store.offers) { card($0) }
            }
        }
    }

    private func card(_ item: PlanOffer) -> some View {
        let on = item.plan == offer?.plan
        return Button { chosen = item.plan } label: {
            HStack(spacing: 12) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 20))
                    .foregroundStyle(on ? Pal.docxBlue : Pal.textSecondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.t("plan_" + item.plan.rawValue)).font(.system(size: 15, weight: .medium)).foregroundStyle(Pal.textPrimary)
                    Text(L10n.t(item.trial ? "plan_trial_first" : item.plan.renews ? "plan_renews" : "plan_once"))
                        .font(.system(size: 12))
                        .foregroundStyle(Pal.textSecondary)
                }
                Spacer(minLength: 4)
                Text(PaywallText.price(item)).font(.system(size: 17, weight: .bold)).foregroundStyle(Pal.textPrimary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(on ? Pal.docxBlue : Pal.borderGray, lineWidth: on ? 2 : 1))
            .overlay(alignment: .topTrailing) { if item.plan == .yearly { badge } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("plan-\(item.plan.rawValue)")
    }

    @ViewBuilder private var badge: some View {
        if let percent = ProStore.yearlySaving(store.offers) {
            Text(L10n.t("plan_save").replacingOccurrences(of: "%@", with: "\(percent)%"))
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .background(Capsule().fill(Pal.xlsxGreen))
                .offset(x: -12, y: -9)
        }
    }

    private var bottom: some View {
        VStack(spacing: 8) {
            if let offer {
                Button { Task { await store.purchase(offer.plan) } } label: {
                    ZStack {
                        Text(PaywallText.button(offer)).opacity(store.purchasing ? 0 : 1)
                        if store.purchasing { ProgressView().tint(.white) }
                    }
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 15)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Pal.docxBlue))
                }
                .buttonStyle(.plain)
                .disabled(store.purchasing)
                .accessibilityIdentifier("paywallCTA")
                Text(PaywallText.note(offer))
                    .font(.system(size: 12))
                    .foregroundStyle(Pal.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywallNote")
            }
            HStack(spacing: 18) {
                Button(L10n.t("paywall_restore")) { Task { await store.restore() } }
                    .frame(minHeight: 40)
                    .accessibilityIdentifier("paywallRestore")
                Link("Terms of Use", destination: AppLinks.terms).frame(minHeight: 40)
                Link("Privacy Policy", destination: AppLinks.privacy).frame(minHeight: 40)
            }
            .font(.system(size: 12))
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .background(Color(hex: 0xEEF3FF))
    }
}

/// The words around a price. What is charged, and when, is always said.
enum PaywallText {
    /// "$19.99 / year"; the pass is only its price.
    static func price(_ offer: PlanOffer) -> String {
        offer.plan.renews ? "\(offer.price) \(L10n.t("per_" + offer.plan.rawValue))" : offer.price
    }

    static func button(_ offer: PlanOffer) -> String {
        if !offer.plan.renews { return L10n.t("paywall_buy_pass") }
        return L10n.t(offer.trial ? "paywall_start_trial" : "paywall_subscribe")
    }

    static func note(_ offer: PlanOffer) -> String {
        let key = !offer.plan.renews ? "paywall_note_pass" : offer.trial ? "paywall_note_trial" : "paywall_note_sub"
        return L10n.t(key).replacingOccurrences(of: "%@", with: price(offer))
    }
}
