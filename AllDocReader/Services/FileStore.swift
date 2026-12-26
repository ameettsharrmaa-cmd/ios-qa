import Foundation

/// Where the app keeps files. Everything lives in the app's Documents folder:
/// `Opened` (copies of files the user picked), `DocOffice` (generated files, the Android "Exports" folder)
/// and `Downloads` (the Android public Downloads folder).
enum AppPaths {
    /// The Documents folder. Tests point this at a temporary folder.
    static var root: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]

    static let folderNames: [String] = ["Opened", "DocOffice", "Downloads"]

    private static func folder(_ name: String) -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static var openedDir: URL { folder("Opened") }
    static var exportsDir: URL { folder("DocOffice") }
    static var downloadsDir: URL { folder("Downloads") }

    /// A file in the generated-files folder (an existing one with this name is replaced).
    static func exportFile(_ name: String) -> URL {
        exportsDir.appendingPathComponent(name)
    }

    /// A scratch file for captures and scan pages.
    static func temporaryFile(_ name: String) -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("AllDocReader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    /// The path of a file below the Documents folder, or its full path when it is somewhere else.
    static func relativePath(of url: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        if path.hasPrefix(base + "/") { return String(path.dropFirst(base.count + 1)) }
        return path
    }

    static func url(forRelative path: String) -> URL {
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        return root.appendingPathComponent(path)
    }

    /// "name (2).ext" when "name.ext" is taken.
    static func uniqueURL(in folder: URL, name: String) -> URL {
        var candidate = folder.appendingPathComponent(name)
        let base = PDFTools.baseName(name)
        let ext = (name as NSString).pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: candidate.path) {
            let next = ext.isEmpty ? "\(base) (\(n))" : "\(base) (\(n)).\(ext)"
            candidate = folder.appendingPathComponent(next)
            n += 1
        }
        return candidate
    }

    static func now() -> String { String(Clock.nowMs()) }
}

enum FileStoreError: LocalizedError {
    case unreadable
    case renameFailed
    case deleteFailed

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Could not read file"
        case .renameFailed: return "Could not rename"
        case .deleteFailed: return "Could not delete"
        }
    }
}

/// File work behind the Home and Files screens (the Android FileExporter, MediaStoreScanner and MediaFileOps).
enum FileStore {
    struct Saved {
        let url: URL
        let displayName: String
    }

    /// Copies a picked file into the app's `Opened` folder and returns the copy.
    /// A file that already lies in the app's folders is used as it is.
    static func importFile(from source: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let base = AppPaths.root.standardizedFileURL.path
        if source.standardizedFileURL.path.hasPrefix(base + "/") { return source }
        let data: Data
        do { data = try Data(contentsOf: source) } catch { throw FileStoreError.unreadable }
        let target = AppPaths.uniqueURL(in: AppPaths.openedDir, name: source.lastPathComponent)
        try data.write(to: target, options: .atomic)
        return target
    }

    /// Writes a generated file into `Downloads`, which the Files app shows.
    static func saveToDownloads(fileName: String, data: Data) throws -> Saved {
        let target = AppPaths.uniqueURL(in: AppPaths.downloadsDir, name: fileName)
        try data.write(to: target, options: .atomic)
        return Saved(url: target, displayName: target.lastPathComponent)
    }

    /// The documents in the app's folders, newest first.
    static func scan() -> [DeviceFile] {
        var out: [DeviceFile] = []
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        for folder in [AppPaths.openedDir, AppPaths.exportsDir, AppPaths.downloadsDir] {
            let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                      options: [.skipsHiddenFiles])) ?? []
            for url in found {
                let format = DocFormat.fromName(url.lastPathComponent)
                if format == .unknown { continue }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isRegularFile == false { continue }
                let size: Int64 = Int64(values?.fileSize ?? 0)
                let modified: Int64 = Int64((values?.contentModificationDate ?? Date(timeIntervalSince1970: 0)).timeIntervalSince1970 * 1000)
                out.append(DeviceFile(url: url, name: url.lastPathComponent, format: format, size: size, modified: modified))
            }
        }
        return out.sorted { $0.modified > $1.modified }
    }

    /// Every file of the app's folders with one of these extensions, by name (pictures included).
    static func allFiles(extensions: [String]) -> [DeviceFile] {
        var out: [DeviceFile] = []
        for folder in [AppPaths.openedDir, AppPaths.exportsDir, AppPaths.downloadsDir] {
            let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for url in found where extensions.contains(url.pathExtension.lowercased()) {
                out.append(DeviceFile(url: url, name: url.lastPathComponent, format: DocFormat.fromName(url.lastPathComponent), size: 0, modified: 0))
            }
        }
        return out.sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    static func rename(_ url: URL, to newName: String) throws -> URL {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !name.contains("/") else { throw FileStoreError.renameFailed }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        if target.path == url.path { return url }
        guard !FileManager.default.fileExists(atPath: target.path) else { throw FileStoreError.renameFailed }
        do { try FileManager.default.moveItem(at: url, to: target) } catch { throw FileStoreError.renameFailed }
        return target
    }

    static func delete(_ url: URL) throws {
        do { try FileManager.default.removeItem(at: url) } catch { throw FileStoreError.deleteFailed }
    }

    static func humanSize(_ bytes: Int64) -> String {
        if bytes <= 0 { return "—" }
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    /// "5 minutes ago", "Yesterday" … for a time in milliseconds.
    static func relativeTime(_ ms: Int64, now: Int64 = Clock.nowMs()) -> String {
        if ms <= 0 { return "" }
        let seconds: Int64 = max((now - ms) / 1000, 0)
        if seconds < 60 { return "0 minutes ago" }
        let minutes = seconds / 60
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        let hours = minutes / 60
        if hours < 24 { return hours == 1 ? "1 hour ago" : "\(hours) hours ago" }
        let days = hours / 24
        if days == 1 { return "Yesterday" }
        if days < 7 { return "\(days) days ago" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }
}
