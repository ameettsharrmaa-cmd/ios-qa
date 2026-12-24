import SwiftUI
import UIKit

/// Journal: month calendar, then every entry (or only the photos).
struct JournalView: View {
    let write: () -> Void
    let open: (UUID) -> Void
    @EnvironmentObject var store: JournalStore
    @State private var photosOnly = false

    private var byMonth: [(String, [Entry])] {
        let groups = Dictionary(grouping: store.entries) { $0.day.formatted(.dateTime.month(.wide).year()) }
        return groups.sorted { ($0.value.first?.day ?? .distantPast) > ($1.value.first?.day ?? .distantPast) }
            .map { ($0.key, $0.value.sorted { $0.day > $1.day }) }
    }

    private var photoEntries: [Entry] { store.entries.filter { $0.photoFile != nil } }

    /// Photos in pairs, for a two-column grid made of list rows.
    private var photoRows: [[Entry]] {
        let all = photoEntries
        return stride(from: 0, to: all.count, by: 2).map { Array(all[$0..<min($0 + 2, all.count)]) }
    }

    var body: some View {
        List {
            PageTitle("Journal").glowRow()
            if store.entries.isEmpty {
                empty.glowRow()
            } else {
                CalendarCard(entries: store.entries, open: open).glowRow()
                stats.glowRow()
                if !photoEntries.isEmpty { filter.glowRow() }
                if photosOnly && !photoEntries.isEmpty { photoGrid } else { entryList }
            }
        }
        .glowList()
    }

