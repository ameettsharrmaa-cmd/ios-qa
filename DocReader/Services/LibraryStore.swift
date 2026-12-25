import Foundation

/// The on-device library. Each file is copied into Application Support/DocReader/Files/<uuid>/<name>,
/// and the metadata (folders, tags, favourites, bookmarks, last position) lives in library.json.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var items: [DocItem] = []
    @Published private(set) var folders: [Folder] = []

    let baseDir: URL
    var filesDir: URL { baseDir.appendingPathComponent("Files", isDirectory: true) }
    private var metaURL: URL { baseDir.appendingPathComponent("library.json") }
    /// The saved list can't be opened at the moment. It must not be written over.
    private var blocked = false

    private struct Snapshot: Codable {
        var items: [DocItem]
        var folders: [Folder]
    }

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let fm = FileManager.default
        baseDir = directory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DocReader", isDirectory: true)
        if arguments.contains("-resetData") {
            try? fm.removeItem(at: baseDir)
            if directory == nil, let bundleID = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bundleID)
            }
        }
        try? fm.createDirectory(at: baseDir.appendingPathComponent("Files", isDirectory: true), withIntermediateDirectories: true)
        load()
        if arguments.contains("-sampleData") && items.isEmpty {
            SampleLibrary.seed(into: self)
        }
        #if DEBUG
        // UI tests: files to import at launch, one path per line.
        if directory == nil, let paths = ProcessInfo.processInfo.environment["QA_FILES"] {
            for path in paths.split(separator: "\n") { importFile(at: URL(fileURLWithPath: String(path))) }
        }
        #endif
    }

    // MARK: - Reading

    func item(_ id: UUID) -> DocItem? { items.first { $0.id == id } }

    func url(for item: DocItem) -> URL { filesDir.appendingPathComponent(item.fileName) }

    func count(in folderID: UUID) -> Int { items.filter { $0.folderID == folderID }.count }

    var totalBytes: Int64 { items.reduce(0) { $0 + $1.size } }

    // MARK: - Adding

    /// Copies a file (from Files, the share sheet or "Open in") into the library.
    @discardableResult
    func importFile(at source: URL) -> DocItem? {
        let kind = DocKind.detect(url: source)
        guard kind != .unknown else { return nil }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let id = UUID()
        let folder = filesDir.appendingPathComponent(id.uuidString, isDirectory: true)
        let name = Self.safeFileName(source.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: source, to: folder.appendingPathComponent(name))
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return register(id: id, name: name, title: source.deletingPathExtension().lastPathComponent, kind: kind)
    }

    /// Saves generated data (converted PDFs, sample files) as a new library file.
    @discardableResult
    func add(data: Data, fileName: String) -> DocItem? {
        let name = Self.safeFileName(fileName)
        let kind = DocKind.detect(fileExtension: (name as NSString).pathExtension)
        guard kind != .unknown else { return nil }
        let id = UUID()
        let folder = filesDir.appendingPathComponent(id.uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            try? FileManager.default.removeItem(at: folder)
            return nil
        }
        return register(id: id, name: name, title: (name as NSString).deletingPathExtension, kind: kind)
    }

    private func register(id: UUID, name: String, title: String, kind: DocKind) -> DocItem {
        let relative = "\(id.uuidString)/\(name)"
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = DocItem(id: id, fileName: relative, title: cleanTitle.isEmpty ? "Untitled" : cleanTitle, kind: kind,
                               size: Self.byteSize(at: filesDir.appendingPathComponent(relative)))
        items.append(item)
        persist()
        return item
    }

    // MARK: - Changing

    func delete(_ id: UUID) {
        guard let existing = self.item(id) else { return }
        try? FileManager.default.removeItem(at: url(for: existing).deletingLastPathComponent())
        items.removeAll { $0.id == id }
        persist()
    }

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let existing = item(id) else { return }
        // The stored file takes the new name too, so a shared or converted copy carries it.
        let old = url(for: existing), ext = old.pathExtension
        let hasExtension = ext.isEmpty || t.lowercased().hasSuffix("." + ext.lowercased())
        let newName = Self.safeFileName(hasExtension ? t : t + "." + ext)
        var relative = existing.fileName
        if newName != old.lastPathComponent,
           (try? FileManager.default.moveItem(at: old, to: old.deletingLastPathComponent().appendingPathComponent(newName))) != nil {
            let folder = (existing.fileName as NSString).deletingLastPathComponent
            relative = folder.isEmpty ? newName : folder + "/" + newName
        }
        update(id) { item in
            item.title = t
            item.fileName = relative
        }
    }

    func toggleFavorite(_ id: UUID) { update(id) { item in item.isFavorite.toggle() } }

    func toggleTag(_ tag: TagColor, on id: UUID) {
        update(id) { item in
            if let i = item.tags.firstIndex(of: tag) {
                item.tags.remove(at: i)
            } else {
                item.tags.append(tag)
                item.tags.sort { a, b in a.sortIndex < b.sortIndex }
            }
        }
    }

    func move(_ id: UUID, to folderID: UUID?) { update(id) { item in item.folderID = folderID } }

    func markOpened(_ id: UUID, at date: Date = Date()) { update(id) { item in item.lastOpened = date } }

    func savePosition(_ id: UUID, _ position: ReadingPosition) {
        guard self.item(id)?.position != position else { return }
        update(id) { item in item.position = position }
    }

    func addBookmark(_ id: UUID, label: String, at position: ReadingPosition) {
        let l = label.trimmingCharacters(in: .whitespacesAndNewlines)
        update(id) { item in item.bookmarks.append(Bookmark(label: l.isEmpty ? "Bookmark" : l, position: position)) }
    }

    func removeBookmarks(_ id: UUID, ids: Set<UUID>) {
        update(id) { item in item.bookmarks.removeAll { mark in ids.contains(mark.id) } }
    }

    // MARK: - Folders

    @discardableResult
    func createFolder(named name: String) -> Folder? {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let folder = Folder(name: t)
        folders.append(folder)
        folders.sort { a, b in a.name.localizedStandardCompare(b.name) == .orderedAscending }
        persist()
        return folder
    }

    func renameFolder(_ id: UUID, to name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let i = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[i].name = t
        persist()
    }

    /// Removes the folder only; its files move back to the top of the library.
    func deleteFolder(_ id: UUID) {
        folders.removeAll { $0.id == id }
        for i in items.indices where items[i].folderID == id { items[i].folderID = nil }
        persist()
    }

    // MARK: - Persistence

    private func update(_ id: UUID, _ change: (inout DocItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
        persist()
    }

    private func load() {
        let fm = FileManager.default
        blocked = false
        let content = try? Data(contentsOf: metaURL)
        if content == nil && fm.fileExists(atPath: metaURL.path) {
            blocked = true // the iPhone won't open it at the moment; the list itself is fine
            return
        }
        guard let data = content,
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            rebuild()
            return
        }
        items = snapshot.items.filter { fm.fileExists(atPath: filesDir.appendingPathComponent($0.fileName).path) }
        folders = snapshot.folders
    }

    /// Tries the list again and puts the files added since then with the old ones.
    private func openAgain() -> Bool {
        let newItems = items, newFolders = folders
        load()
        guard !blocked else { return false }
        let ids = Set(items.map(\.id)), folderIDs = Set(folders.map(\.id))
        items = newItems.filter { !ids.contains($0.id) } + items
        folders += newFolders.filter { !folderIDs.contains($0.id) }
        return true
    }

    /// The list of files is missing or damaged, but the files are still there: list them again, so the next save
    /// doesn't leave them behind unseen. The old list is kept beside the new one.
    private func rebuild() {
        let fm = FileManager.default
        items = []
        if fm.fileExists(atPath: metaURL.path) {
            let backup = baseDir.appendingPathComponent("library-old-\(Int(Date().timeIntervalSince1970)).json")
            try? fm.moveItem(at: metaURL, to: backup)
        }
        for name in (try? fm.contentsOfDirectory(atPath: filesDir.path)) ?? [] {
            let folder = filesDir.appendingPathComponent(name, isDirectory: true)
            guard let id = UUID(uuidString: name), let file = try? fm.contentsOfDirectory(atPath: folder.path).first else { continue }
            let url = folder.appendingPathComponent(file)
            let kind = DocKind.detect(url: url)
            guard kind != .unknown else { continue }
            items.append(DocItem(id: id, fileName: "\(name)/\(file)", title: (file as NSString).deletingPathExtension,
                                 kind: kind, size: Self.byteSize(at: url)))
        }
        if !items.isEmpty { persist() }
    }

    private func persist() {
        if blocked && !openAgain() { return }
        guard let data = try? JSONEncoder().encode(Snapshot(items: items, folders: folders)) else { return }
        try? data.write(to: metaURL, options: .atomic)
    }

    // MARK: - Helpers

    /// Keeps the extension, removes characters that aren't allowed in file names. Pure, tested.
    nonisolated static func safeFileName(_ raw: String) -> String {
        let cleaned = raw.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>"))
            .joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let ext = (cleaned as NSString).pathExtension
        var base = (cleaned as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty { base = "Document" }
        base = String(base.prefix(100))
        return ext.isEmpty ? base : "\(base).\(ext)"
    }

    /// File size, or the total size of a package (e.g. an older .pages bundle).
    nonisolated static func byteSize(at url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        if !isDir.boolValue {
            return Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var total: Int64 = 0
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let file as URL in e {
                total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return total
    }
}
