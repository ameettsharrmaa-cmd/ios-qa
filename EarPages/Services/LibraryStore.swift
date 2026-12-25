import Foundation

/// The on-device library: Application Support/EarPages/Books/<id>/ holds each book's chapters and cover,
/// library.json holds titles, positions and bookmarks.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var books: [EPBook] = []
    /// Something the user must know: the library couldn't be saved or opened.
    @Published var problem: String?

    let baseDir: URL
    private var booksDir: URL { baseDir.appendingPathComponent("Books", isDirectory: true) }
    private var metaURL: URL { baseDir.appendingPathComponent("library.json") }
    private var saveTask: Task<Void, Never>?
    /// True while library.json can't be read. Nothing is written then, so it is never overwritten.
    private var blocked = false
    /// The place in a book is saved every few seconds; a full iPhone is reported once, not every time.
    private var warned = false

    init(directory: URL? = nil, arguments: [String] = ProcessInfo.processInfo.arguments) {
        let fm = FileManager.default
        baseDir = directory ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("EarPages", isDirectory: true)
        if arguments.contains("-resetData") {
            try? fm.removeItem(at: baseDir)
            if directory == nil, let bundleID = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: bundleID)
            }
        }
        let isFirstRun = !fm.fileExists(atPath: metaURL.path)
        try? fm.createDirectory(at: booksDir, withIntermediateDirectories: true)
        load()
        if isFirstRun {
            if arguments.contains("-sampleData") { SampleBooks.seed(into: self) } else { SampleBooks.addWelcome(to: self) }
            saveNow()
        }
    }

    // MARK: - Reading

    func book(_ id: UUID?) -> EPBook? {
        guard let id else { return nil }
        return books.first { $0.id == id }
    }

    func folder(_ id: UUID) -> URL { booksDir.appendingPathComponent(id.uuidString, isDirectory: true) }

    func coverURL(_ book: EPBook) -> URL? {
        book.hasCover ? folder(book.id).appendingPathComponent(BookImporter.coverFile) : nil
    }

    func chapterURL(_ book: EPBook, _ index: Int) -> URL? {
        guard book.chapters.indices.contains(index) else { return nil }
        return folder(book.id).appendingPathComponent(book.chapters[index].file)
    }

    nonisolated static func readChapter(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: - Adding

    nonisolated static func makeStagingDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("EarPages-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func add(_ draft: EPDraft) throws -> EPBook {
        var book = EPBook(title: draft.title.isEmpty ? "Untitled" : draft.title, author: draft.author, kind: draft.kind,
                          language: draft.language)
        book.chapters = draft.chapters
        book.hasCover = draft.hasCover
        book.scanPages = draft.scanPages
        try FileManager.default.moveItem(at: draft.directory, to: folder(book.id))
        books.append(book)
        guard write() else {
            // Not in the saved list means gone after a restart, so don't pretend it was added.
            books.removeAll { $0.id == book.id }
            try? FileManager.default.removeItem(at: folder(book.id))
            throw CocoaError(.fileWriteUnknown)
        }
        return book
    }

    /// Swaps in the chapters made from a scan's recognized pages.
    func finishScan(_ id: UUID, with result: ScanResult) throws {
        guard let old = book(id) else { return }
        let target = folder(id)
        for chapter in result.chapters {
            let destination = target.appendingPathComponent(chapter.file)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: result.directory.appendingPathComponent(chapter.file), to: destination)
        }
        update(id) { book in
            book.chapters = result.chapters
            book.position = result.position
            book.scanPages = 0
            book.language = book.language ?? result.language
            for i in book.bookmarks.indices where i < result.bookmarks.count {
                book.bookmarks[i].position = result.bookmarks[i]
            }
        }
        let kept = Set(result.chapters.map(\.file))
        guard write() else {
            // Keep the scan and its finished pages, so the user can try again.
            update(id) { $0 = old }
            let before = Set(old.chapters.map(\.file))
            for file in kept where !before.contains(file) {
                try? FileManager.default.removeItem(at: target.appendingPathComponent(file))
            }
            throw CocoaError(.fileWriteUnknown)
        }
        for chapter in old.chapters where !kept.contains(chapter.file) {
            try? FileManager.default.removeItem(at: target.appendingPathComponent(chapter.file))
        }
        try? FileManager.default.removeItem(at: target.appendingPathComponent(BookImporter.scanFile))
        try? FileManager.default.removeItem(at: ScanReader.cacheDirectory(in: target))
    }

    // MARK: - Changing

    func delete(_ id: UUID) {
        books.removeAll { $0.id == id }
        saveNow()
        try? FileManager.default.removeItem(at: folder(id))
    }

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        update(id) { $0.title = t }
        saveNow()
    }

    func toggleFavorite(_ id: UUID) {
        update(id) { $0.isFavorite.toggle() }
        saveNow()
    }

    func markPlayed(_ id: UUID, at date: Date = Date()) {
        update(id) { $0.lastPlayed = date }
        saveSoon()
    }

    func savePosition(_ id: UUID, _ position: EPPosition) {
        guard let book = self.book(id), book.position != position else { return }
        update(id) { $0.position = ReadingProgress.clamp($0.chapters, position) }
        saveSoon()
    }

    func addBookmark(_ id: UUID, at position: EPPosition, snippet: String) {
        update(id) { $0.bookmarks.append(EPBookmark(position: position, snippet: snippet)) }
        saveNow()
    }

    func removeBookmark(_ id: UUID, _ bookmarkID: UUID) {
        update(id) { book in book.bookmarks.removeAll { $0.id == bookmarkID } }
        saveNow()
    }

    private func update(_ id: UUID, _ change: (inout EPBook) -> Void) {
        guard let i = books.firstIndex(where: { $0.id == id }) else { return }
        change(&books[i])
    }

    // MARK: - Persistence

    /// The position changes with every sentence; write it at most every few seconds.
    private func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    @discardableResult
    func saveNow() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        if write() {
            warned = false
            return true
        }
        if !warned {
            warned = true
            problem = "Your last changes couldn't be saved. Check that your iPhone has free storage."
        }
        return false
    }

    private func write() -> Bool {
        guard !blocked, let data = try? JSONEncoder().encode(books) else { return false }
        return (try? data.write(to: metaURL, options: .atomic)) != nil
    }

    /// Call when the app comes back: a library that couldn't be read may be readable now.
    func retryLoading() {
        guard blocked else { return }
        problem = nil
        load()
    }

    private func load() {
        blocked = false
        warned = false
        guard FileManager.default.fileExists(atPath: metaURL.path) else { return }
        let data = try? Data(contentsOf: metaURL)
        if let data, let saved = try? JSONDecoder().decode([EPBook].self, from: data) {
            books = saved.filter { FileManager.default.fileExists(atPath: folder($0.id).path) }
            return
        }
        // Never overwrite a file that couldn't be read.
        if data != nil, keepCopy() {
            problem = "Your library couldn't be opened. A copy of the list is kept on this iPhone. Please add your books again."
        } else {
            blocked = true
            warned = true
            problem = "Your library can't be opened right now, so nothing new can be saved. Check that your iPhone has free storage, then open the app again."
        }
    }

    /// Earlier copies are never replaced.
    private func keepCopy() -> Bool {
        let fm = FileManager.default
        for n in 1...50 {
            let copy = baseDir.appendingPathComponent(n == 1 ? "library-damaged.json" : "library-damaged\(n).json")
            if fm.contentsEqual(atPath: copy.path, andPath: metaURL.path) { return true }
            if fm.fileExists(atPath: copy.path) { continue }
            return (try? fm.copyItem(at: metaURL, to: copy)) != nil
        }
        return false
    }

    /// Space used by all books. Slow for big libraries, so call it off the main thread.
    nonisolated static func size(of directory: URL) -> Int64 {
        var total: Int64 = 0
        let keys: [URLResourceKey] = [.fileSizeKey]
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else { return 0 }
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}
