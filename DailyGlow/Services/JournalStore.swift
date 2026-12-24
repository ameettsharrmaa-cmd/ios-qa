import Foundation
import UIKit

/// Journal entries + custom affirmations, saved as JSON in Application Support (on-device only).
@MainActor
final class JournalStore: ObservableObject {
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var customAffirmations: [String] = []
    @Published private(set) var favoriteAffirmations: Set<String> = []
    /// Something the user must know: the journal couldn't be saved or opened.
    @Published var problem: String?

    private struct SaveFile: Codable {
        var entries: [Entry]
        var customAffirmations: [String]
        var favoriteAffirmations: [String]
    }

    private let dir: URL
    private var fileURL: URL { dir.appendingPathComponent("journal.json") }
    private var draftURL: URL { dir.appendingPathComponent("draft.json") }
    private(set) var calendar: Calendar
    /// True while the saved journal can't be read. Nothing is written then, so it is never overwritten.
    private var blocked = false

    init(directory: URL? = nil, calendar: Calendar = .current) {
        self.calendar = calendar
        if let directory {
            dir = directory
        } else {
            dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("DailyGlow", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") {
            try? FileManager.default.removeItem(at: fileURL)
            try? FileManager.default.removeItem(at: draftURL)
        }
        load()
        if args.contains("-sampleData") && entries.isEmpty { seedSample() }
    }

    /// Call when the app comes back: the iPhone may be in another time zone, or the journal readable again.
    /// Returns true when the journal could be read again.
    @discardableResult
    func wake(calendar now: Calendar = .current) -> Bool {
        let wasBlocked = blocked
        if now.timeZone != calendar.timeZone {
            calendar = now
            entries = entries.map { placed($0) }
        }
        if wasBlocked {
            problem = nil
            load()
        }
        return wasBlocked && !blocked
    }

    // MARK: Entries

    /// Puts an entry on its calendar day in the current time zone. Older entries without a key keep the day they show now.
    func placed(_ entry: Entry) -> Entry {
        var e = entry
        if let key = e.dayKey, let day = DayKey.date(key, calendar: calendar) {
            e.day = day
        } else {
            e.day = calendar.startOfDay(for: e.day)
            e.dayKey = DayKey.make(e.day, calendar: calendar)
        }
        return e
    }

    func entry(on date: Date) -> Entry? {
        let day = calendar.startOfDay(for: date)
        return entries.first { $0.day == day }
    }

    /// Today's entry, created (unsaved) with the daily prompt if it doesn't exist yet.
    func draft(for date: Date) -> Entry {
        entry(on: date) ?? placed(Entry(day: date, prompt: DailyPick.prompt(for: date, calendar: calendar)))
    }

    /// Returns false when the entry could not be written; the journal is then unchanged.
    @discardableResult
    func save(_ entry: Entry) -> Bool {
        var e = placed(entry)
        e.updatedAt = Date()
        let index = entries.firstIndex { $0.id == e.id } ?? entries.firstIndex { $0.day == e.day }
        let oldPhoto = index.flatMap { entries[$0].photoFile }
        let saved = commit {
            if let index { entries[index] = e } else { entries.append(e) }
            entries.sort { $0.day > $1.day }
        }
        if saved, let oldPhoto, oldPhoto != e.photoFile { removePhoto(oldPhoto) }
        return saved
    }

    func delete(_ entry: Entry) {
        let deleted = commit { entries.removeAll { $0.id == entry.id } }
        if deleted, let file = entry.photoFile { removePhoto(file) }
    }

    // MARK: Unsaved text

    /// Keeps unsaved text on disk, in case iOS closes the app in the background. Nil removes it.
    func keepDraft(_ entry: Entry?) {
        guard let entry else {
            // While nothing can be read, an earlier draft may still be waiting there.
            if !blocked { try? FileManager.default.removeItem(at: draftURL) }
            return
        }
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: draftURL, options: [.atomic, .completeFileProtection])
    }

    func keptDraft() -> Entry? {
        guard let data = try? Data(contentsOf: draftURL) else { return nil }
        return (try? JSONDecoder().decode(Entry.self, from: data)).map { placed($0) }
    }

    var meaningfulDays: Set<Date> { Set(entries.filter(\.isMeaningful).map(\.day)) }

    func currentStreak(today: Date = Date()) -> Int { Streak.current(days: meaningfulDays, today: today, calendar: calendar) }
    func longestStreak() -> Int { Streak.longest(days: meaningfulDays, calendar: calendar) }

    // MARK: Photos (Pro)

    func photoURL(_ file: String) -> URL { dir.appendingPathComponent(file) }

    func removePhoto(_ file: String) { try? FileManager.default.removeItem(at: photoURL(file)) }

