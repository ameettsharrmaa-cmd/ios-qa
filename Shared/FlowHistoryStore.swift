import Foundation
import Combine

/// Dictation history as one JSON file in the App Group container, so the keyboard can read it.
@MainActor
final class FlowHistoryStore: ObservableObject {
    @Published private(set) var entries: [DictationEntry] = []
    let fileURL: URL
    static let maxEntries = 500
    /// The saved history exists but can't be read yet, so it must not be replaced.
    private var isLocked = false

    init(directory: URL? = nil) {
        let dir = directory ?? FlowShared.containerURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = Self.fileURL(in: dir)
        reload()
    }

    private func reload() {
        switch SavedFile<[DictationEntry]>(fileURL) {
        case .missing: isLocked = false
        case .locked: isLocked = true
        case .loaded(let list):
            isLocked = false
            entries = list.sorted { $0.created > $1.created }
        }
    }

    /// iOS can start the app before the iPhone was unlocked. Call this once files can be read.
    func reloadIfLocked() {
        guard isLocked else { return }
        let added = entries
        entries = []
        reload()
        entries = added + entries
        if !isLocked && !added.isEmpty { save() }
    }

    func add(_ entry: DictationEntry) {
        entries.insert(entry, at: 0)
        if entries.count > Self.maxEntries { entries = Array(entries.prefix(Self.maxEntries)) }
        save()
    }

    func update(_ entry: DictationEntry) {
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[i] = entry
        save()
    }

    func delete(_ id: UUID) {
        entries.removeAll { $0.id == id }
        save()
    }

    func clear() {
        entries = []
        save()
    }

    func entry(_ id: UUID) -> DictationEntry? { entries.first { $0.id == id } }

    func latest(_ n: Int) -> [DictationEntry] { Array(entries.prefix(max(0, n))) }

    private func save() {
        if isLocked { return reloadIfLocked() }
        Self.writeEntries(entries, to: fileURL)
    }

    // MARK: File helpers (no actor isolation: used by the keyboard and launch setup)

    nonisolated static func fileURL(in directory: URL) -> URL {
        directory.appendingPathComponent("history.json")
    }

    nonisolated static func readEntries(from url: URL) -> [DictationEntry] {
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([DictationEntry].self, from: data) else { return [] }
        return list.sorted { $0.created > $1.created }
    }

    nonisolated static func writeEntries(_ list: [DictationEntry], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? data.write(to: url, options: [.atomic])
    }
}
