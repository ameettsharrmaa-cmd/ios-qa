import SwiftUI
import Charts

@MainActor
struct StatsView: View {
    let chatID: UUID
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var stats: CVChatStats?
    @State private var showPaywall = false
    @State private var showEveryone = false

    private static let peopleShown = 8

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !pro.isPro {
                    ProGate(systemName: "chart.bar.xaxis", title: "Statistics are a Pro feature",
                            message: "Who talks the most, your busiest hours, top words and emojis.",
                            buttonID: "statsUnlock") { showPaywall = true }
                } else if let stats {
                    content(stats)
                } else {
                    ProgressView().padding(.vertical, 80)
                }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .task {
            guard stats == nil else { return }
            let messages = await store.loadMessages(for: chatID)
            stats = await Task.detached(priority: .userInitiated) { ChatStatsEngine.compute(messages) }.value
        }
    }

    @ViewBuilder private func content(_ s: CVChatStats) -> some View {
        headline(s)
        tiles(s)
        activityCard(s)
        peopleCard(s)
        hoursCard(s)
        weekdayCard(s)
        wordsCard(s)
        emojiCard(s)
    }

    // MARK: - Top

    private func headline(_ s: CVChatStats) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(CVFormat.range(s.firstDate, s.lastDate)).font(.subheadline).opacity(0.92)
            Text(s.totalMessages.formatted())
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("messages in \(CVFormat.span(s.firstDate, s.lastDate))").font(.subheadline).opacity(0.92)
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func tiles(_ s: CVChatStats) -> some View {
        HStack(spacing: 10) {
            tile("People", s.perPerson.count, "person.2.fill")
            tile("Media", s.mediaCount, "photo.fill")
            tile("Active days", s.activeDays, "calendar")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("statsTiles")
    }

    private func tile(_ title: String, _ value: Int, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            KitIconBox(systemName: icon, solid: false, size: 34).padding(.bottom, 2)
            Text(value.formatted()).font(.title3.bold())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .kitCard(padding: 12)
    }

    // MARK: - Charts

    private func activityCard(_ s: CVChatStats) -> some View {
        card("Over time", note: busiestDayNote(s)) {
            Chart(s.activity.points) { p in
                BarMark(x: .value("Date", p.date, unit: s.activity.unit.component), y: .value("Messages", p.count))
                    .foregroundStyle(Kit.blue)
            }
            .frame(height: 170)
            .accessibilityIdentifier("activityChart")
        }
    }

    private func busiestDayNote(_ s: CVChatStats) -> String {
        guard let day = s.busiestDay else { return "" }
        let date = day.formatted(date: .abbreviated, time: .omitted)
        return "Busiest day: \(date), \(CVFormat.counted(s.busiestDayCount, "message"))"
    }

    private func peopleCard(_ s: CVChatStats) -> some View {
        let top = s.perPerson.first?.count ?? 1
        let shown = showEveryone ? s.perPerson : Array(s.perPerson.prefix(Self.peopleShown))
        return card("Messages per person", note: "") {
            VStack(spacing: 14) {
                ForEach(shown) { item in personRow(item, top: top, total: s.totalMessages) }
                if s.perPerson.count > Self.peopleShown {
                    Button(showEveryone ? "Show fewer" : "Show all \(s.perPerson.count)") { showEveryone.toggle() }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("showEveryone")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("perPersonChart")
        }
    }

    private func personRow(_ item: CVCount, top: Int, total: Int) -> some View {
        let share = Double(item.count) / Double(max(total, 1))
        let length = CGFloat(item.count) / CGFloat(max(top, 1))
        let isMe = item.name == store.meta(chatID)?.meName
        return HStack(spacing: 12) {
            CVMonogram(person: item.name, size: 36)
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Text(isMe ? "\(item.name) (you)" : item.name).fontWeight(.semibold).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(item.count.formatted()).fontWeight(.semibold).monospacedDigit()
                    Text(share.formatted(.percent.precision(.fractionLength(0)))).foregroundStyle(.secondary).monospacedDigit()
                }
                .font(.subheadline)
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Kit.tint)
                        Capsule().fill(Kit.blue).frame(width: max(6, geo.size.width * length))
                    }
                }
                .frame(height: 8)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func hoursCard(_ s: CVChatStats) -> some View {
        card("Most active hours", note: s.busiestHour.map { "Most at \(hourText($0))" } ?? "") {
            Chart(hourBuckets(s)) { b in
                BarMark(x: .value("Hour", b.label), y: .value("Messages", b.count))
                    .foregroundStyle(b.index == s.busiestHour ? Kit.blue : Kit.sky.opacity(0.45))
            }
            .chartXAxis {
                AxisMarks(values: ["12a", "6a", "12p", "6p"])
            }
            .frame(height: 160)
            .accessibilityIdentifier("hoursChart")
        }
    }

    private func weekdayCard(_ s: CVChatStats) -> some View {
        card("Most active days", note: s.busiestWeekday.map { "Most on \(weekdayText($0))" } ?? "") {
            Chart(weekdayBuckets(s)) { b in
                BarMark(x: .value("Day", b.label), y: .value("Messages", b.count))
                    .foregroundStyle(b.index == s.busiestWeekday ? Kit.blue : Kit.sky.opacity(0.45))
            }
            .frame(height: 160)
            .accessibilityIdentifier("weekdayChart")
        }
    }

    private func wordsCard(_ s: CVChatStats) -> some View {
        card("Top words", note: "") {
            if s.topWords.isEmpty {
                Text("Not enough text yet.").foregroundStyle(.secondary)
            } else {
                CVChipFlow(items: s.topWords)
            }
        }
    }

    private func emojiCard(_ s: CVChatStats) -> some View {
        card("Top emojis", note: "") {
            if s.topEmojis.isEmpty {
                Text("No emojis in this chat.").foregroundStyle(.secondary)
            } else {
                CVChipFlow(items: s.topEmojis)
            }
        }
    }

    // MARK: - Helpers

    private func hourBuckets(_ s: CVChatStats) -> [CVBucket] {
        (0..<24).map { h in CVBucket(index: h, label: ChatStatsEngine.hourLabel(h), count: s.byHour[h]) }
    }

    private func weekdayBuckets(_ s: CVChatStats) -> [CVBucket] {
        (0..<7).map { d in CVBucket(index: d, label: ChatStatsEngine.weekdayLabel(d), count: s.byWeekday[d]) }
    }

    private func hourText(_ hour: Int) -> String {
        guard let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) else {
            return ChatStatsEngine.hourLabel(hour)
        }
        return date.formatted(.dateTime.hour())
    }

    private func weekdayText(_ index: Int) -> String {
        let names = Calendar.current.weekdaySymbols
        return names.indices.contains(index) ? names[index] : ""
    }

    private func card<Content: View>(_ title: String, note: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).accessibilityAddTraits(.isHeader)
                if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(.secondary) }
            }
            content()
        }
        .kitCard(padding: 16)
    }
}

/// Simple wrapping chips using the iOS 16 Layout protocol.
struct CVChipFlow: View {
    let items: [CVCount]

    var body: some View {
        CVFlowLayout(spacing: 8) {
            ForEach(items) { item in
                HStack(spacing: 4) {
                    Text(item.name).font(.subheadline.weight(.medium))
                    Text("\(item.count)").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Kit.tint, in: Capsule())
            }
        }
    }
}

struct CVFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 320
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX
        var y: CGFloat = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}
