import SwiftUI

/// Settings tab: the IRS rates the app uses, the plan and legal links.
struct SettingsView: View {
    let onPro: () -> Void
    @EnvironmentObject var store: TripStore
    @EnvironmentObject var pro: ProStore

    private let paid: [Purpose] = [.business, .medical, .charity]

    var body: some View {
        HeroPage {
            KitHero(title: "Settings", subtitle: "IRS rates and your plan") { EmptyView() }
        } content: {
            KitSectionTitle("Today's rate per mile")
            todayRates
            KitSectionTitle("All rates in this version").padding(.top, 6)
            rateTable
            ValueNotes(tripsWithoutRate: 0)
            KitSectionTitle("Plan").padding(.top, 6)
            planCard
            KitSectionTitle("About").padding(.top, 6)
            aboutCard
        }
    }

    // MARK: Rates

    private var todayRates: some View {
        let today = Date()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                ForEach(paid) { p in rateTile(p, rate: MileageRates.rate(p, on: today)) }
            }
            if MileageRates.rate(.business, on: today) == nil {
                Text("This version has no IRS rate for this date.")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private func rateTile(_ p: Purpose, rate: Double?) -> some View {
        VStack(spacing: 6) {
            KitIconBox(systemName: p.icon, size: 40)
            Text(rate.map { Show.cents($0) } ?? "–").font(.title3.bold()).monospacedDigit()
            Text(p.title).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .padding(.horizontal, 6)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(p.title)
        .accessibilityValue(rate.map { "\(Show.cents($0)) per mile" } ?? "No rate")
        .accessibilityIdentifier("rate-\(p.rawValue)")
    }

    private var rateTable: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Text("From").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(paid) { p in Image(systemName: p.icon).frame(width: 58, alignment: .trailing) }
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
            ForEach(Array(MileageRates.periods.enumerated()), id: \.offset) { _, period in
                Divider()
                periodRow(period)
            }
        }
        .kitCard(padding: 16)
    }

    private func periodRow(_ p: MileageRates.Period) -> some View {
        let name = Self.monthName(p)
        let spoken = "From \(name): business \(Show.cents(p.business)), medical \(Show.cents(p.medical)), charity \(Show.cents(p.charity))"
        return HStack(spacing: 6) {
            Text(name).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
            Text(Show.cents(p.business)).frame(width: 58, alignment: .trailing)
            Text(Show.cents(p.medical)).frame(width: 58, alignment: .trailing)
            Text(Show.cents(p.charity)).frame(width: 58, alignment: .trailing)
        }
        .font(.subheadline)
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private static func monthName(_ p: MileageRates.Period) -> String {
        let parts = DateComponents(year: p.year, month: p.month, day: 1)
        guard let date = Calendar(identifier: .gregorian).date(from: parts) else { return String(p.year) }
        return date.formatted(.gregorian.month(.abbreviated).year())
    }

    // MARK: Plan

    private var planCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            if pro.isPro {
                SettingLabel(systemName: "checkmark.seal.fill", title: "MileLog Pro is active")
            } else {
                freeUsage
                Button(action: onPro) { Label("Upgrade to MileLog Pro", systemImage: "crown.fill") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("upgradeButton")
            }
            Button { Task { await pro.restore(); pro.restoreMessage = ProStore.restoreResult(isPro: pro.isPro) } } label: {
                Text("Restore Purchases")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .storeMessage($pro.restoreMessage)
            .buttonStyle(.plain)
            .accessibilityIdentifier("restoreButton")
        }
        .kitCard()
    }

    private var freeUsage: some View {
        let used = min(store.tripsThisMonth(), TripStore.freeTripsPerMonth)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Free plan").font(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Text("\(used) of \(TripStore.freeTripsPerMonth) trips this month")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(used), total: Double(TripStore.freeTripsPerMonth))
                .tint(Kit.blue)
                .accessibilityHidden(true)
        }
    }

    // MARK: About

    private var aboutCard: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                SettingLabel(systemName: "iphone", title: "Trips and locations stay on your iPhone")
                Spacer(minLength: 0)
            }
            .frame(minHeight: 56)
            Divider()
            Link(destination: AppLinks.privacy) { linkRow("hand.raised.fill", "Privacy Policy") }
            Divider()
            Link(destination: AppLinks.terms) { linkRow("doc.text.fill", "Terms of Use") }
            Divider()
            HStack {
                SettingLabel(systemName: "info.circle.fill", title: "Version")
                Spacer()
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(minHeight: 56)
            .accessibilityElement(children: .combine)
        }
        .kitCard(padding: 12)
    }

    private func linkRow(_ systemName: String, _ title: String) -> some View {
        HStack {
            SettingLabel(systemName: systemName, title: title)
            Spacer()
            Image(systemName: "arrow.up.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}

private struct SettingLabel: View {
    let systemName: String
    let title: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: systemName, solid: false, size: 38)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
                .multilineTextAlignment(.leading)
        }
    }
}
