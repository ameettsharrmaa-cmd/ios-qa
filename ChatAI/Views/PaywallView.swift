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
        PlanInfo(id: "chatai_pro_weekly", title: "Weekly", price: "$4.99", period: "per week",
                 trial: "3-day free trial", badge: nil),
        PlanInfo(id: "chatai_pro_monthly", title: "Monthly", price: "$9.99", period: "per month",
                 trial: nil, badge: nil),
        PlanInfo(id: "chatai_pro_yearly", title: "Yearly", price: "$29.99", period: "per year",
                 trial: nil, badge: "BEST VALUE"),
        PlanInfo(id: "chatai_lifetime", title: "Lifetime", price: "$49.99", period: "one-time",
                 trial: nil, badge: nil),
    ]

    static var useSamples: Bool { ProcessInfo.processInfo.arguments.contains("-mockPlans") }
}

@MainActor
struct PaywallView: View {
    @EnvironmentObject var store: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?
    /// Why the paywall appeared (daily limit, Pro assistant...). Nil from the crown button.
    let reason: String?

    init(reason: String? = nil) {
        self.reason = reason
    }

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
                KitPaywallHeader(systemName: "bubble.left.and.bubble.right.fill", title: "Chat AI Pro",
                                 subtitle: "Unlimited private AI, right on your iPhone.")
                KitSheet {
                    reasonBox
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

    @ViewBuilder private var reasonBox: some View {
        if let reason {
            Text(reason)
                .font(.callout)
                .multilineTextAlignment(.center)
                .padding(14)
                .frame(maxWidth: .infinity)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .accessibilityIdentifier("paywallReason")
        }
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 10) {
            Feature(icon: "infinity", text: "Unlimited messages every day")
            Feature(icon: "square.grid.2x2.fill", text: "All 8 assistants: Translate, Study Helper and more")
            Feature(icon: "doc.text.magnifyingglass", text: "Ask about documents, PDFs and pasted text")
            Feature(icon: "text.viewfinder", text: "Ask about text in photos")
            Feature(icon: "mic.fill", text: "Voice input and read-aloud replies")
            Feature(icon: "lock.shield.fill", text: "Private: runs on your iPhone and works offline")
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
            // Not lazy, so every plan is there for VoiceOver even while it is below the fold.
            VStack(spacing: 16) {
                ForEach(Array(stride(from: 0, to: plans.count, by: 2)), id: \.self) { index in
                    HStack(spacing: 12) {
                        planButton(plans[index])
                        if index + 1 < plans.count { planButton(plans[index + 1]) }
                    }
                }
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

private struct Feature: View {
    let icon: String
    let text: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 34)
            Text(text).font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
        }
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
