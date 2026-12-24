import SwiftUI
import Charts

struct InsightsView: View {
    @EnvironmentObject var store: JournalStore
    @EnvironmentObject var pro: ProStore
    @State private var showPaywall = false

    private var points: [MoodStats.Point] { MoodStats.lastDays(14, entries: store.entries, today: Date()) }

    private var topWords: [(String, Int)] {
        Themes.top(from: store.entries.flatMap(\.filledGratitudes), limit: 5)
    }

    private var thingsNoted: Int { store.entries.reduce(0) { $0 + $1.filledGratitudes.count } }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                PageTitle("Insights")
                tiles
                moodCard
                themesCard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
        .background(Kit.page.ignoresSafeArea())
        .clockStrip(Kit.page)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    private var tiles: some View {
        HStack(spacing: 10) {
            StatTile(icon: "flame.fill", value: "\(store.currentStreak())", label: "Current streak")
            StatTile(icon: "trophy", value: "\(store.longestStreak())", label: "Best streak")
            StatTile(icon: "heart", value: "\(thingsNoted)", label: "Things noted")
        }
    }

    private var moodCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Mood, last 14 days").font(.headline)
                Spacer(minLength: 0)
                if let avg = MoodStats.average(points), pro.isPro {
                    Text("Avg \(String(format: "%.1f", avg))").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            ZStack {
                chart
                    .frame(height: 200)
                    .blur(radius: pro.isPro ? 0 : 8)
                    .accessibilityIdentifier("moodChart")
                if !pro.isPro { unlock }
            }
        }
        .kitCard(padding: 16)
    }

    private var chart: some View {
        Chart(points) { p in
            if let m = p.mood {
                LineMark(x: .value("Day", p.day, unit: .day), y: .value("Mood", m))
                    .interpolationMethod(.catmullRom)
                    .foregroundStyle(Kit.sky)
                PointMark(x: .value("Day", p.day, unit: .day), y: .value("Mood", m))
                    .foregroundStyle(Self.color(m))
            }
        }
        .chartYScale(domain: 1...5)
        .chartYAxis {
            AxisMarks(values: [1, 2, 3, 4, 5]) { v in
                AxisValueLabel { Text(Mood(rawValue: v.as(Int.self) ?? 3)?.emoji ?? "") }
            }
        }
    }

    private static func color(_ mood: Int) -> Color { Mood(rawValue: mood)?.tint ?? Kit.blue }

    private var unlock: some View {
        Button { showPaywall = true } label: {
            Label("Unlock mood insights", systemImage: "lock.fill")
                .font(.headline)
                .foregroundStyle(.white)
                .padding(.horizontal, 20)
                .frame(minHeight: 50)
                .background(Kit.blue, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("unlockInsightsButton")
    }

    private var themesCard: some View {
        let top = topWords
        let most = max(top.first?.1 ?? 1, 1)
        return VStack(alignment: .leading, spacing: 14) {
            Text("What you're most grateful for").font(.headline)
            if top.isEmpty {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "text.magnifyingglass", solid: false)
                    Text("Write a few entries to see your themes.").font(.subheadline).foregroundStyle(.secondary)
                }
            } else {
                ForEach(top, id: \.0) { word, count in
                    ThemeBar(word: word, count: count, most: most)
                }
            }
        }
        .kitCard(padding: 16)
    }
}

/// One word with a bar showing how often it was noted.
struct ThemeBar: View {
    let word: String
    let count: Int
    let most: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(word.capitalized).font(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
                Text("\(count)×").font(.subheadline).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(count), total: Double(most)).tint(Kit.blue).accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Most frequent meaningful words across gratitude items. Pure and unit-tested.
enum Themes {
    static let stopWords: Set<String> = [
        "the", "a", "an", "and", "or", "my", "to", "of", "in", "on", "for", "with", "at", "from", "i", "me", "is",
        "was", "it", "that", "this", "when", "got", "get", "so", "very", "today", "day", "after", "about", "our",
        "your", "his", "her", "their", "we", "us", "be", "by", "up", "than", "then", "as", "went", "better", "expected",
    ]

    static func top(from texts: [String], limit: Int) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for t in texts {
            let words = t.lowercased().split { !$0.isLetter }.map(String.init)
            for w in Set(words) where w.count > 2 && !stopWords.contains(w) { counts[w, default: 0] += 1 }
        }
        return counts.filter { $0.value > 1 }
            .sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map { ($0.key, $0.value) }
    }
}
