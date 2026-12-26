import SwiftUI
import StoreKit

/// What a plan card shows. Built from a StoreKit `Product`, or from sample data
/// when the app is launched with `-mockPlans` (simulator QA before the products exist).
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
        price = product.displayPrice
        // Short names on the cards; the store names are long ("Manifest Aloud Pro Weekly").
        if let period = product.subscription?.subscriptionPeriod {
            switch period.unit {
            case .day:
                self.period = period.value == 7 ? "per week" : "per \(period.value) days"
                title = period.value == 7 ? "Weekly" : product.displayName
            case .week:
                self.period = "per week"
                title = "Weekly"
            case .month:
                self.period = "per month"
                title = "Monthly"
            case .year:
                self.period = "per year"
                title = "Yearly"
            @unknown default:
                self.period = ""
                title = product.displayName
            }
        } else {
            self.period = "one-time"
            title = "Lifetime"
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
        PlanInfo(id: "manifestaloud_pro_weekly", title: "Weekly", price: "$4.99", period: "per week",
                 trial: "3-day free trial", badge: nil),
        PlanInfo(id: "manifestaloud_pro_monthly", title: "Monthly", price: "$9.99", period: "per month",
                 trial: nil, badge: nil),
        PlanInfo(id: "manifestaloud_pro_yearly", title: "Yearly", price: "$29.99", period: "per year",
                 trial: nil, badge: "BEST VALUE"),
        PlanInfo(id: "manifestaloud_lifetime", title: "Lifetime", price: "$49.99", period: "one-time",
                 trial: nil, badge: nil),
    ]

    static var useSamples: Bool { ProcessInfo.processInfo.arguments.contains("-mockPlans") }
}

/// Small "PRO" mark next to a locked feature.
struct ProTag: View {
    var body: some View {
        Text("PRO")
            .font(Typo.font(10, .bold))
            .foregroundStyle(Palette.onPrimaryContainer)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Palette.primaryContainer, in: Capsule())
            .accessibilityLabel("Pro")
    }
}

@MainActor
struct PaywallView: View {
    @EnvironmentObject private var store: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var selectedID: String?

    private var plans: [PlanInfo] {
        // The tests always see the same sample plans, also when the store answers.
        if PlanInfo.useSamples { return PlanInfo.samples }
        if !store.products.isEmpty {
            return store.products.map { PlanInfo(product: $0, trialUsed: store.trialUsed.contains($0.id)) }
        }
        return []
    }

    private var selected: PlanInfo? { plans.first { $0.id == selectedID } }

