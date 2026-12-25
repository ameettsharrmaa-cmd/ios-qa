import SwiftUI

/// Trips tab: every drive of a year by month, with a purpose filter and swipe to delete.
struct TripsView: View {
    let years: [Int]
    @Binding var year: Int
    let onOpen: (Trip) -> Void
    @EnvironmentObject var store: TripStore
    @State private var purpose: Purpose?

    private var yearTrips: [Trip] {
        store.trips.filter { $0.year() == year }
    }

    private var usedPurposes: [Purpose] {
        Purpose.allCases.filter { p in yearTrips.contains { $0.purpose == p } }
    }

    /// Falls back to all when the last trip with the chosen purpose is gone.
    private var activePurpose: Purpose? {
        guard let purpose, usedPurposes.contains(purpose) else { return nil }
        return purpose
    }

    private var visible: [Trip] {
        guard let p = activePurpose else { return yearTrips }
        return yearTrips.filter { $0.purpose == p }
    }

    private var subtitle: String {
        let miles = visible.reduce(0) { $0 + $1.totalMiles }
        return "\(visible.count) trip\(visible.count == 1 ? "" : "s") · \(Show.miles(miles))"
    }

    var body: some View {
        VStack(spacing: 0) {
            KitHero(title: "Trips", subtitle: subtitle) { YearMenu(years: years, year: $year) }
            VStack(spacing: 0) {
                if yearTrips.isEmpty {
                    ScrollView {
                        KitEmpty(systemName: "car.fill", title: "No trips in \(String(year))",
                                 message: "Tap Start Drive, or add a trip by hand.")
                    }
                } else {
                    filters
                    list
                }
            }
            .padding(.top, 14)
            .background(Kit.page, in: UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28))
            .padding(.top, -28)
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", value: nil)
                ForEach(usedPurposes) { chip($0.title, value: $0) }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 4)
    }

    private func chip(_ title: String, value: Purpose?) -> some View {
        Button { purpose = value } label: {
            KitChip(title: title, selected: activePurpose == value).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(activePurpose == value ? [.isSelected] : [])
        .accessibilityIdentifier("filter-\(title)")
    }

    private var list: some View {
        List {
            ForEach(TripMonth.group(visible)) { month in
                Section {
                    monthHeader(month).tripRowStyle()
                    ForEach(month.trips) { t in
                        Button { onOpen(t) } label: { TripCard(trip: t) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("tripRow")
                            .tripRowStyle()
                    }
                    .onDelete { idx in
                        let doomed = idx.map { month.trips[$0] }
                        doomed.forEach { store.delete($0) }
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
    }

    private func monthHeader(_ month: TripMonth) -> some View {
        HStack(alignment: .firstTextBaseline) {
            KitSectionTitle(month.start.formatted(.gregorian.month(.wide)))
            Text(Show.miles(month.miles)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .padding(.top, 6)
    }
}

private extension View {
    func tripRowStyle() -> some View {
        self.listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
    }
}
