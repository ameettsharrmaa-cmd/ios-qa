import Foundation

/// Imported chats live in Application Support/ChatVault/Chats/<id>/ (meta.json, messages.json, media/),
/// written with complete file protection. Nothing leaves the device.
@MainActor
final class ChatStore: ObservableObject {
    @Published private(set) var chats: [CVChatMeta] = []
    let root: URL
    private var cache: [UUID: [CVMessage]] = [:]
    /// Reads in progress, so two screens asking for the same big chat share one decode.
    private var loading: [UUID: Task<[CVMessage], Never>] = [:]

    static let freeChatLimit = 1

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        root = directory ?? base.appendingPathComponent("ChatVault/Chats", isDirectory: true)
        if arguments.contains("-resetData") { try? FileManager.default.removeItem(at: root) }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        reload()
        if arguments.contains("-sampleData") && chats.isEmpty { seedSamples() }
    }

    func reload() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        chats = folders.compactMap { ChatFiles.read(CVChatMeta.self, from: $0.appendingPathComponent("meta.json")) }
            .map { withPhotoCount($0) }
            .sorted { $0.importedAt > $1.importedAt }
    }

    /// Chats saved by an older version have no photo count yet: count the files once and save it.
    private func withPhotoCount(_ meta: CVChatMeta) -> CVChatMeta {
        guard meta.photoCount == nil else { return meta }
        var m = meta
        m.photoCount = CVMediaLibrary.photoCount(in: mediaFolder(meta.id))
        try? ChatFiles.write(m, to: folder(meta.id).appendingPathComponent("meta.json"))
        return m
    }

    func meta(_ id: UUID) -> CVChatMeta? { chats.first { $0.id == id } }

    func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }

    func mediaFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("media", isDirectory: true) }

    func mediaURL(chat id: UUID, fileName: String?) -> URL? {
        guard let fileName else { return nil }
        let url = folder(id).appendingPathComponent("media").appendingPathComponent(fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func messages(for id: UUID) -> [CVMessage] {
        if let cached = cache[id] { return cached }
        let loaded = ChatFiles.read([CVMessage].self, from: folder(id).appendingPathComponent("messages.json")) ?? []
        cache[id] = loaded
        return loaded
    }

    /// Same as `messages(for:)`, but a chat that is not in memory yet is decoded off the main thread.
    func loadMessages(for id: UUID) async -> [CVMessage] {
        if let cached = cache[id] { return cached }
        if let running = loading[id] { return await running.value }
        let url = folder(id).appendingPathComponent("messages.json")
        let task = Task.detached(priority: .userInitiated) { () -> [CVMessage] in
            ChatFiles.read([CVMessage].self, from: url) ?? []
        }
        loading[id] = task
        let loaded = await task.value
        loading[id] = nil
        if meta(id) != nil { cache[id] = loaded }
        return loaded
    }

    func canImport(isPro: Bool) -> Bool { isPro || chats.count < Self.freeChatLimit }

    func importChat(from url: URL, title: String? = nil, me: String? = nil) async throws -> CVChatMeta {
        let root = self.root
        let id = UUID()
        let meta = try await Task.detached(priority: .userInitiated) {
            try ChatImporter.importFile(at: url, chatsRoot: root, id: id, titleOverride: title, meOverride: me)
        }.value
        reload()
        return meta
    }

    func update(_ id: UUID, _ change: (inout CVChatMeta) -> Void) {
        guard let i = chats.firstIndex(where: { $0.id == id }) else { return }
        var m = chats[i]
        change(&m)
        chats[i] = m
        try? ChatFiles.write(m, to: folder(id).appendingPathComponent("meta.json"))
    }

    func toggleFavorite(_ id: UUID) { update(id) { $0.isFavorite.toggle() } }

    func isStarred(_ id: UUID, message: Int) -> Bool { meta(id)?.starred.contains(message) ?? false }

    func toggleStar(_ id: UUID, message: Int) {
        update(id) { m in
            if let i = m.starred.firstIndex(of: message) { m.starred.remove(at: i) } else { m.starred.append(message) }
        }
    }

    func setMe(_ name: String?, for id: UUID) {
        update(id) { m in
            m.meName = name
            m.meConfirmed = true
        }
    }

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        update(id) { $0.title = String(t.prefix(80)) }
    }

    func delete(_ id: UUID) {
        try? FileManager.default.removeItem(at: folder(id))
        cache[id] = nil
        reload()
    }

    /// Chats are read again from disk when they are needed.
    func clearCache() { cache = [:] }

    func deleteAll() {
        for c in chats { try? FileManager.default.removeItem(at: folder(c.id)) }
        cache = [:]
        reload()
    }

    /// Starred messages across all chats, newest first.
    func starredHits() -> [CVSearchHit] {
        var out: [CVSearchHit] = []
        for c in chats where !c.starred.isEmpty {
            let all = messages(for: c.id)
            let set = Set(c.starred)
            for m in all where set.contains(m.id) {
                out.append(CVSearchHit(chatID: c.id, chatTitle: c.title, message: m))
            }
        }
        return out.sorted { $0.message.date > $1.message.date }
    }

    func searchAll(_ query: String) -> [CVSearchHit] {
        let all = chats.map { (meta: $0, messages: messages(for: $0.id)) }
        return ChatSearch.hits(in: all, query: query)
    }

    /// `searchAll` for the search screen: reading and matching happen off the main thread.
    func searchAllInBackground(_ query: String) async -> [CVSearchHit] {
        var all: [(meta: CVChatMeta, messages: [CVMessage])] = []
        for c in chats {
            let loaded = await loadMessages(for: c.id)
            if Task.isCancelled { return [] }
            all.append((meta: c, messages: loaded))
        }
        let everything = all
        return await Task.detached(priority: .userInitiated) { ChatSearch.hits(in: everything, query: query) }.value
    }

    /// `starredHits` with the chats read off the main thread first.
    func loadStarredHits() async -> [CVSearchHit] {
        for c in chats where !c.starred.isEmpty { _ = await loadMessages(for: c.id) }
        return starredHits()
    }

    func storageBytes() -> Int64 {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in e {
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            total += Int64(size)
        }
        return total
    }

    private func seedSamples() {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("chatvault-samples", isDirectory: true)
        for sample in SampleChats.writeArchives(to: temp) {
            _ = try? ChatImporter.importFile(at: sample.url, chatsRoot: root, titleOverride: sample.title, meOverride: sample.me)
            // Distinct import times keep the library order stable (Book Club first).
            Thread.sleep(forTimeInterval: 0.01)
        }
        try? FileManager.default.removeItem(at: temp)
        reload()
    }
}