    func savePhoto(_ data: Data) -> String? {
        // Downscale big photos so the journal stays small.
        let image = UIImage(data: data)
        let jpeg = image.flatMap { img -> Data? in
            let maxSide: CGFloat = 1600
            let scale = min(1, maxSide / max(img.size.width, img.size.height))
            let size = CGSize(width: img.size.width * scale, height: img.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1 // real pixels, not three times as many
            let resized = UIGraphicsImageRenderer(size: size, format: format).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            return resized.jpegData(compressionQuality: 0.8)
        } ?? data
        let name = "photo-\(UUID().uuidString).jpg"
        do {
            try jpeg.write(to: photoURL(name), options: [.atomic, .completeFileProtection])
            return name
        } catch {
            return nil
        }
    }

    // MARK: Affirmations

    /// Returns false when it could not be saved.
    @discardableResult
    func addAffirmation(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !customAffirmations.contains(t) else { return true }
        return commit { customAffirmations.insert(t, at: 0) }
    }

    func removeAffirmation(_ text: String) {
        commit {
            customAffirmations.removeAll { $0 == text }
            favoriteAffirmations.remove(text)
        }
    }

    func toggleFavorite(_ text: String) {
        let isFavorite = favoriteAffirmations.contains(text)
        commit {
            if isFavorite { favoriteAffirmations.remove(text) } else { favoriteAffirmations.insert(text) }
        }
    }

    // MARK: Persistence

    private func load() {
        blocked = false
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        guard let data = try? Data(contentsOf: fileURL) else {
            blocked = true
            problem = "Your journal can't be opened right now, so nothing new can be saved. Please close the app and open it again."
            return
        }
        guard let file = try? JSONDecoder().decode(SaveFile.self, from: data) else {
            blocked = !keepCopy()
            problem = blocked
                ? "Your journal can't be opened, and there is no space to keep a copy of it. Free up some storage on your iPhone, then open the app again."
                : "Your earlier journal couldn't be opened. A copy of it is kept on this iPhone, and new entries start a fresh journal."
            return
        }
        entries = file.entries.map { placed($0) }.sorted { $0.day > $1.day }
        customAffirmations = file.customAffirmations
        favoriteAffirmations = Set(file.favoriteAffirmations)
        // Fix the days of an older journal now, before the next journey.
        if file.entries.contains(where: { $0.dayKey == nil }) { _ = persist() }
    }

    /// Copies a journal that couldn't be read before anything overwrites it. Earlier copies are never replaced.
    private func keepCopy() -> Bool {
        let fm = FileManager.default
        for n in 1...50 {
            let copy = dir.appendingPathComponent(n == 1 ? "journal.json.unreadable" : "journal.json.unreadable\(n)")
            if fm.contentsEqual(atPath: copy.path, andPath: fileURL.path) { return true }
            if fm.fileExists(atPath: copy.path) { continue }
            return (try? fm.copyItem(at: fileURL, to: copy)) != nil
        }
        return false
    }

    /// Makes a change and writes it. When writing fails the change is undone and the user is told.
    @discardableResult
    private func commit(_ change: () -> Void) -> Bool {
        let old = (entries, customAffirmations, favoriteAffirmations)
        change()
        if persist() { return true }
        (entries, customAffirmations, favoriteAffirmations) = old
        problem = blocked
            ? "Your journal can't be opened right now, so this wasn't saved. Please close the app and open it again."
            : "This couldn't be saved. Check that your iPhone has free storage, then try again."
        return false
    }

    private func persist() -> Bool {
        guard !blocked else { return false }
        let file = SaveFile(entries: entries, customAffirmations: customAffirmations,
                            favoriteAffirmations: Array(favoriteAffirmations))
        guard let data = try? JSONEncoder().encode(file) else { return false }
        return (try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])) != nil
    }

    /// A week of example entries so screenshots and first-run QA show a lived-in journal.
    private func seedSample() {
        let samples: [([String], Mood, String)] = [
            (["Morning coffee on the balcony", "A long call with Mom", "Finishing my book"], .great, "Felt calm all day."),
            (["Sunny walk to work", "Lunch with Priya"], .good, ""),
            (["A tough meeting went better than expected"], .okay, "Proud I spoke up."),
            (["Fresh bread from the bakery", "My dog's excitement when I got home", "Early night"], .good, ""),
            (["Rain sounds while working"], .okay, ""),
            (["Weekend hike", "Friends' group chat", "Homemade pasta"], .great, "Best day this month."),
            (["Clean apartment"], .low, "Tired, but grateful for small things."),
        ]
        let today = calendar.startOfDay(for: Date())
        for (offset, sample) in samples.enumerated() {
            guard let day = calendar.date(byAdding: .day, value: -(offset + 1), to: today) else { continue }
            var e = Entry(day: day, prompt: DailyPick.prompt(for: day, calendar: calendar))
            e.gratitudes = sample.0 + Array(repeating: "", count: max(0, 3 - sample.0.count))
            e.mood = sample.1
            e.note = sample.2
            if offset == 1 || offset == 5 { e.photoFile = samplePhoto(evening: offset == 5) }
            entries.append(placed(e))
        }
        entries.sort { $0.day > $1.day }
        _ = persist()
    }

    /// Simple drawn landscape, so the sample journal also shows entries with a photo.
    private func samplePhoto(evening: Bool) -> String? {
        let size = CGSize(width: 900, height: 700)
        let day = UIColor(red: 0.67, green: 0.85, blue: 0.98, alpha: 1)
        let dusk = UIColor(red: 0.98, green: 0.80, blue: 0.62, alpha: 1)
        let green = UIColor(red: 0.30, green: 0.58, blue: 0.45, alpha: 1)
        let violet = UIColor(red: 0.35, green: 0.33, blue: 0.52, alpha: 1)
        let image = UIGraphicsImageRenderer(size: size).image { ctx in
            (evening ? dusk : day).setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            UIColor.white.setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: 560, y: 130, width: 150, height: 150))
            (evening ? violet : green).setFill()
            ctx.cgContext.fillEllipse(in: CGRect(x: -260, y: 430, width: 1000, height: 620))
            ctx.cgContext.fillEllipse(in: CGRect(x: 380, y: 500, width: 900, height: 500))
        }
        guard let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        return savePhoto(data)
    }
}