    /// Plans in pairs for the two-column grid.
    private var planRows: [[PlanInfo]] {
        stride(from: 0, to: plans.count, by: 2).map { Array(plans[$0..<min($0 + 2, plans.count)]) }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    IconButton(symbol: "xmark", label: "Close", id: "paywallClose", size: 18) { dismiss() }
                }
                IconAvatar(symbol: "waveform", diameter: 72, iconSize: 30,
                           background: Palette.primaryContainer, foreground: Palette.onPrimaryContainer)
                Text("Manifest Aloud Pro")
                    .font(Typo.font(28, .bold))
                    .foregroundStyle(Palette.onSurface)
                    .padding(.top, 16)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("paywallTitle")
                Text("Your own voice, without limits.")
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.top, 4)
                features
                    .padding(.top, 24)
                if plans.isEmpty { loading }
                planGrid
                    .padding(.top, 20)
                cta
                    .padding(.top, 20)
                legal
                    .padding(.top, 16)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .background(Color.white.ignoresSafeArea())
        .tint(Palette.primary)
        .alert("Purchases", isPresented: messageShown, presenting: store.message) { _ in
            Button("OK", role: .cancel) {}
        } message: { text in
            Text(text)
        }
        .onAppear { selectDefault() }
        .onChange(of: store.products) { _, _ in selectDefault() }
    }

    private var messageShown: Binding<Bool> {
        Binding(get: { store.message != nil }, set: { if !$0 { store.message = nil } })
    }

    private var features: some View {
        VStack(alignment: .leading, spacing: 12) {
            feature("mic.fill", "Unlimited voice recordings")
            feature("repeat", "Loop an affirmation seamlessly")
            feature("moon", "Sleep timer for bedtime listening")
            feature("mic", "Dictate: speak and get text")
            feature("lock", "Private: everything stays on your iPhone")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func feature(_ icon: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            IconAvatar(symbol: icon, diameter: 36, iconSize: 16)
            Text(text)
                .font(Typo.font(15, .medium))
                .foregroundStyle(Palette.onSurface)
            Spacer(minLength: 0)
        }
    }

    private var loading: some View {
        VStack(spacing: 8) {
            if store.loadFailed {
                Text("Plans are unavailable right now. Please check your connection and try again.")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .multilineTextAlignment(.center)
                Button("Try Again") { Task { await store.load() } }
                    .buttonStyle(FlatStyle())
                    .accessibilityIdentifier("paywallRetry")
            } else {
                ProgressView().tint(Palette.primary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var planGrid: some View {
        VStack(spacing: 12) {
            ForEach(planRows, id: \.first?.id) { row in
                HStack(spacing: 12) {
                    ForEach(row) { plan in planButton(plan) }
                }
            }
        }
    }

    private func planButton(_ plan: PlanInfo) -> some View {
        let isSelected = selectedID == plan.id
        return Button {
            selectedID = plan.id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(plan.title)
                        .font(Typo.font(15, .semibold))
                        .foregroundStyle(Palette.onSurface)
                    Spacer(minLength: 0)
                    if let badge = plan.badge {
                        Text(badge)
                            .font(Typo.font(9, .bold))
                            .foregroundStyle(Palette.onPrimary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Palette.primary, in: Capsule())
                    }
                }
                Text(plan.price)
                    .font(Typo.font(20, .bold))
                    .foregroundStyle(Palette.onSurface)
                Text(plan.period)
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                Text(plan.trial ?? " ")
                    .font(Typo.font(12, .medium))
                    .foregroundStyle(Palette.primary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(isSelected ? Palette.primaryContainer.opacity(0.35) : Color.white, in: RoundedRectangle(cornerRadius: 14))
            .overlay(
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Palette.primary : Palette.outlineVariant, lineWidth: isSelected ? 2 : 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .accessibilityLabel([plan.title, plan.price, plan.period, plan.trial ?? "", plan.badge ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("plan-\(plan.id)")
    }

    @ViewBuilder private var cta: some View {
        Button {
            guard let product = selected?.product else { return }
            Task { if await store.purchase(product) { dismiss() } }
        } label: {
            Group {
                if store.purchasing {
                    ProgressView().tint(.white)
                } else {
                    Text(selected?.trial != nil ? "Start Free Trial" : "Continue")
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(FilledStyle())
        .disabled(selected == nil || store.purchasing)
        .accessibilityIdentifier("paywallCTA")

        if let selected, let trial = selected.trial {
            Text("\(trial), then \(selected.price) \(selected.period). Cancel anytime.")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
                .accessibilityIdentifier("paywallTrialNote")
        }
    }

    private var legal: some View {
        VStack(spacing: 6) {
            Text("Subscriptions renew automatically unless cancelled at least 24 hours before the end of the current period. Payment is charged to your Apple ID. Manage or cancel anytime in Settings › Apple ID › Subscriptions.")
                .font(Typo.font(11))
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
            HStack(spacing: 16) {
                Button("Restore") { restore() }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("paywallRestore")
                Link("Terms of Use", destination: AppLinks.terms).frame(minHeight: 44)
                Link("Privacy Policy", destination: AppLinks.privacy).frame(minHeight: 44)
            }
            .font(Typo.font(13))
        }
        .frame(maxWidth: .infinity)
    }

    private func restore() {
        Task {
            await store.restore()
            if store.isPro {
                dismiss()
            } else {
                store.message = ProStore.restoreResult(isPro: false)
            }
        }
    }

    /// Pre-selects the plan with a free trial, else the yearly plan.
    private func selectDefault() {
        guard selectedID == nil else { return }
        selectedID = (plans.first { $0.trial != nil } ?? plans.first { $0.badge != nil } ?? plans.first)?.id
    }
}
