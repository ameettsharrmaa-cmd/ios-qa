import Foundation
import Combine

enum DocStoreError: LocalizedError {
    case notFound
    case cannotOpen
    case nameTaken

    var errorDescription: String? {
        switch self {
        case .notFound: return "Document not found"
        case .cannotOpen: return "Cannot open URI"
        case .nameTaken: return "A document with that name already exists"
        }
    }
}

/// The list of documents and their files. Takes the place of the Android Room table `documents`
/// (`DocumentDao`, `DocumentRepositoryImpl`) and of the file handling in the view models.
///
/// The list is one JSON file; the files are in `<files>/documents/`, as in `filesDir/documents/` on Android.
@MainActor
final class DocumentStore: ObservableObject {
    @Published private(set) var documents: [DocItem] = []

    /// The folder that holds `documents/` (the app's Documents folder).
    let filesRoot: URL
    private let databaseURL: URL

    init(filesRoot: URL, databaseURL: URL) {
        self.filesRoot = filesRoot
        self.databaseURL = databaseURL
        load()
    }

    /// The store of the running app.
    static func live() -> DocumentStore {
        LaunchSetup.prepare()
        let store = DocumentStore(filesRoot: AppFolders.documents, databaseURL: AppFolders.database)
        if LaunchSetup.sampleData { SampleContent.fill(store) }
        return store
    }

    // MARK: Folders

