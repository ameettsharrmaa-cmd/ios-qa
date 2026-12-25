import SwiftUI
import StoreKit

/// What a plan row shows. Built from a StoreKit `Product`, or from sample data
/// when the app is launched with `-mockPlans` (simulator QA before App Store products exist).
struct PlanInfo: Identifiable, Equatable {
    let id: String
    let title: String
    let price: String
    let period: String
    let trial: String?
    let badge: String?
    let product: Product?

    static func == (a: PlanInfo, b: PlanInfo) -> Bool { a.id == b.id }

    init(product: Product, trialUsed: Bool = false) {
        id = product.id
        title = product.displayName
        price = product.displayPrice
        if let period = product.subscription?.subscriptionPeriod {
            switch period.unit {
            case .day: self.period = period.value == 7 ? "per week" : "per \(period.value) days"
            case .week: self.period = "per week"
            case .month: self.period = "per month"
            case .year: self.period = "per year"
            @unknown default: self.period = ""
            }
        } else {
            self.period = "one-time"
        }
        if !trialUsed, let offer = product.subscription?.introductoryOffer, offer.paymentMode == .freeTrial {
            let p = offer.period
            let unit = p.unit == .day ? "day" : p.unit == .week ? "week" : p.unit == .month ? "month" : "year"
            trial = "\(p.value)-\(unit) free trial"
        } else {
            trial = nil
        }
        badge = product.subscription?.subscriptionPeriod.unit == .year ? "BEST VALUE" : nil
        self.product = product
    }

    init(id: String, title: String, price: String, period: String, trial: String?, badge: String?) {
        self.id = id; self.title = title; self.price = price; self.period = period
        self.trial = trial; self.badge = badge; self.product = nil
    }

    static let samples = [
        PlanInfo(id: "flowai_pro_weekly", title: "Weekly", price: "$4.99", period: "per week",
                 trial: "3-day free trial", badge: nil),
        PlanInfo(id: "flowai_pro_monthly", title: "Monthly", price: "$9.99", period: "per month",
                 trial: nil, badge: nil),
        PlanInfo(id: "flowai_pro_yearly", title: "Yearly", price: "$39.99", period: "per year",
                 trial: nil, badge: "BEST VALUE"),
        PlanInfo(id: "flowai_lifetime", title: "Lifetime", price: "$79.99", period: "one-time",
                 trial: nil, badge: nil),
    ]

    static var useSamples: Bool { ProcessInfo.processInfo.arguments.contains("-mockPlans") }
}

@MainActor
struct PaywallView: View {
    @EnvironmentObject var store: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?

    private var plans: [PlanInfo] {
        if !store.products.isEmpty { return store.products.map { PlanInfo(product: $0, trialUsed: store.trialUsed.contains($0.id)) } }
        return PlanInfo.useSamples ? PlanInfo.samples : []
    }

    private var selected: PlanInfo? { plans.first { $0.id == selectedID } }

    private var ctaTitle: String {
        guard let selected else { return "Continue" }
        return selected.trial != nil ? "Start Free Trial" : "Continue"
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitPaywallHeader(systemName: "waveform", title: "SayNeat Pro",
                                 subtitle: "Speak freely. Get polished text for everything you write.")
                KitSheet {
                    styleRow
                    features
                    planGrid
                    buyButton
                    smallPrint
                }
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .accessibilityIdentifier("paywall")
        .storeMessage($store.message)
        .overlay(alignment: .topTrailing) { closeButton }
        .onAppear { selectDefault() }
        .onChange(of: store.products) { _, _ in selectDefault() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.black.opacity(0.3), in: Circle()) // stays visible over the white sheet
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
        .accessibilityIdentifier("paywallClose")
        .padding(16)
    }

    /// Pictures of the five Pro styles.
    private var styleRow: some View {
        HStack(spacing: 8) {
            ForEach(FlowStyle.allCases.filter { $0.isPro }) { style in
                StyleArt(style: style, ink: Kit.blue)
                    .scaleEffect(0.8)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Kit.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitFeature(text: "Unlimited polished words, every week")
            KitFeature(text: "All styles: Formal, Casual, Email, Bullets and Message")
            KitFeature(text: "Personal dictionary for names and jargon")
            KitFeature(text: "Your full dictation history in the SayNeat Keyboard")
            KitFeature(text: "Private: processed on your iPhone")
        }
        .padding(.horizontal, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder private var planGrid: some View {
        if plans.isEmpty {
            VStack(spacing: 8) {
                if store.loadFailed {
                    Text("Plans are unavailable right now. Please check your connection and try again.")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try Again") { Task { await store.load() } }
                        .frame(minHeight: 44)
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                ForEach(plans) { planButton($0) }
            }
        }
    }

    private func planButton(_ plan: PlanInfo) -> some View {
        Button { selectedID = plan.id } label: {
            KitPlanCard(title: plan.title, price: plan.price, period: plan.period,
                        trial: plan.trial, badge: plan.badge, selected: selectedID == plan.id)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plan-\(plan.id)")
    }

    private var buyButton: some View {
        Button {
            guard let product = selected?.product else { return }
            Task { if await store.purchase(product) { dismiss() } }
        } label: {
            if store.purchasing { ProgressView().tint(.white) } else { Text(ctaTitle) }
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(selected == nil || store.purchasing)
        .accessibilityIdentifier("paywallCTA")
        .padding(.top, 4)
    }

    private var smallPrint: some View {
        VStack(spacing: 10) {
            if let plan = selected, let trial = plan.trial {
                Text("\(trial), then \(plan.price) \(plan.period). Cancel anytime.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text("Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(.caption2)
                .foregroundStyle(.secondary)
            HStack(spacing: 16) {
                Button("Restore") { Task { await store.restore(); if store.isPro { dismiss() } else { store.message = ProStore.restoreResult(isPro: false) } } }
                    .frame(minHeight: 44)
                Link("Terms of Use", destination: AppLinks.terms).frame(minHeight: 44)
                Link("Privacy Policy", destination: AppLinks.privacy).frame(minHeight: 44)
            }
            .font(.footnote)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.bottom, 20)
    }

    /// Pre-select the plan with a free trial, else the yearly plan.
    private func selectDefault() {
        guard selectedID == nil else { return }
        selectedID = (plans.first { $0.trial != nil } ?? plans.first { $0.badge != nil } ?? plans.first)?.id
    }
}

extension View {
    /// Shows a message about a purchase until it is dismissed.
    func storeMessage(_ message: Binding<String?>) -> some View {
        alert("Purchases", isPresented: Binding(get: { message.wrappedValue != nil }, set: { if !$0 { message.wrappedValue = nil } }),
              presenting: message.wrappedValue) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }
}
