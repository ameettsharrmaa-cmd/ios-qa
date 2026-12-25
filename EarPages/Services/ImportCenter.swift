import Foundation

/// Runs one import at a time in the background, with progress and cancel.
@MainActor
final class ImportCenter: ObservableObject {
    struct Failure: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    struct Added: Equatable {
        let bookID: UUID
        let needsScan: Bool
        let skippedFiles: Int
    }

    @Published private(set) var isRunning = false
    @Published private(set) var progress = 0.0
    @Published private(set) var name = ""
    @Published var failure: Failure?
    @Published var added: Added?

    private var worker: Task<EPDraft, Error>?

    func importFile(_ url: URL, into library: LibraryStore) {
        guard let staging = start(url.deletingPathExtension().lastPathComponent) else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        let report = progressReporter()
        let task = Task.detached(priority: .userInitiated) { () throws -> EPDraft in
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
                // "Open in" leaves a private copy in the app's Inbox.
                if url.deletingLastPathComponent().lastPathComponent == "Inbox" {
                    try? FileManager.default.removeItem(at: url)
                }
            }
            return try BookImporter.build(file: url, into: staging, progress: report)
        }
        finish(task, staging, library)
    }

    func importText(_ text: String, title: String, into library: LibraryStore) {
        guard let staging = start(title) else { return }
        let task = Task.detached(priority: .userInitiated) { () throws -> EPDraft in
            try BookImporter.build(text: text, title: title, kind: .pasted, into: staging)
        }
        finish(task, staging, library)
    }

    func cancel() { worker?.cancel() }

    private func start(_ title: String) -> URL? {
        guard !isRunning else {
            failure = Failure(title: "Another book is being added", message: "Wait until it is ready, then add this one.")
            return nil
        }
        guard let staging = try? LibraryStore.makeStagingDirectory() else {
            failure = Failure(title: "Not enough space", message: "Free up some storage on your iPhone and try again.")
            return nil
        }
        isRunning = true
        progress = 0
        name = title
        added = nil
        return staging
    }

    private func progressReporter() -> @Sendable (Double) -> Void {
        { [weak self] value in
            Task { @MainActor [weak self] in self?.progress = value }
        }
    }

    private func finish(_ task: Task<EPDraft, Error>, _ staging: URL, _ library: LibraryStore) {
        worker = task
        Task { [weak self] in
            do {
                let draft = try await task.value
                let book = try library.add(draft)
                self?.added = Added(bookID: book.id, needsScan: book.needsScan, skippedFiles: draft.skippedFiles)
            } catch is CancellationError {
                // The user stopped it; nothing to say.
            } catch let error as EPImportError {
                self?.failure = Failure(title: error.title, message: error.message)
            } catch {
                self?.failure = Failure(title: "This file couldn't be added",
                                        message: "Check that your iPhone has free storage, then try again.")
            }
            try? FileManager.default.removeItem(at: staging)
            self?.isRunning = false
            self?.worker = nil
        }
    }
}
