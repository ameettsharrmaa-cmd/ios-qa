import SwiftUI

/// Fills the Drive tab while GPS is measuring.
struct ActiveDriveView: View {
    let onEnd: () -> Void
    @EnvironmentObject var tracker: DriveTracker
    @ScaledMetric(relativeTo: .largeTitle) private var milesSize: CGFloat = 68

    var body: some View {
        VStack(spacing: 6) {
            Label("Measuring", systemImage: "location.fill")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.white.opacity(0.2), in: Capsule())
                .padding(.top, 12)
            Text(Show.miles(tracker.miles))
                .font(.system(size: milesSize, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.4)
                .accessibilityIdentifier("driveMiles")
            if let start = tracker.startedAt { clock(start) }
            RoadAhead(miles: tracker.miles)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 14)
            Button(role: .destructive, action: onEnd) { Label("End Drive", systemImage: "stop.fill") }
                .buttonStyle(HeroPillStyle(color: .red))
                .accessibilityIdentifier("endDriveButton")
                .padding(.vertical, 12)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.gradient.ignoresSafeArea())
    }

    private func clock(_ start: Date) -> some View {
        HStack(spacing: 14) {
            HStack(spacing: 6) {
                Image(systemName: "timer").accessibilityHidden(true)
                Text(start, style: .timer).monospacedDigit()
            }
            HStack(spacing: 6) {
                Image(systemName: "flag.fill").accessibilityHidden(true)
                Text(start, style: .time).accessibilityLabel("Started at \(start.formatted(date: .omitted, time: .shortened))")
            }
        }
        .font(.headline)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

/// A road running to the horizon. The lane marks move with the measured distance, not with time.
private struct RoadAhead: View {
    let miles: Double

    var body: some View {
        Canvas { context, size in
            let mid = size.width / 2
            let bottomHalf = min(size.width * 0.42, 150)
            let topHalf = bottomHalf * 0.24
            var road = Path()
            road.move(to: CGPoint(x: mid - topHalf, y: 0))
            road.addLine(to: CGPoint(x: mid + topHalf, y: 0))
            road.addLine(to: CGPoint(x: mid + bottomHalf, y: size.height))
            road.addLine(to: CGPoint(x: mid - bottomHalf, y: size.height))
            road.closeSubpath()
            context.fill(road, with: .color(.white.opacity(0.2)))

            let count = 5
            let shift = CGFloat((miles * 20).truncatingRemainder(dividingBy: 1))
            for i in 0..<count {
                let from = (CGFloat(i) + shift) / CGFloat(count)
                let to = min(from + 0.11, 1)
                guard from < 1 else { continue }
                // Squaring makes marks longer and wider apart near the driver.
                let y1 = from * from * size.height
                let y2 = to * to * size.height
                let w1 = 2 + 6 * from
                let w2 = 2 + 6 * to
                var mark = Path()
                mark.move(to: CGPoint(x: mid - w1, y: y1))
                mark.addLine(to: CGPoint(x: mid + w1, y: y1))
                mark.addLine(to: CGPoint(x: mid + w2, y: y2))
                mark.addLine(to: CGPoint(x: mid - w2, y: y2))
                mark.closeSubpath()
                context.fill(mark, with: .color(.white.opacity(0.95)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Shown above the bottom bar on the other tabs, so a running drive is never forgotten.
struct DriveStrip: View {
    let action: () -> Void
    @EnvironmentObject var tracker: DriveTracker

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: "location.fill").accessibilityHidden(true)
                Text(Show.miles(tracker.miles)).monospacedDigit()
                Spacer(minLength: 0)
                if let start = tracker.startedAt { Text(start, style: .timer).monospacedDigit().fixedSize() }
                Image(systemName: "chevron.right").font(.footnote.weight(.bold)).accessibilityHidden(true)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .accessibilityHint("Shows the drive being measured")
        .accessibilityIdentifier("driveStrip")
    }
}