    private var empty: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: "book", title: "Your journal is empty", message: "Every day you write shows up here.")
            Button(action: write) { Label("Write today's entry", systemImage: "pencil") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("emptyWriteButton")
        }
    }

    private var stats: some View {
        HStack(spacing: 10) {
            StatTile(icon: "book", value: "\(store.entries.count)", label: "Entries")
            StatTile(icon: "flame.fill", value: "\(store.currentStreak())", label: "Streak")
            StatTile(icon: "trophy", value: "\(store.longestStreak())", label: "Best streak")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("journalStats")
    }

    private var filter: some View {
        HStack(spacing: 8) {
            filterChip("All", photos: false)
            filterChip("Photos", photos: true)
            Spacer(minLength: 0)
        }
    }

    private func filterChip(_ title: String, photos: Bool) -> some View {
        Button { photosOnly = photos } label: {
            KitChip(title: title, selected: photosOnly == photos)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(photosOnly == photos ? .isSelected : [])
        .accessibilityIdentifier("filter-\(title)")
    }

    private var entryList: some View {
        ForEach(byMonth, id: \.0) { month, entries in
            KitSectionTitle(month).padding(.top, 6).glowRow()
            ForEach(entries) { entry in
                Button { open(entry.id) } label: { EntryRow(entry: entry) }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("entryRow")
                    .glowRow()
            }
            .onDelete { idx in idx.map { entries[$0] }.forEach(store.delete) }
        }
    }

    private var photoGrid: some View {
        ForEach(photoRows, id: \.first?.id) { row in
            HStack(spacing: 12) {
                ForEach(row) { entry in photoTile(entry) }
                if row.count == 1 { Color.clear.frame(maxWidth: .infinity) }
            }
            .glowRow()
        }
    }

    @ViewBuilder private func photoTile(_ entry: Entry) -> some View {
        if let file = entry.photoFile {
            Button { open(entry.id) } label: {
                JournalPhoto(url: store.photoURL(file))
                    .frame(maxWidth: .infinity)
                    .frame(height: 170)
                    .overlay(alignment: .bottomLeading) {
                        Text(entry.day.formatted(.dateTime.month().day()))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.45), in: Capsule())
                            .padding(10)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Photo, \(entry.day.formatted(.dateTime.month(.wide).day()))")
            .accessibilityIdentifier("photoTile")
        }
    }
}

/// One month. Written days are coloured by mood and open their entry.
struct CalendarCard: View {
    let entries: [Entry]
    let open: (UUID) -> Void
    @State private var month = MonthGrid.startOfMonth(Date())

    private var calendar: Calendar { .current }

    private var byDay: [Date: Entry] {
        Dictionary(entries.map { (calendar.startOfDay(for: $0.day), $0) }, uniquingKeysWith: { first, _ in first })
    }

    private var hasEarlier: Bool { entries.contains { $0.day < month } }
    private var hasLater: Bool { month < MonthGrid.startOfMonth(Date()) }

    var body: some View {
        VStack(spacing: 8) {
            header
            weekdays
            grid(byDay)
        }
        .kitCard(padding: 12)
    }

    private var header: some View {
        HStack {
            Text(month.formatted(.dateTime.month(.wide).year()))
                .font(.headline)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("calendarMonth")
            Spacer(minLength: 0)
            arrow("chevron.left", label: "Previous month", id: "previousMonth", enabled: hasEarlier, step: -1)
            arrow("chevron.right", label: "Next month", id: "nextMonth", enabled: hasLater, step: 1)
        }
    }

    private func arrow(_ icon: String, label: String, id: String, enabled: Bool, step: Int) -> some View {
        Button {
            month = calendar.date(byAdding: .month, value: step, to: month) ?? month
        } label: {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? Kit.blue : Color.secondary.opacity(0.35))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var weekdays: some View {
        HStack(spacing: 0) {
            ForEach(Array(MonthGrid.weekdaySymbols().enumerated()), id: \.offset) { _, symbol in
                Text(symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityHidden(true)
    }

    private func grid(_ written: [Date: Entry]) -> some View {
        VStack(spacing: 2) {
            ForEach(Array(MonthGrid.weeks(containing: month).enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                        cell(day, written: written).frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ day: Date?, written: [Date: Entry]) -> some View {
        if let day {
            if let entry = written[day] {
                Button { open(entry.id) } label: { CalendarDay(day: day, entry: entry) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(spoken(day, entry))
                    .accessibilityIdentifier("calendarEntry")
            } else {
                CalendarDay(day: day, entry: nil)
            }
        } else {
            Color.clear.frame(height: 44)
        }
    }

    private func spoken(_ day: Date, _ entry: Entry) -> String {
        let name = day.formatted(.dateTime.month(.wide).day())
        guard let mood = entry.mood else { return "\(name), entry" }
        return "\(name), entry, \(mood.label)"
    }
}

struct CalendarDay: View {
    let day: Date
    let entry: Entry?

    private var fill: Color {
        guard let entry else { return .clear }
        return entry.mood?.tint.opacity(0.26) ?? Kit.tint
    }

    var body: some View {
        let isToday = Calendar.current.isDateInToday(day)
        VStack(spacing: 0) {
            Text(day.formatted(.dateTime.day()))
                .font(.system(size: 14, weight: entry == nil ? .regular : .bold))
                .foregroundStyle(entry == nil ? Color.secondary : Color.primary)
            if let entry { mark(entry) }
        }
        .frame(width: 40, height: 42)
        .background(fill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if isToday { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Kit.blue, lineWidth: 2) }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func mark(_ entry: Entry) -> some View {
        if let mood = entry.mood {
            Text(mood.emoji).font(.system(size: 14))
        } else {
            Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Kit.blue)
        }
    }
}

struct EntryRow: View {
    let entry: Entry
    @EnvironmentObject var store: JournalStore

    var body: some View {
        HStack(spacing: 12) {
            dayBox
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.filledGratitudes.first ?? (entry.note.isEmpty ? "Mood check-in" : entry.note))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                Text(entry.filledGratitudes.count > 1 ? "+\(entry.filledGratitudes.count - 1) more" : entry.prompt)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let file = entry.photoFile {
                JournalPhoto(url: store.photoURL(file), maxSide: 200)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if let mood = entry.mood {
                Text(mood.emoji).font(.title2).accessibilityLabel(mood.label)
            }
        }
        .kitCard(padding: 12)
        .contentShape(Rectangle())
    }

    private var dayBox: some View {
        VStack(spacing: 0) {
            Text(entry.day.formatted(.dateTime.day())).font(.system(size: 19, weight: .bold)).foregroundStyle(Kit.blue)
            Text(entry.day.formatted(.dateTime.weekday(.abbreviated)))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.7)
        .frame(width: 46, height: 48)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

struct EntryDetailView: View {
    let entryID: UUID
    @EnvironmentObject var store: JournalStore

    private var entry: Entry? { store.entries.first { $0.id == entryID } }

    var body: some View {
        ScrollView {
            if let entry {
                VStack(alignment: .leading, spacing: 14) {
                    banner(entry)
                    if !entry.filledGratitudes.isEmpty { gratitudes(entry) }
                    if !entry.note.isEmpty { Text(entry.note).kitCard(padding: 16) }
                    photo(entry)
                }
                .padding(16)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(entry?.day.formatted(.dateTime.month().day()) ?? "Entry")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func banner(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(entry.day.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                    .font(.subheadline)
                Spacer(minLength: 0)
                if let mood = entry.mood {
                    Text("\(mood.emoji) \(mood.label)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(Kit.card, in: Capsule())
                }
            }
            Text(entry.prompt).font(.title3.bold()).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Sky.ink)
        .padding(.horizontal, 18)
        .padding(.top, 18)
        .padding(.bottom, 78)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { SkyScene(ground: 80) }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func gratitudes(_ entry: Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Grateful for").font(.headline)
            ForEach(Array(entry.filledGratitudes.enumerated()), id: \.offset) { i, text in
                HStack(alignment: .top, spacing: 12) {
                    NumberDot(number: i + 1)
                    Text(text).padding(.top, 3)
                }
            }
        }
        .kitCard(padding: 16)
    }

    @ViewBuilder private func photo(_ entry: Entry) -> some View {
        if let file = entry.photoFile, let image = UIImage(contentsOfFile: store.photoURL(file).path) {
            Image(uiImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .accessibilityLabel("Photo of the day")
                .accessibilityIdentifier("entryPhoto")
        }
    }
}
