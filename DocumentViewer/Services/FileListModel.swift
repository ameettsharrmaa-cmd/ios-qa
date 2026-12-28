import Foundation
import Combine
import UIKit

/// Port of `FileListViewModel`: the list with search and sort, import, rename, delete and the server sync.
@MainActor
final class FileListModel: ObservableObject {
    @Published private(set) var uiState: FileListUiState = .loading
    @Published private(set) var searchQuery = ""
    @Published private(set) var sortBy: SortOption = .recent
    @Published private(set) var message: String?
    @Published private(set) var isRefreshing = false
    @Published private(set) var isGuest = false

    private let store: DocumentStore
    private let session: SessionStore
    private let api: BackendAPI
    private var searchNumber = 0

    init(store: DocumentStore, session: SessionStore, api: BackendAPI) {
        self.store = store
        self.session = session
        self.api = api
        isGuest = session.isGuest()
        loadFiles()
    }

    var files: [DocItem] {
        if case .success(let documents) = uiState { return documents }
        return []
    }

    // MARK: List

    /// Shows the list again: all documents in the chosen order, or the search result.
    func loadFiles() {
        isGuest = session.isGuest()
        if searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            uiState = .success(FileListModel.sortDocuments(store.getAllDocuments(), sortBy))
        } else {
            // The search result keeps the order of the table (newest first), as on Android.
            uiState = .success(store.searchDocuments(searchQuery))
        }
    }

    /// The list follows the typed text after 300 ms without typing.
    func onSearchQueryChanged(_ query: String) {
        searchQuery = query
        searchNumber += 1
        let number = searchNumber
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(AppConstants.searchDebounceMs) * 1_000_000)
            guard let self, self.searchNumber == number else { return }
            self.loadFiles()
        }
    }

    func onSortChanged(_ option: SortOption) {
        sortBy = option
        if case .success(let documents) = uiState {
            uiState = .success(FileListModel.sortDocuments(documents, option))
        }
    }

    static func sortDocuments(_ documents: [DocItem], _ sortBy: SortOption) -> [DocItem] {
        switch sortBy {
        case .recent: return documents.sorted { $0.lastModified > $1.lastModified }
        case .name: return documents.sorted { $0.fileName < $1.fileName }
        case .size: return documents.sorted { $0.size > $1.size }
        }
    }

    func refreshFiles() { loadFiles() }

    func consumeMessage() { message = nil }

    func show(_ text: String) { message = text }

    // MARK: Delete, rename

    func deleteDocument(_ id: String) {
        store.deleteDocumentAndFile(id)
        loadFiles()
    }

    func renameDocument(_ id: String, newName: String) {
        if store.renameDocument(id, to: newName) {
            loadFiles()
        } else {
            message = "Rename failed"
        }
    }

    // MARK: Server

    /// With a login: asks the server for its documents and reports how many it has. Guests are told to log in.
    func syncWithServer() async {
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            if session.hasServerAccess() {
                guard let token = session.bearer() else {
                    message = "Not logged in"
                    return
                }
                let response = try await api.getDocuments(token: token)
                if response.isSuccessful {
                    let count = response.body?.count ?? 0
                    message = "Server reports \(count) documents"
                } else {
                    message = "Sync failed (\(response.code))"
                }
            } else if session.isGuest() {
                message = "Login required for cloud sync"
            }
            loadFiles()
        } catch {
            message = "Sync error: \(error.localizedDescription)"
        }
    }

    private func uploadToServer(_ item: DocItem) async {
        guard session.hasServerAccess(), let token = session.bearer() else { return }
        guard let data = try? Data(contentsOf: store.url(for: item)) else { return }
        do {
            let response = try await api.uploadDocument(token: token, fileName: item.fileName, data: data)
            if !response.isSuccessful {
                message = "Server upload failed (\(response.code))"
            }
        } catch {
            message = "Server upload error: \(error.localizedDescription)"
        }
    }

    // MARK: Import

    /// One file from the Files picker or from another app.
    func importFile(_ url: URL) async {
        do {
            let item = try store.importFile(from: url)
            await uploadToServer(item)
            message = "Imported \(item.fileName)"
            loadFiles()
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }

    /// Files that come with the app (the test documents): the same copy-and-add as a picked file, no upload,
    /// no message.
    func importBundled(_ urls: [URL]) {
        for url in urls { _ = try? store.importFile(from: url) }
        loadFiles()
    }

    /// Several files, one after the other.
    func importMultipleFiles(_ urls: [URL]) async {
        var imported = 0
        for (index, url) in urls.enumerated() {
            message = "Importing \(index + 1) of \(urls.count)…"
            if let item = try? store.importFile(from: url) {
                await uploadToServer(item)
                imported += 1
            }
        }
        message = "Imported \(imported) of \(urls.count) files"
        loadFiles()
    }

    /// A picture from the photo picker, saved as `import_<time>.<ending>`.
    func importImageData(_ data: Data, ending: String) async {
        do {
            let item = try store.addFile(data: data, fileName: "import_\(DocFormat.nowMillis()).\(ending)")
            await uploadToServer(item)
            message = "Imported \(item.fileName)"
            loadFiles()
        } catch {
            message = "Import failed: \(error.localizedDescription)"
        }
    }

    /// The camera photo: saved as `scan_<time>.jpg` in the documents folder and added to the list.
    func addScan(_ image: UIImage) async {
        let name = "scan_\(DocFormat.nowMillis()).jpg"
        let url = store.documentsDir.appendingPathComponent(name)
        guard let data = image.jpegData(compressionQuality: 0.9), (try? data.write(to: url, options: .atomic)) != nil else {
            message = "File not found"
            return
        }
        await registerLocalFile(named: name)
    }

    /// Adds a file that already is in the documents folder.
    func registerLocalFile(named name: String) async {
        guard let item = store.registerLocalFile(named: name) else {
            message = "File not found"
            return
        }
        await uploadToServer(item)
        message = "Added \(item.fileName)"
        loadFiles()
    }

    func logout() {
        session.clearAuth()
    }
}
