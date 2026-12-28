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

    /// Every subscription starts with 3 free days (set as the introductory offer in App Store Connect).
    static let samples = [
        PlanInfo(id: "pdfeditor_pro_weekly", title: "Weekly", price: "$4.99", period: "per week",
                 trial: "3-day free trial", badge: nil),
        PlanInfo(id: "pdfeditor_pro_monthly", title: "Monthly", price: "$9.99", period: "per month",
                 trial: "3-day free trial", badge: nil),
        PlanInfo(id: "pdfeditor_pro_yearly", title: "Yearly", price: "$29.99", period: "per year",
                 trial: "3-day free trial", badge: "BEST VALUE"),
        PlanInfo(id: "pdfeditor_lifetime", title: "Lifetime", price: "$49.99", period: "one-time",
                 trial: nil, badge: nil),
    ]

    static var useSamples: Bool { ProcessInfo.processInfo.arguments.contains("-mockPlans") }
}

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
                KitPaywallHeader(systemName: "signature", title: "LucyPDF Pro",
                                 subtitle: "Sign, fill and reshape any PDF right on your iPhone.")
                    .overlay(alignment: .topTrailing) { closeButton }
                KitSheet {
                    features
                    planGrid
                    legal
                }
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) { purchaseBar }
        .accessibilityIdentifier("paywall")
        .storeMessage($store.message)
        .onAppear { selectDefault() }
        .onChange(of: store.products) { _, _ in selectDefault() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: { KitHeroIcon(systemName: "xmark") }
            .buttonStyle(.plain)
            .padding(14)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("paywallClose")
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 11) {
            KitFeature(text: "Draw your signature once, place it on any page")
            KitFeature(text: "Fill in PDF forms, add text boxes, shapes and notes")
            KitFeature(text: "Add, delete, rotate and reorder pages")
            KitFeature(text: "Merge, split, extract and compress PDFs")
            KitFeature(text: "Password-protect PDFs and add watermarks")
            KitFeature(text: "Unlimited PDFs, exports without the footer")
            KitFeature(text: "Private — your PDFs never leave your iPhone")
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
            VStack(spacing: 16) {
                ForEach(Array(stride(from: 0, to: plans.count, by: 2)), id: \.self) { i in
                    planRow(i)
                }
            }
        }
    }

    private func planRow(_ i: Int) -> some View {
        HStack(alignment: .top, spacing: 12) {
            planButton(plans[i])
            if i + 1 < plans.count { planButton(plans[i + 1]) }
        }
    }

    private func planButton(_ plan: PlanInfo) -> some View {
        Button { selectedID = plan.id } label: {
            KitPlanCard(title: plan.title, price: plan.price, period: plan.period, trial: plan.trial,
                        badge: plan.badge, selected: selectedID == plan.id)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("plan-\(plan.id)")
    }

    private var purchaseBar: some View {
        VStack(spacing: 8) {
            Button {
                guard let product = selected?.product else { return }
                Task { if await store.purchase(product) { dismiss() } }
            } label: {
                if store.purchasing { ProgressView().tint(.white) } else { Text(ctaTitle) }
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(selected == nil || store.purchasing)
            .accessibilityIdentifier("paywallCTA")

            if let trial = selected?.trial {
                Text("\(trial), then \(selected?.price ?? "") \(selected?.period ?? ""). Cancel anytime.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(Kit.page)
    }

    private var legal: some View {
        VStack(spacing: 6) {
            Text("Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Button("Restore") { Task { let answer = await store.restore(); if store.isPro { dismiss() } else { store.message = answer } } }
                    .frame(minHeight: 44)
                Link("Terms of Use", destination: AppLinks.terms).frame(minHeight: 44)
                Link("Privacy Policy", destination: AppLinks.privacy).frame(minHeight: 44)
            }
            .font(.footnote)
            .tint(Kit.blue)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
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
