import SwiftUI

/// Home: today's prompt over the drawn sky, today's entry, the last seven days and the affirmation.
struct TodayView: View {
    @ObservedObject var draft: TodayDraft
    let write: () -> Void
    let open: (UUID) -> Void
    let showAffirmations: () -> Void
    @EnvironmentObject var store: JournalStore
    @State private var showSettings = false

    private var today: Date { Date() }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    Button(action: write) { TodayEntryCard(draft: draft) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("todayEntryButton")
                    WeekCard(today: today, write: write, open: open)
                    affirmationCard
                }
            }
            .padding(.bottom, 20)
        }
        .background(Kit.page.ignoresSafeArea())
        .clockStrip(Sky.top)
        .sheet(isPresented: $showSettings) { SettingsView() }
    }

    private var hero: some View {
        SkyHero {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(greeting).font(.headline)
                        Text(today.formatted(.dateTime.weekday(.wide).month(.wide).day())).font(.subheadline)
                    }
                    Spacer(minLength: 0)
                    settingsButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Today's prompt").font(.subheadline.weight(.semibold))
                    Text(draft.entry.prompt)
                        .font(.title.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("promptText")
                }
            }
        }
    }

    private var settingsButton: some View {
        Button { showSettings = true } label: { KitCircleIcon(systemName: "gearshape") }
            .buttonStyle(.plain)
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("settingsButton")
    }

    private var greeting: String {
        switch Calendar.current.component(.hour, from: today) {
        case 5..<12: return "Good morning"
        case 12..<17: return "Good afternoon"
        default: return "Good evening"
        }
    }

    private var affirmationCard: some View {
        Button(action: showAffirmations) {
            HStack(spacing: 13) {
                KitIconBox(systemName: "quote.opening", size: 42)
                Text(DailyPick.affirmation(for: today))
                    .font(.headline)
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens affirmations")
        .accessibilityIdentifier("affirmationText")
    }
}

/// Today's page: empty lines before writing, the entry itself afterwards.
struct TodayEntryCard: View {
    @ObservedObject var draft: TodayDraft
    @EnvironmentObject var store: JournalStore

    private var entry: Entry { draft.entry }
    private var isEmpty: Bool { !draft.canSave && entry.photoFile == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if isEmpty { emptyLines } else { content }
        }
        .foregroundStyle(Color.primary)
        .kitCard(padding: 18)
        .contentShape(Rectangle())
    }

    private var status: String {
        if draft.hasUnsavedChanges { return "Not saved yet" }
        if draft.justSaved { return "Saved — keep glowing!" }
        return isEmpty ? "I'm grateful for…" : "Today's entry"
    }

    private var header: some View {
        HStack(spacing: 8) {
            if draft.justSaved && !draft.hasUnsavedChanges {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Kit.blue).accessibilityHidden(true)
            }
            Text(status).font(.headline)
            Spacer(minLength: 0)
            if let mood = entry.mood {
                Text(mood.emoji).font(.title2).accessibilityLabel(mood.label)
            }
            Image(systemName: "pencil")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .accessibilityHidden(true)
        }
    }

    private var emptyLines: some View {
        VStack(spacing: 18) {
            ForEach(1..<4, id: \.self) { n in
                HStack(spacing: 12) {
                    NumberDot(number: n)
                    Capsule().fill(Kit.tint).frame(height: 8)
                        .padding(.trailing, CGFloat(n) * 26)
                }
            }
        }
        .padding(.vertical, 4)
        .accessibilityHidden(true)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let file = entry.photoFile {
                JournalPhoto(url: store.photoURL(file), maxSide: 1000)
                    .frame(height: 150)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            ForEach(Array(entry.filledGratitudes.enumerated()), id: \.offset) { i, text in
                HStack(alignment: .top, spacing: 12) {
                    NumberDot(number: i + 1)
                    Text(text).multilineTextAlignment(.leading).padding(.top, 3)
                    Spacer(minLength: 0)
                }
            }
            if !entry.note.isEmpty {
                Text(entry.note).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(3).multilineTextAlignment(.leading)
            }
        }
    }
}

struct NumberDot: View {
    let number: Int
    var body: some View {
        Text("\(number)")
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(Kit.blue)
            .frame(width: 28, height: 28)
            .background(Kit.tint, in: Circle())
            .accessibilityHidden(true)
    }
}

/// The last seven days with the real streak. Written days open their entry, today opens the writing screen.
struct WeekCard: View {
    let today: Date
    let write: () -> Void
    let open: (UUID) -> Void
    @EnvironmentObject var store: JournalStore

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Last 7 days").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                streakBadge
            }
            HStack(spacing: 0) {
                ForEach(MonthGrid.lastSevenDays(today: today), id: \.self) { day in
                    dayButton(day).frame(maxWidth: .infinity)
                }
            }
        }
        .kitCard(padding: 16)
    }

    private var streakBadge: some View {
        let streak = store.currentStreak(today: today)
        return HStack(spacing: 5) {
            Image(systemName: "flame.fill").accessibilityHidden(true)
            Text("\(streak)").monospacedDigit()
            Text("day streak")
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .foregroundStyle(Kit.blue)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Kit.tint, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("streakBadge")
    }

    @ViewBuilder private func dayButton(_ day: Date) -> some View {
        let entry = store.entry(on: day)
        let isToday = Calendar.current.isDate(day, inSameDayAs: today)
        let cell = WeekDayCell(day: day, written: entry?.isMeaningful ?? false, mood: entry?.mood, isToday: isToday)
        if isToday {
            Button(action: write) { cell }.buttonStyle(.plain)
        } else if let entry {
            Button { open(entry.id) } label: { cell }.buttonStyle(.plain)
        } else {
            cell
        }
    }
}

struct WeekDayCell: View {
    let day: Date
    let written: Bool
    let mood: Mood?
    let isToday: Bool

    var body: some View {
        VStack(spacing: 7) {
            Text(day.formatted(.dateTime.weekday(.narrow)))
                .font(.system(size: 13, weight: isToday ? .bold : .medium))
                .foregroundStyle(isToday ? Kit.blue : Color.secondary)
            ZStack {
                Circle().fill(written ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint))
                if isToday { Circle().stroke(Kit.blue, lineWidth: 2) }
                mark
            }
            .frame(width: 36, height: 36)
        }
        .frame(minWidth: 40, minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    @ViewBuilder private var mark: some View {
        if written {
            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
        } else if let mood {
            Text(mood.emoji).font(.system(size: 18))
        } else {
            Text(day.formatted(.dateTime.day())).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.secondary)
        }
    }

    private var spoken: String {
        let name = isToday ? "Today" : day.formatted(.dateTime.weekday(.wide).month(.wide).day())
        if written { return "\(name), written" }
        if let mood { return "\(name), \(mood.label)" }
        return "\(name), not written"
    }
}
