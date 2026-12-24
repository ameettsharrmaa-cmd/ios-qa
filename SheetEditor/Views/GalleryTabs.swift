import SwiftUI

/// Charts tab: one chart per spreadsheet that has a column of numbers, drawn from cached values.
@MainActor
struct ChartsTab: View {
    @EnvironmentObject var store: WorkbookStore
    @EnvironmentObject var pro: ProStore
    let open: (WorkbookSummary) -> Void

    private var charted: [WorkbookSummary] { store.workbooks.filter { $0.chart != nil } }

    var body: some View {
        HeroPage {
            KitHero(title: "Charts", subtitle: "Drawn from your sheets") { EmptyView() }
        } content: {
            if charted.isEmpty {
                KitEmpty(systemName: "chart.bar.fill", title: "No charts yet",
                         message: "Put labels in one column and three or more numbers in the next.")
            } else {
                LazyVStack(spacing: 14) {
                    ForEach(charted) { wb in
                        if let chart = wb.chart { card(wb, chart) }
                    }
                }
            }
        }
    }

    private func card(_ wb: WorkbookSummary, _ chart: ChartPreview) -> some View {
        Button { open(wb) } label: {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wb.name).font(.headline).foregroundStyle(Color.primary)
                        Text("\(chart.title) · \(chart.range.name)").font(.caption).foregroundStyle(Color.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if pro.isPro {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.footnote.weight(.bold)).foregroundStyle(Kit.blue)
                    } else {
                        Image(systemName: "lock.fill").font(.footnote).foregroundStyle(Kit.blue)
                    }
                }
                MiniBars(values: chart.values, spacing: 6).frame(height: 120)
                labels(chart)
            }
            .kitCard(padding: 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(wb.name), \(chart.title) chart\(pro.isPro ? "" : ", Pro")")
        .accessibilityIdentifier("chartCard")
    }

    /// One label under each bar; skipped when there are too many bars to read them.
    @ViewBuilder private func labels(_ chart: ChartPreview) -> some View {
        if chart.labels.count <= 8 {
            HStack(spacing: 6) {
                ForEach(0..<chart.labels.count, id: \.self) { i in
                    Text(chart.labels[i])
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
    }
}

/// Templates tab: every template as a grid of its real cells.
@MainActor
struct TemplatesTab: View {
    @EnvironmentObject var pro: ProStore
    let pick: (SheetTemplate) -> Void

    private let columns = [GridItem(.adaptive(minimum: 145), spacing: 12)]

    var body: some View {
        HeroPage {
            KitHero(title: "Templates", subtitle: "Formulas already in place") { EmptyView() }
        } content: {
            LazyVGrid(columns: columns, spacing: 14) {
                ForEach(Templates.all) { t in
                    TemplateTile(template: t, locked: !pro.isPro, rows: 7, columns: 3) { pick(t) }
                        .accessibilityIdentifier("template-\(t.id)")
                }
            }
        }
    }
}
