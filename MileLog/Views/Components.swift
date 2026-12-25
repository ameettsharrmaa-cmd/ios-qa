import SwiftUI

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page: blue hero, then the white sheet. When the hero has scrolled away a blue strip
/// stays behind the status bar, so the clock never sits on top of cards.
struct HeroPage<Hero: View, Content: View>: View {
    let hero: Hero
    let content: Content
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content) {
        self.hero = hero()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 20)
        }
        .coordinateSpace(name: "heroPage")
        .onPreferenceChange(HeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HeroBottomKey.self, value: geo.frame(in: .named("heroPage")).maxY)
        }
    }
}

/// One big number with a small caption, white on blue.
struct HeroNumber: View {
    let value: String
    let caption: String
    let id: String
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 34

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: size, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.45)
                .accessibilityIdentifier(id)
            Text(caption).font(.footnote.weight(.medium)).opacity(0.92)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Year chooser for a blue header.
struct YearMenu: View {
    let years: [Int]
    @Binding var year: Int

    var body: some View {
        Menu {
            Picker("Year", selection: $year) {
                ForEach(years, id: \.self) { Text(String($0)).tag($0) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(String(year)).font(.subheadline.weight(.bold)).monospacedDigit()
                Image(systemName: "chevron.down").font(.caption.weight(.bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 15)
            .frame(minHeight: 44)
            .background(.white.opacity(0.2), in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Year")
        .accessibilityValue(String(year))
        .accessibilityIdentifier("yearPicker")
    }
}

/// A drive as a little route: start ring, dashed road, end pin.
struct TripCard: View {
    let trip: Trip

    private var hasRoute: Bool { !trip.from.isEmpty || !trip.to.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                if hasRoute { route } else { plainTitle }
                Spacer(minLength: 0)
                numbers
            }
            details
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .contentShape(Rectangle())
    }

    private var plainTitle: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: trip.purpose.icon, solid: false, size: 40)
            Text("\(trip.purpose.title) trip").font(.body.weight(.semibold))
        }
    }

    private var route: some View {
        VStack(alignment: .leading, spacing: 16) {
            stop(trip.from, placeholder: "Start", systemName: "circle", spoken: "From")
            stop(trip.to, placeholder: "End", systemName: "mappin.circle.fill", spoken: "To")
        }
        .background(alignment: .leading) {
            DashedRoad()
                .stroke(Kit.blue.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 5]))
                .frame(width: 2)
                .padding(.vertical, 21)
                .padding(.leading, 10)
                .accessibilityHidden(true)
        }
    }

    private func stop(_ name: String, placeholder: String, systemName: String, spoken: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemName)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Kit.blue)
                .frame(width: 22, height: 20)
                .accessibilityHidden(true)
            Text(name.isEmpty ? placeholder : name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(name.isEmpty ? Color.secondary : Color.primary)
                .lineLimit(1)
                .accessibilityLabel(name.isEmpty ? "\(spoken) not entered" : "\(spoken) \(name)")
        }
    }

    private var numbers: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Text(Show.miles(trip.totalMiles)).font(.headline).monospacedDigit()
            if let v = MileageRates.value(of: trip), v > 0 {
                Text(Show.money(v)).font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .lineLimit(1)
        .layoutPriority(1)
    }

    private var details: some View {
        HStack(spacing: 12) {
            Text(trip.day().formatted(date: .abbreviated, time: .omitted))
            if hasRoute { Label(trip.purpose.title, systemImage: trip.purpose.icon) }
            if trip.roundTrip {
                Image(systemName: "arrow.triangle.2.circlepath").accessibilityLabel("Round trip")
            }
            if trip.tracked {
                Image(systemName: "location.fill").accessibilityLabel("Measured by GPS")
            }
            Spacer(minLength: 0)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Vertical line that can be stroked with dashes.
struct DashedRoad: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

/// Miles per month. Tap a bar to read that month.
struct MonthBars: View {
    let months: [MonthTotal]
    /// One-letter month names, for twelve bars.
    var compact = false
    @State private var picked: Date?

    private static let plotHeight: CGFloat = 112
    private var peak: Double { months.map(\.miles).max() ?? 0 }
    private var shown: MonthTotal? {
        months.first { $0.start == picked } ?? months.last { $0.miles > 0 } ?? months.last
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let shown { readout(shown) }
            HStack(alignment: .bottom, spacing: compact ? 2 : 8) {
                ForEach(months) { column($0) }
            }
        }
        .kitCard(padding: 16)
    }

    private func readout(_ m: MonthTotal) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(m.start.formatted(.gregorian.month(.wide))).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(Show.miles(m.miles)).font(.headline)
            Text(Show.money(m.value)).font(.subheadline).foregroundStyle(.secondary)
        }
        .monospacedDigit()
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chartReadout")
    }

    private func column(_ m: MonthTotal) -> some View {
        let on = m.start == shown?.start
        return Button { picked = m.start } label: {
            VStack(spacing: 6) {
                bar(m, on: on)
                Text(m.start.formatted(.gregorian.month(compact ? .narrow : .abbreviated)))
                    .font(.caption2.weight(on ? .bold : .medium))
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(m.start.formatted(.gregorian.month(.wide)))
        .accessibilityValue("\(Show.miles(m.miles)), \(Show.money(m.value))")
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func bar(_ m: MonthTotal, on: Bool) -> some View {
        let height: CGFloat = m.miles > 0 && peak > 0 ? max(5, Self.plotHeight * CGFloat(m.miles / peak)) : 0
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            UnevenRoundedRectangle(topLeadingRadius: 5, topTrailingRadius: 5)
                .fill(on ? Kit.blue : Kit.sky.opacity(0.55))
                .frame(maxWidth: 26)
                .frame(height: height)
            Rectangle().fill(Color.primary.opacity(0.15)).frame(height: 1)
        }
        .frame(height: Self.plotHeight + 1)
    }
}

/// The app's fixed notes about values. Wording is shared so every screen says the same.
struct ValueNotes: View {
    let tripsWithoutRate: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if tripsWithoutRate > 0 {
                Label("\(tripsWithoutRate) trip(s) not included: this version has no IRS rate for their dates.",
                      systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("noRateNote")
            }
            Text("Based on IRS standard mileage rates for each trip's date. Not tax advice: whether you can deduct a trip depends on your situation.")
                .foregroundStyle(.secondary)
        }
        .font(.caption)
        .padding(.horizontal, 4)
    }
}
