import Foundation
import SwiftUI

/// On-device store: SQLite for names and text, `<folder>/audio/` for recordings.
/// The database keeps only the audio file name; the full path is rebuilt on read,
/// because iOS can move the app's folder between launches.
@MainActor
final class EntryStore: ObservableObject {
    /// All entries, newest first.
    @Published private(set) var entries: [Entry] = []

    let audioDir: URL
    private let database: EntryDatabase?
    /// Replaced in tests for fixed dates.
    var clock: () -> Int = { Format.nowMillis() }

    private static let columns = "id, name, type, text, audio_file, transcript, duration_ms, created_at, loop_enabled"

    /// `folder` holds `affirmations.db` and `audio/`. `inMemory` keeps the rows out of the file system (tests).
    init(folder: URL, inMemory: Bool = false) {
        let files = FileManager.default
        audioDir = folder.appendingPathComponent("audio", isDirectory: true)
        try? files.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let path: String = inMemory ? ":memory:" : folder.appendingPathComponent("affirmations.db").path
        database = try? EntryDatabase(path: path)
        reload()
    }

    /// The store the app runs on. Reads the launch arguments used by the tests.
    static func live() -> EntryStore {
        let folder = LaunchSetup.documents
        if LaunchSetup.resetData { LaunchSetup.wipe(folder) }
        let store = EntryStore(folder: folder)
        if LaunchSetup.sampleData && store.entries.isEmpty { SampleData.fill(store) }
        return store
    }

    var isUsable: Bool { database != nil }

    func entries(of type: EntryType?) -> [Entry] {
        guard let type else { return entries }
        return entries.filter { $0.type == type }
    }

    func entry(id: String) -> Entry? {
        entries.first { $0.id == id }
    }

    // MARK: Saving

    /// Moves the recording at `source` into the audio folder under a name made from the new id.
    @discardableResult
    func saveVoice(name: String, source: URL, durationMs: Int, transcript: String? = nil, createdAt: Int? = nil) -> Bool {
        let files = FileManager.default
        guard files.fileExists(atPath: source.path) else { return false }
        let id = UUID().uuidString.lowercased()
        let ext: String = source.pathExtension.isEmpty ? "m4a" : source.pathExtension
        let fileName = "\(id).\(ext)"
        let destination = audioDir.appendingPathComponent(fileName)
        if source.standardizedFileURL.path != destination.standardizedFileURL.path {
            do {
                try files.copyItem(at: source, to: destination)
            } catch {
                return false
            }
            // A leftover temporary file is harmless.
            try? files.removeItem(at: source)
        }
        let saved = insert(id: id, name: name, type: .voice, text: nil, audioFile: fileName, transcript: transcript,
                           durationMs: durationMs, createdAt: createdAt ?? clock())
        if !saved { try? files.removeItem(at: destination) }
        return saved
    }

    @discardableResult
    func saveWritten(name: String, text: String, createdAt: Int? = nil) -> Bool {
        insert(id: UUID().uuidString.lowercased(), name: name, type: .written, text: text, audioFile: nil,
               transcript: nil, durationMs: 0, createdAt: createdAt ?? clock())
    }

    /// A freeform dump: same shape as a written entry, with its own type.
    @discardableResult
    func saveDump(name: String, text: String, createdAt: Int? = nil) -> Bool {
        insert(id: UUID().uuidString.lowercased(), name: name, type: .dump, text: text, audioFile: nil,
               transcript: nil, durationMs: 0, createdAt: createdAt ?? clock())
    }

    private func insert(id: String, name: String, type: EntryType, text: String?, audioFile: String?,
                        transcript: String?, durationMs: Int, createdAt: Int) -> Bool {
        let sql = "INSERT INTO entries (\(EntryStore.columns)) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 0)"
        let values: [EntryDatabase.Value] = [
            .text(id), .text(name), .text(type.rawValue), .text(text), .text(audioFile), .text(transcript),
            .integer(durationMs), .integer(createdAt),
        ]
        return change(sql, values)
    }

    // MARK: Changing

    @discardableResult
    func setLoop(_ entry: Entry, enabled: Bool) -> Bool {
        change("UPDATE entries SET loop_enabled = ? WHERE id = ?", [.integer(enabled ? 1 : 0), .text(entry.id)])
    }

    @discardableResult
    func setTranscript(_ entry: Entry, transcript: String) -> Bool {
        change("UPDATE entries SET transcript = ? WHERE id = ?", [.text(transcript), .text(entry.id)])
    }

    /// Updates the title and/or the body.
    @discardableResult
    func updateContent(_ entry: Entry, name: String? = nil, text: String? = nil) -> Bool {
        if let name, let text {
            return change("UPDATE entries SET name = ?, text = ? WHERE id = ?", [.text(name), .text(text), .text(entry.id)])
        }
        if let name {
            return change("UPDATE entries SET name = ? WHERE id = ?", [.text(name), .text(entry.id)])
        }
        if let text {
            return change("UPDATE entries SET text = ? WHERE id = ?", [.text(text), .text(entry.id)])
        }
        return true
    }

    /// Removes the audio file first. If that fails the row stays, so nothing is left without its entry.
    @discardableResult
    func delete(_ entry: Entry) -> Bool {
        let files = FileManager.default
        if let path = entry.audioPath, files.fileExists(atPath: path) {
            do {
                try files.removeItem(atPath: path)
            } catch {
                return false
            }
        }
        return change("DELETE FROM entries WHERE id = ?", [.text(entry.id)])
    }

    // MARK: Counting

    func count() -> Int {
        guard let database else { return 0 }
        let rows = try? database.query("SELECT COUNT(*) FROM entries") { $0.integer(0) }
        return rows?.first ?? 0
    }

    /// Bytes used by the recordings.
    func onDeviceBytes() -> Int {
        guard let database else { return 0 }
        let names = (try? database.query("SELECT audio_file FROM entries WHERE audio_file IS NOT NULL") { $0.text(0) }) ?? []
        var total = 0
        for name in names {
            guard let name else { continue }
            let path = audioDir.appendingPathComponent(name).path
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            if let size = attributes?[.size] as? NSNumber { total += size.intValue }
        }
        return total
    }

    // MARK: Internals

    private func change(_ sql: String, _ values: [EntryDatabase.Value]) -> Bool {
        guard let database else { return false }
        do {
            try database.run(sql, values)
        } catch {
            return false
        }
        reload()
        return true
    }

    private func reload() {
        guard let database else {
            entries = []
            return
        }
        let folder = audioDir
        let sql = "SELECT \(EntryStore.columns) FROM entries ORDER BY created_at DESC, rowid DESC"
        let rows = try? database.query(sql) { row -> Entry in
            let audioFile: String? = row.text(4)
            let audioPath: String? = audioFile.map { folder.appendingPathComponent($0).path }
            return Entry(
                id: row.text(0) ?? "",
                name: row.text(1) ?? "",
                type: EntryType(rawValue: row.text(2) ?? "") ?? .written,
                text: row.text(3),
                audioPath: audioPath,
                transcript: row.text(5),
                durationMs: row.integer(6),
                createdAt: row.integer(7),
                loopEnabled: row.integer(8) == 1
            )
        }
        entries = rows ?? []
    }
}
