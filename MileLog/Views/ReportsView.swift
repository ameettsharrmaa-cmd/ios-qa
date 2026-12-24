import SwiftUI

/// Reports tab: a year's value, miles per month and per purpose, and the CSV export.
struct ReportsView: View {
    let years: [Int]
    @Binding var year: Int
    let onPro: () -> Void
    @EnvironmentObject var store: TripStore
    @EnvironmentObject var pro: ProStore
    @State private var export: ExportFile?
    @State private var exportFailed = false
    @ScaledMetric(relativeTo: .largeTitle) private var totalSize: CGFloat = 46

    private var yearTrips: [Trip] {
        store.trips.filter { $0.year() == year }
    }

    var body: some View {
        let s = YearSummary(trips: store.trips, year: year)
        return HeroPage {
            KitHero(title: "Report") { YearMenu(years: years, year: $year) } extra: { total(s) }
        } content: {
            exportButton
            if yearTrips.isEmpty {
                KitEmpty(systemName: "chart.bar.fill", title: "No trips in \(String(year))",
                         message: "Tap Start Drive, or add a trip by hand.")
            } else {
                KitSectionTitle("Miles by month").padding(.top, 6)
                MonthBars(months: MonthTotals.year(year, trips: yearTrips), compact: true).id(year)
                KitSectionTitle("Miles by purpose").padding(.top, 6)
                purposes(s)
            }
            ValueNotes(tripsWithoutRate: s.tripsWithoutRate)
        }
        .sheet(item: $export) { ShareSheet(items: [$0.url]) }
        .alert("Couldn't create the CSV file", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
    }

    private func total(_ s: YearSummary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Estimated value").font(.subheadline).opacity(0.92)
            Text(Show.money(s.value))
                .font(.system(size: totalSize, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityIdentifier("totalValue")
            Text(Show.miles(s.miles.values.reduce(0, +))).font(.headline)
        }
    }

    private var exportButton: some View {
        Button { exportCSV() } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.and.arrow.up")
                Text("Export CSV")
                if !pro.isPro { Image(systemName: "lock.fill").font(.footnote).accessibilityLabel("Pro") }
            }
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(yearTrips.isEmpty)
        .accessibilityIdentifier("exportButton")
    }

    private func purposes(_ s: YearSummary) -> some View {
        let most = s.miles.values.max() ?? 0
        return VStack(spacing: 16) {
            ForEach(Purpose.allCases) { p in
                if let m = s.miles[p], m > 0 { purposeRow(p, miles: m, share: most > 0 ? m / most : 0) }
            }
        }
        .kitCard(padding: 16)
    }

    private func purposeRow(_ p: Purpose, miles: Double, share: Double) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: p.icon, solid: false, size: 40)
            VStack(spacing: 7) {
                HStack {
                    Text(p.title).font(.subheadline.weight(.medium))
                    Spacer(minLength: 8)
                    Text(Show.miles(miles)).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
                ProgressView(value: min(max(share, 0), 1)).tint(Kit.blue).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func exportCSV() {
        guard pro.isPro else { onPro(); return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MileLog-\(year).csv")
        do {
            // The BOM makes Excel read names with accents correctly.
            try Data(("\u{FEFF}" + CSVExport.make(yearTrips)).utf8).write(to: url, options: .atomic)
            export = ExportFile(url: url)
        } catch {
            exportFailed = true
        }
    }
}