    var documentsDir: URL {
        let url = filesRoot.appendingPathComponent(AppConstants.documentsFolder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func url(for item: DocItem) -> URL {
        filesRoot.appendingPathComponent(item.filePath)
    }

    static func relativePath(_ fileName: String) -> String {
        AppConstants.documentsFolder + "/" + fileName
    }

    // MARK: Table (the queries of DocumentDao)

    func getDocument(_ id: String) -> DocItem? {
        documents.first { $0.id == id }
    }

    /// `SELECT * FROM documents ORDER BY lastModified DESC`
    func getAllDocuments() -> [DocItem] {
        documents.sorted { $0.lastModified > $1.lastModified }
    }

    /// `WHERE fileName LIKE '%query%' ORDER BY lastModified DESC` (LIKE ignores the case of letters).
    func searchDocuments(_ query: String) -> [DocItem] {
        let needle = query.lowercased()
        return getAllDocuments().filter { $0.fileName.lowercased().contains(needle) }
    }

    func getDocumentsByType(_ type: DocFileType) -> [DocItem] {
        documents.filter { $0.fileType == type }
    }

    /// Insert, or replace the row with the same id.
    func insertDocument(_ item: DocItem) {
        if let index = documents.firstIndex(where: { $0.id == item.id }) {
            documents[index] = item
        } else {
            documents.append(item)
        }
        save()
    }

    func updateDocument(_ item: DocItem) {
        guard let index = documents.firstIndex(where: { $0.id == item.id }) else { return }
        documents[index] = item
        save()
    }

    func deleteDocument(_ id: String) {
        documents.removeAll { $0.id == id }
        save()
    }

    /// Opening a document sets its `lastModified` to now (Android `OpenDocumentUseCase`).
    func updateLastAccessed(_ id: String, now: Int64 = DocFormat.nowMillis()) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        documents[index].lastModified = now
        save()
    }

    func deleteAllDocuments() {
        documents.removeAll()
        save()
    }

    /// Loads the row and marks it as opened.
    func openDocument(_ id: String) -> DocItem? {
        guard getDocument(id) != nil else { return nil }
        updateLastAccessed(id)
        return getDocument(id)
    }

    // MARK: Files

    /// A row for a file that already is in `documents/`.
    func makeItem(fileName: String, type: DocFileType? = nil, knownSize: Int64 = 0) -> DocItem {
        let path = DocumentStore.relativePath(fileName)
        let url = filesRoot.appendingPathComponent(path)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        let diskSize = (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        let modified = (attributes?[.modificationDate] as? Date) ?? Date()
        return DocItem(id: JavaHash.id(forPath: path),
                       fileName: fileName,
                       fileType: type ?? DocFileType.detect(fileName),
                       size: knownSize > 0 ? knownSize : diskSize,
                       lastModified: Int64(modified.timeIntervalSince1970 * 1000),
                       filePath: path)
    }

    /// Copies a picked file into `documents/` and adds its row. Returns the saved file name.
    @discardableResult
    func importFile(from source: URL) throws -> DocItem {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        var name = source.lastPathComponent
        if name.isEmpty { name = "import_\(DocFormat.nowMillis())" }
        let destination = documentsDir.appendingPathComponent(name)
        if source.standardizedFileURL != destination.standardizedFileURL {
            // Copy next to the target first: a copy that fails half way never touches a file that is already there.
            let partial = documentsDir.appendingPathComponent(".import-" + UUID().uuidString)
            do {
                try FileManager.default.copyItem(at: source, to: partial)
                if FileManager.default.fileExists(atPath: destination.path) {
                    _ = try FileManager.default.replaceItemAt(destination, withItemAt: partial)
                } else {
                    try FileManager.default.moveItem(at: partial, to: destination)
                }
            } catch {
                try? FileManager.default.removeItem(at: partial)
                throw DocStoreError.cannotOpen
            }
        }
        let item = makeItem(fileName: name)
        insertDocument(item)
        return item
    }

    /// Saves bytes as a new file in `documents/` and adds its row.
    @discardableResult
    func addFile(data: Data, fileName: String) throws -> DocItem {
        let destination = documentsDir.appendingPathComponent(fileName)
        try data.write(to: destination, options: .atomic)
        let item = makeItem(fileName: fileName)
        insertDocument(item)
        return item
    }

    /// Adds the row for a file that was written into `documents/` (the camera photo).
    func registerLocalFile(named fileName: String) -> DocItem? {
        let url = documentsDir.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let item = makeItem(fileName: fileName)
        insertDocument(item)
        return item
    }

    /// A blank document of the given kind. The name gets the ending when it has none.
    func createDocument(name: String, type: DocFileType) throws -> DocItem {
        let ending = type == .docx ? ".docx" : ".txt"
        let finalName = name.lowercased().hasSuffix(ending) ? name : name + ending
        let file = documentsDir.appendingPathComponent(finalName)
        if FileManager.default.fileExists(atPath: file.path) { throw DocStoreError.nameTaken }
        if type == .docx {
            try DocxWriter.data(paragraphs: [DocxParagraph(text: "")]).write(to: file, options: .atomic)
        } else {
            try Data().write(to: file, options: .atomic)
        }
        var item = makeItem(fileName: finalName, type: type)
        // Ids come from the first file name and stay after a rename: a renamed document may still have this one.
        if let other = getDocument(item.id), other.filePath != item.filePath {
            item.id += "-" + UUID().uuidString
        }
        insertDocument(item)
        return item
    }

    /// Brings size and date of the row up to date after its file was written.
    func fileWasSaved(_ id: String) {
        guard let index = documents.firstIndex(where: { $0.id == id }) else { return }
        let fresh = makeItem(fileName: documents[index].fileName)
        documents[index].size = fresh.size
        documents[index].lastModified = fresh.lastModified
        save()
    }

    /// Removes the row and the file.
    func deleteDocumentAndFile(_ id: String) {
        let target = getDocument(id)
        deleteDocument(id)
        if let target { try? FileManager.default.removeItem(at: url(for: target)) }
    }

    /// Renames the file and the row. The id and the kind stay, as on Android.
    func renameDocument(_ id: String, to newName: String) -> Bool {
        guard let target = getDocument(id) else { return false }
        let oldURL = url(for: target)
        let newURL = oldURL.deletingLastPathComponent().appendingPathComponent(newName)
        do {
            try FileManager.default.moveItem(at: oldURL, to: newURL)
        } catch {
            return false
        }
        var changed = target
        changed.fileName = newName
        changed.filePath = DocumentStore.relativePath(newName)
        updateDocument(changed)
        return true
    }

    /// A free file name in `documents/`: "name.pdf", then "name (1).pdf", "name (2).pdf" ...
    func freeFileName(base: String, ending: String) -> String {
        var candidate = base + "." + ending
        var number = 1
        while FileManager.default.fileExists(atPath: documentsDir.appendingPathComponent(candidate).path) {
            candidate = "\(base) (\(number)).\(ending)"
            number += 1
        }
        return candidate
    }

    // MARK: Disk

    private func load() {
        guard let data = try? Data(contentsOf: databaseURL),
              let rows = try? JSONDecoder().decode([DocItem].self, from: data) else {
            documents = []
            return
        }
        documents = rows
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(documents) else { return }
        try? FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: databaseURL, options: .atomic)
    }
}

/// Where the app keeps its things.
enum AppFolders {
    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var database: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent(AppConstants.databaseName)
    }
}
