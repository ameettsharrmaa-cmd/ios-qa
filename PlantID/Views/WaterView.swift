import SwiftUI

/// Watering round: the week ahead, what is due now and what comes next.
@MainActor
struct WaterView: View {
    let open: (UUID) -> Void
    let water: (UUID) -> Void
    let add: () -> Void
    let showPaywall: (String) -> Void

    @EnvironmentObject var garden: GardenStore
    @EnvironmentObject var pro: ProStore

    var body: some View {
        let plan = WateringPlan(plants: garden.plants, now: Date())
        HeroPage {
            KitHero(eyebrow: "Next 7 days", title: "Watering", subtitle: subtitle(plan)) {
                EmptyView()
            } extra: {
                WaterWeek(days: plan.week)
            }
        } content: {
            if garden.plants.isEmpty {
                empty
            } else {
                lists(plan)
            }
        }
    }

    private func subtitle(_ plan: WateringPlan) -> String {
        if garden.plants.isEmpty { return "" }
        let n = plan.due.count
        if n == 0 { return "Nobody is thirsty today" }
        return n == 1 ? "1 plant needs water" : "\(n) plants need water"
    }

    @ViewBuilder private var empty: some View {
        KitEmpty(systemName: "drop", title: "No plants to water",
                 message: "Plants in My Garden show up here when they need a drink.")
        Button(action: add) { Label("Add Plant", systemImage: "plus") }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("waterAddButton")
    }

    @ViewBuilder private func lists(_ plan: WateringPlan) -> some View {
        if !plan.due.isEmpty {
            KitSectionTitle("Needs water")
            ForEach(plan.due) { plant in
                WaterCard(plant: plant, due: true, open: { open(plant.id) }, water: { water(plant.id) })
            }
        }
        if !plan.upcoming.isEmpty {
            KitSectionTitle("Coming up")
            LazyVStack(spacing: 12) {
                ForEach(plan.upcoming) { entry in
                    WaterCard(plant: entry.plant, due: false, open: { open(entry.plant.id) }, water: { water(entry.plant.id) })
                }
            }
        }
        reminders
        Text("Check the soil first; plants drink less in winter.")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
    }

    @ViewBuilder private var reminders: some View {
        if pro.isPro {
            let on = garden.plants.filter(\.remindersOn).count
            HStack(spacing: 12) {
                KitIconBox(systemName: on > 0 ? "bell.fill" : "bell.slash", solid: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reminders on for \(on) of \(garden.plants.count)").font(.subheadline.weight(.semibold))
                    Text("At 9:00. Switch them on in each plant.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .kitCard()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("reminderSummary")
        } else {
            Button { showPaywall("Watering reminders are part of Plant ID Pro.") } label: {
                ProCard(systemName: "bell.badge.fill", title: "Watering reminders", subtitle: "A nudge at 9:00 when a plant is due")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("remindersUpsell")
        }
    }
}

/// Seven days with the number of plants to water on each.
struct WaterWeek: View {
    let days: [WateringPlan.Day]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(days) { day in column(day) }
        }
        .kitGlass()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("waterWeek")
    }

    private func column(_ day: WateringPlan.Day) -> some View {
        VStack(spacing: 7) {
            Text(day.date.formatted(.dateTime.weekday(.narrow))).font(.caption2.weight(.semibold)).opacity(0.9)
            ZStack {
                Circle().fill(Color.white.opacity(day.count > 0 ? 1 : 0.16))
                if day.count > 0 {
                    Text("\(day.count)").font(.system(size: 15, weight: .bold)).foregroundStyle(Kit.blue)
                }
            }
            .frame(width: 34, height: 34)
            Circle().fill(Color.white.opacity(day.id == 0 ? 1 : 0)).frame(width: 5, height: 5)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(day))
    }

    private func label(_ day: WateringPlan.Day) -> String {
        let name = day.id == 0 ? "Today" : day.date.formatted(.dateTime.weekday(.wide))
        return "\(name), \(day.count) to water"
    }
}
