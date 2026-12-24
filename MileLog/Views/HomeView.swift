import SwiftUI

/// Drive tab: this month's miles and value, the start control, recent months and recent drives.
struct HomeView: View {
    let canRecover: Bool
    let onStart: () -> Void
    let onRecover: () -> Void
    let onOpen: (Trip) -> Void
    let onSeeAll: () -> Void
    let onPro: () -> Void

    @EnvironmentObject var store: TripStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var tracker: DriveTracker

    private static let recentCount = 5

    private var freeLeft: Int { max(0, TripStore.freeTripsPerMonth - store.tripsThisMonth()) }

    var body: some View {
        let month = MonthTotals.month(trips: store.trips)
        return HeroPage {
            KitHero(eyebrow: "MileLog", title: month.start.formatted(.gregorian.month(.wide).year())) {
                proButton
            } extra: {
                monthNumbers(month)
                startPanel
            }
        } content: {
            if store.trips.isEmpty {
                KitEmpty(systemName: "car.fill", title: "No trips yet", message: "Tap Start Drive, or add a trip by hand.")
            } else {
                KitSectionTitle("Miles by month")
                MonthBars(months: MonthTotals.recent(6, trips: store.trips))
                recentHeader
                recentTrips
            }
            ValueNotes(tripsWithoutRate: month.tripsWithoutRate)
        }
    }

    private var proButton: some View {
        Button(action: onPro) { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
            .buttonStyle(.plain)
            .accessibilityLabel(pro.isPro ? "PRO" : "Go Pro")
            .accessibilityIdentifier("goProButton")
    }

    private func monthNumbers(_ month: MonthTotal) -> some View {
        HStack(alignment: .top, spacing: 14) {
            HeroNumber(value: Show.miles(month.miles), caption: "\(month.trips) trip\(month.trips == 1 ? "" : "s")", id: "monthMiles")
            HeroNumber(value: Show.money(month.value), caption: "Estimated value", id: "monthValue")
        }
    }

    private var startPanel: some View {
        VStack(spacing: 14) {
            RoadLine()
            if let draft = tracker.interrupted, canRecover {
                Button(action: onRecover) {
                    Label("Finish interrupted drive (\(Show.miles(draft.miles)))", systemImage: "exclamationmark.arrow.circlepath")
                }
                .buttonStyle(HeroPillStyle())
                .accessibilityIdentifier("recoverDriveButton")
            }
            Button(action: onStart) { Label("Start Drive", systemImage: "location.fill") }
                .buttonStyle(HeroPillStyle())
                // Starting a new drive would overwrite the unfinished one.
                .disabled(tracker.interrupted != nil)
                .accessibilityIdentifier("startDriveButton")
            if !pro.isPro {
                Text("\(freeLeft) free trips left this month")
                    .font(.caption.weight(.medium))
                    .accessibilityIdentifier("quotaLabel")
            }
        }
        .kitGlass()
    }

    private var recentHeader: some View {
        HStack {
            KitSectionTitle("Recent drives")
            Button(action: onSeeAll) {
                Text("See all")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("seeAllButton")
        }
    }

    private var recentTrips: some View {
        VStack(spacing: 12) {
            ForEach(store.trips.prefix(Self.recentCount)) { t in
                Button { onOpen(t) } label: { TripCard(trip: t) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tripRow")
            }
        }
    }
}

/// Decoration above the start button: start ring, dashed road with a car, finish flag.
private struct RoadLine: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle").font(.system(size: 13, weight: .heavy))
            dashes
            Image(systemName: "car.side.fill").font(.system(size: 22, weight: .semibold))
            dashes
            Image(systemName: "flag.checkered").font(.system(size: 17, weight: .semibold))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
        .accessibilityHidden(true)
    }

    private var dashes: some View {
        HorizontalLine()
            .stroke(.white.opacity(0.75), style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: [8, 8]))
            .frame(height: 3)
    }
}

private struct HorizontalLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// White button for blue backgrounds.
struct HeroPillStyle: ButtonStyle {
    var color: Color = Kit.blue
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.title3.bold())
            .multilineTextAlignment(.center)
            .foregroundStyle(color)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.85 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}
