import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import CoreTransferable

/// The picked photo or video as a file, so a long video is never loaded into memory.
struct PickedFile: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { try PickedFile(copying: $0.file) }
        FileRepresentation(importedContentType: .image) { try PickedFile(copying: $0.file) }
    }

    /// The file from Photos disappears right after it was handed over, so it is copied first.
    init(copying file: URL) throws {
        url = try VaultService.newWorkFolder().appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: url)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUnlessOpen], ofItemAtPath: url.path)
    }

    private init(photo: Data) throws {
        url = try VaultService.newWorkFolder().appendingPathComponent("photo")
        try photo.write(to: url, options: .completeFileProtectionUnlessOpen)
    }

    static func load(_ item: PhotosPickerItem) async -> PickedFile? {
        let file = try? await item.loadTransferable(type: PickedFile.self)
        if let file { return file }
        // Some photos are only offered as data. Videos are too big for this.
        let isVideo = item.supportedContentTypes.contains { $0.conforms(to: .movie) }
        guard !isVideo, let data = try? await item.loadTransferable(type: Data.self) else { return nil }
        return try? PickedFile(photo: data)
    }

    func discard() { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

@MainActor
final class VaultViewModel: ObservableObject {
    @Published var unlocked = false
    /// Why the vault did not open.
    @Published var lockMessage: String?
    @Published var items: [VaultItem] = []
    @Published var limitHit = false
    @Published var importing = false
    @Published var exporting = false
    /// The last item was added and checked.
    @Published var justAdded = false
    /// Something that went wrong, shown as an alert.
    @Published var problem: String?
    @Published var exportURL: URL?

    private let repo: VaultRepositoryProtocol
    static let freeLimit = 5

    init(repo: VaultRepositoryProtocol = AppDI.vault) {
        self.repo = repo
    }

    func unlock() {
        Task {
            switch await VaultService.authenticate() {
            case .unlocked:
                unlocked = true
                lockMessage = nil
                refresh()
            case .cancelled: lockMessage = nil
            case .noPasscode: lockMessage = "Set a passcode on your iPhone to use the vault."
            case .failed: lockMessage = "Couldn't unlock. Please try again."
            }
        }
    }

    func lock() {
        unlocked = false
        items = []
        justAdded = false
        clearExport()
    }

    func refresh() {
        Task {
            let found = await repo.items().sorted { $0.addedAt > $1.addedAt }
            if unlocked { items = found } // it can be locked by now
        }
    }

    func importPicked(_ pickerItem: PhotosPickerItem?, isPro: Bool) {
        guard let pickerItem, !importing else { return }
        if !isPro && items.count >= Self.freeLimit { limitHit = true; return }
        importing = true
        justAdded = false
        let number = VaultItem.nextNumber(after: items)
        ScreenAwake.begin()
        Task {
            defer { importing = false; ScreenAwake.end() }
            guard let picked = await PickedFile.load(pickerItem) else {
                problem = "This item could not be loaded from Photos, so it was not added. Check your internet connection and try again."
                return
            }
            defer { picked.discard() }
            let ext = picked.url.pathExtension.isEmpty
                ? pickerItem.supportedContentTypes.first?.preferredFilenameExtension ?? "dat"
                : picked.url.pathExtension.lowercased()
            do {
                try await repo.importFile(picked.url, name: "item_\(number).\(ext)")
                justAdded = unlocked
            } catch {
                problem = "This item was not added. Keep the original in Photos. " + Self.advice(for: error)
            }
            refresh()
        }
    }

    /// Decrypts to a temp file and exposes it for the share sheet ("Save Image", AirDrop, etc.).
    func export(_ item: VaultItem) {
        guard !exporting else { return }
        exporting = true
        Task {
            defer { exporting = false }
            do {
                exportURL = try await repo.exportFile(item)
                if !unlocked { clearExport() } // locked while it was being opened
            } catch {
                problem = "\(item.displayName) couldn't be opened. " + Self.advice(for: error)
            }
        }
    }

    static func advice(for error: Error) -> String {
        switch error {
        case VaultError.otherKey:
            return "It is damaged, or it was added on another iPhone and its key was not moved to this one."
        case VaultError.keyUnavailable:
            return "The vault key can't be read right now. Restart your iPhone and try again."
        case CocoaError.fileWriteOutOfSpace, POSIXError.ENOSPC:
            return "There isn't enough free space on this iPhone."
        default:
            return "Please try again."
        }
    }

    func clearExport() {
        // Each export has a folder of its own.
        if let exportURL { try? FileManager.default.removeItem(at: exportURL.deletingLastPathComponent()) }
        exportURL = nil
    }

    func remove(_ item: VaultItem) {
        Task { await repo.remove(item: item); refresh() }
    }
}
