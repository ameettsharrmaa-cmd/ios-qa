import Foundation

/// Translations in one JSON file on this iPhone.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var entries: [TranslationEntry] = []   // newest first
    private let fileURL: URL
    /// The saved history exists but can't be read yet, so it must not be replaced.
    private var isLocked = false

    init(directory: URL? = nil) {
        let folder = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PocketLingua", isDirectory: true)
        fileURL = folder.appendingPathComponent("history.json")
        if directory == nil && AppFlags.resetData { try? FileManager.default.removeItem(at: folder) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        load()
        if directory == nil && AppFlags.sampleData && entries.isEmpty {
            entries = Self.samples()
            save()
        }
    }

    func entry(_ id: UUID) -> TranslationEntry? { entries.first { $0.id == id } }

    func add(_ entry: TranslationEntry) {
        entries.insert(entry, at: 0)
        save()
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].isFavorite.toggle()
        save()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    /// Favorites stay.
    func clearHistory() {
        entries.removeAll { !$0.isFavorite }
        save()
    }

    /// Free shows the newest entries. Older ones are kept, not deleted, and return with Pro.
    func visible(isPro: Bool) -> [TranslationEntry] {
        isPro ? entries : Array(entries.prefix(FreePlan.historyLimit))
    }

    var favorites: [TranslationEntry] { entries.filter { $0.isFavorite } }

    func hiddenCount(isPro: Bool) -> Int { isPro ? 0 : max(0, entries.count - FreePlan.historyLimit) }

    /// iOS can start the app while the iPhone is locked. Call this once files can be read again.
    func reloadIfLocked() {
        guard isLocked else { return }
        let added = entries
        entries = []
        load()
        entries = added + entries
        if !isLocked && !added.isEmpty { save() }
    }

    private func load() {
        switch SavedFile<[TranslationEntry]>(fileURL) {
        case .missing: isLocked = false
        case .locked: isLocked = true
        case .loaded(let list):
            isLocked = false
            entries = list
        }
    }

    private func save() {
        if isLocked { return reloadIfLocked() }
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    private static func samples() -> [TranslationEntry] {
        let now = Date()
        return [
            TranslationEntry(createdAt: now.addingTimeInterval(-600), kind: .text, sourceID: "en", targetID: "es",
                             sourceText: "Could we sit outside?", targetText: "¿Podemos sentarnos afuera?", isFavorite: true),
            TranslationEntry(createdAt: now.addingTimeInterval(-5_400), kind: .voice, sourceID: "en", targetID: "fr",
                             sourceText: "Where is the museum?", targetText: "Où est le musée ?"),
            TranslationEntry(createdAt: now.addingTimeInterval(-93_600), kind: .photo, sourceID: "de", targetID: "en",
                             sourceText: "Ausgang", targetText: "Exit"),
        ]
    }
}
