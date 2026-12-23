import Foundation

/// Reads one of the app's JSON files without putting what is in it at risk.
enum SavedFile<Value: Decodable> {
    case missing
    /// The file is there, but iOS doesn't let the app read it yet (the iPhone is locked). Never save over it.
    case locked
    case loaded(Value)

    init(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path) else { self = .missing; return }
        guard let data = try? Data(contentsOf: url) else { self = .locked; return }
        if let value = try? JSONDecoder().decode(Value.self, from: data) { self = .loaded(value); return }
        // Keep an unreadable file under another name instead of overwriting it.
        let stamp = Int(Date().timeIntervalSince1970)
        let name = url.deletingPathExtension().lastPathComponent
        let backup = url.deletingLastPathComponent().appendingPathComponent("\(name)-unreadable-\(stamp).json")
        let moved = (try? FileManager.default.moveItem(at: url, to: backup)) != nil
        self = moved ? .missing : .locked
    }
}
