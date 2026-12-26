import SwiftUI
import Photos

@MainActor
final class DashboardViewModel: ObservableObject {
    @Published var scanning = false
    @Published var progress: Double = 0
    @Published var progressText = ""
    @Published var hasScanned = false
    @Published var similarGroups: [SimilarGroup] = []
    @Published var screenshots: [PHAsset] = []
    @Published var largeVideos: [PHAsset] = []
    @Published var blurry: [PHAsset] = []
    @Published var accessDenied = false
    /// Size and number of items in the last delete, for the result card.
    @Published var lastFreedBytes: Int64 = 0
    @Published var lastDeletedCount = 0
    @Published var photosScanned = 0
    @Published var photosTotal = 0
    @Published var access: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var storage = DeviceStorage.current()

    private let repo: MediaRepositoryProtocol
    private let quota = FreeQuota()
    private var scanTask: Task<Void, Never>?
    /// Deleted while a scan was running, so its result may still list them.
    private var deletedDuringScan: Set<String> = []

    init(repo: MediaRepositoryProtocol = AppDI.media) {
        self.repo = repo
    }

    var similarBytes: Int64 { similarGroups.reduce(0) { $0 + $1.reclaimableBytes } }
    var screenshotBytes: Int64 { screenshots.reduce(0) { $0 + $1.fileSizeEstimate } }
    var videoBytes: Int64 { largeVideos.reduce(0) { $0 + $1.fileSizeEstimate } }
    var blurryBytes: Int64 { blurry.reduce(0) { $0 + $1.fileSizeEstimate } }
    var reclaimableBytes: Int64 { similarBytes + screenshotBytes + videoBytes + blurryBytes }
    /// Every non-best photo across all similar groups (for "Clean All").
    var allSimilarExtras: [PHAsset] { similarGroups.flatMap(\.extras) }
    var freeDeletesLeft: Int { quota.remainingToday }
    var accessBlocked: Bool { access == .denied || access == .restricted }

    /// Called when the app comes back, because access can be changed in Settings.
    func refreshStatus() {
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        storage = DeviceStorage.current()
    }

    func dismissResult() {
        lastDeletedCount = 0
        lastFreedBytes = 0
    }

    func smartScan() {
        guard !scanning else { return }
        scanning = true
        progress = 0
        deletedDuringScan = []
        ScreenAwake.begin()
        progressText = "Preparing…"
        scanTask = Task {
            defer { ScreenAwake.end() }
            let allowed = await repo.requestAccess()
            access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard allowed else {
                accessDenied = true
                scanning = false
                return
            }
            let result = await repo.fullScan { done, total in
                Task { @MainActor in
                    self.progress = total > 0 ? Double(done) / Double(total) : 1
                    self.progressText = ScanText.progress(done: done, total: total)
                }
            }
            similarGroups = result.similarGroups
            screenshots = result.screenshots
            largeVideos = result.largeVideos
            blurry = result.blurry
            if !deletedDuringScan.isEmpty { removeLocally(deletedDuringScan) }
            photosScanned = result.photosScanned
            photosTotal = result.photosTotal
            storage = DeviceStorage.current()
            hasScanned = true
            scanning = false
            progressText = ""
        }
    }

    /// Returns false when the free allowance is used up and the paywall should be shown.
    func canDelete(_ count: Int, isPro: Bool) -> Bool {
        isPro || quota.allows(count)
    }

    /// Deletes via PhotoKit (iOS asks the user to confirm).
    @discardableResult
    func delete(assets: [PHAsset], isPro: Bool) async -> DeleteOutcome {
        guard !assets.isEmpty else { return .notDeleted }
        guard canDelete(assets.count, isPro: isPro) else { return .needsPro }
        let bytes = assets.reduce(Int64(0)) { $0 + $1.fileSizeEstimate }
        do {
            try await repo.delete(assets: assets)
        } catch {
            return .notDeleted // user tapped "Don't Allow" in the iOS dialog — not a paywall case
        }
        if !isPro { quota.record(assets.count) }
        let ids = Set(assets.map(\.localIdentifier))
        if scanning { deletedDuringScan.formUnion(ids) }
        removeLocally(ids)
        lastFreedBytes = bytes
        lastDeletedCount = assets.count
        storage = DeviceStorage.current()
        objectWillChange.send()
        return .deleted
    }

    private func removeLocally(_ ids: Set<String>) {
        screenshots.removeAll { ids.contains($0.localIdentifier) }
        largeVideos.removeAll { ids.contains($0.localIdentifier) }
        blurry.removeAll { ids.contains($0.localIdentifier) }
        similarGroups = similarGroups.compactMap { group in
            let kept = group.assets.filter { !ids.contains($0.localIdentifier) }
            return kept.count > 1 ? SimilarGroup(assets: kept) : nil
        }
    }
}

/// Keeps the screen on during long work: a locked iPhone stops it.
@MainActor
enum ScreenAwake {
    private static var users = 0
    static func begin() { users += 1; UIApplication.shared.isIdleTimerDisabled = true }
    static func end() { users -= 1; UIApplication.shared.isIdleTimerDisabled = users > 0 }
}

struct DeviceStorage {
    let total: Int64
    let available: Int64
    var used: Int64 { max(0, total - available) }
    var usedFraction: Double { total > 0 ? Double(used) / Double(total) : 0 }

    /// Disk-space API use is declared in PrivacyInfo.xcprivacy (reason 85F4.1: shown to the user).
    static func current() -> DeviceStorage {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
        return DeviceStorage(
            total: Int64(values?.volumeTotalCapacity ?? 0),
            available: values?.volumeAvailableCapacityForImportantUsage ?? 0
        )
    }
}
