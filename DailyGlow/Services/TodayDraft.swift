import Foundation

/// Today's entry while it is being written. Lives above the tabs, so leaving the writing
/// screen never loses text. Nothing reaches the journal until Save, except a page left unsaved on an earlier day.
@MainActor
final class TodayDraft: ObservableObject {
    @Published var entry = Entry(day: Date())
    @Published private(set) var justSaved = false
    private var baseline: Entry?
    private var saveCount = 0
    /// Someone still writing shortly after midnight stays on the same page.
    private static let lateHours: TimeInterval = 4 * 3600

    var hasUnsavedChanges: Bool {
        guard let baseline else { return false }
        return entry != baseline
    }

    var canSave: Bool { entry.isMeaningful || entry.mood != nil || entry.photoFile != nil }

    /// Loads the entry for `now` (new day, or the journal changed) unless there is unsaved text.
    /// Text left from an earlier day is saved under that day first. Returns true when that page was turned.
    @discardableResult
    func refresh(from store: JournalStore, now: Date = Date()) -> Bool {
        if let old = baseline {
            // The same calendar day, also after a change of time zone.
            baseline?.day = store.placed(old).day
            let day = store.placed(entry).day
            if entry.day != day { entry.day = day }
        }
        let turning = hasUnsavedChanges
        if turning {
            guard isOver(entry.day, now, store.calendar) else { return false }
            if canSave, !store.save(entry) { return false }
            store.keepDraft(nil)
        }
        let fresh = store.draft(for: now)
        baseline = fresh
        entry = fresh
        return turning
    }

    private func isOver(_ day: Date, _ now: Date, _ calendar: Calendar) -> Bool {
        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { return false }
        return now.timeIntervalSince(next) >= Self.lateHours
    }

    /// Call when the app leaves the screen: iOS may close it without asking.
    func keep(in store: JournalStore) { store.keepDraft(hasUnsavedChanges ? entry : nil) }

    /// Brings back text that was unsaved when the app was closed. Call before `refresh`.
    func restore(from store: JournalStore) {
        guard !hasUnsavedChanges, let kept = store.keptDraft() else { return }
        baseline = store.entries.first { $0.id == kept.id } ?? Entry(id: kept.id, day: kept.day, prompt: kept.prompt, dayKey: kept.dayKey)
        entry = kept
    }

    /// Replaces the photo and removes one that never reached the journal.
    func setPhoto(_ file: String, in store: JournalStore) {
        if let old = entry.photoFile, old != baseline?.photoFile { store.removePhoto(old) }
        entry.photoFile = file
    }

    /// Returns false when nothing was saved; the text then stays in the draft.
    @discardableResult
    func save(to store: JournalStore, now: Date = Date()) -> Bool {
        guard canSave, store.save(entry) else { return false }
        store.keepDraft(nil)
        baseline = entry
        refresh(from: store, now: now)
        justSaved = true
        saveCount += 1
        let current = saveCount
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard let self, self.saveCount == current else { return }
            self.justSaved = false
        }
        return true
    }
}
