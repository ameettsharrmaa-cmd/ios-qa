import Photos
import UIKit

/// Scans the photo library on-device and clusters similar photos by perceptual hash (dHash).
actor PhotoScanner {

    struct ScanResult {
        var similarGroups: [SimilarGroup] = []
        var screenshots: [PHAsset] = []
        var largeVideos: [PHAsset] = []
        var blurry: [PHAsset] = []
        var photosScanned = 0
        /// Photos looked at, including those with no readable copy on the iPhone.
        var photosTotal = 0
    }

    /// Hash distance (differing bits) below which two photos count as "similar".
    static let similarThreshold = Float(PerceptualHash.similarMaxBits) + 0.5
    /// Compare each photo with this many following photos (sorted by date).
    static let compareWindow = 60
    /// Photos taken further apart than this are never treated as similar.
    static let maxGapSeconds: TimeInterval = 3 * 60 * 60
    static let largeVideoBytes: Int64 = 50 * 1024 * 1024

    func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    func fullScan(progress: @escaping (Int, Int) -> Void) async -> ScanResult {
        var result = ScanResult()

        let imgOpts = PHFetchOptions()
        imgOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let images = PHAsset.fetchAssets(with: .image, options: imgOpts)

        var photos: [PHAsset] = []
        images.enumerateObjects { asset, _, _ in
            if asset.mediaSubtypes.contains(.photoScreenshot) {
                result.screenshots.append(asset)
            } else {
                photos.append(asset)
            }
        }
        result.screenshots.reverse() // newest first in the grid

        var printed: [(asset: PHAsset, hash: UInt64)] = []
        var blurryCandidates: [PHAsset] = []
        for (i, asset) in photos.enumerated() {
            if Task.isCancelled { break }
            if i % 10 == 0 || i == photos.count - 1 { progress(i + 1, photos.count) }
            guard let cg = await thumbnail(for: asset)?.cgImage else { continue }
            if let h = PerceptualHash.dHash(of: cg) { printed.append((asset, h)) }
            if let v = BlurDetector.variance(of: cg), BlurDetector.isBlurry(variance: v) {
                blurryCandidates.append(asset)
            }
        }
        result.photosScanned = printed.count
        result.photosTotal = photos.count

        let groups = SimilarityClusterer.cluster(
            count: printed.count,
            window: Self.compareWindow,
            threshold: Self.similarThreshold
        ) { i, j in
            // Similar shots are taken close together; never group photos hours apart.
            if let a = printed[i].asset.creationDate, let b = printed[j].asset.creationDate,
               abs(a.timeIntervalSince(b)) > Self.maxGapSeconds { return nil }
            return Float(PerceptualHash.distance(printed[i].hash, printed[j].hash))
        }
        result.similarGroups = groups.compactMap { indices in
            SimilarGroup(assets: indices.map { printed[$0].asset })
        }
        // Don't list a photo twice: similar-group members are handled in Similar Photos.
        let inGroups = Set(result.similarGroups.flatMap { $0.assets.map(\.localIdentifier) })
        result.blurry = Array(blurryCandidates.filter { !inGroups.contains($0.localIdentifier) }.reversed())

        let vidOpts = PHFetchOptions()
        vidOpts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let vids = PHAsset.fetchAssets(with: .video, options: vidOpts)
        vids.enumerateObjects { asset, _, _ in
            if asset.readFileSize() > Self.largeVideoBytes { result.largeVideos.append(asset) }
        }
        result.largeVideos.sort { $0.fileSizeEstimate > $1.fileSizeEstimate }
        for asset in result.similarGroups.flatMap(\.assets) + result.screenshots + result.blurry { asset.readFileSize() }
        return result
    }

    /// `.highQualityFormat` guarantees exactly one callback, so the continuation always resumes.
    /// iCloud-only photos are skipped (no network) and return nil.
    private func thumbnail(for asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { cont in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            opts.isSynchronous = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 160, height: 160),
                contentMode: .aspectFill,
                options: opts
            ) { img, _ in
                cont.resume(returning: img)
            }
        }
    }

    /// iOS shows its own "Allow ClearSpace to delete N photos?" confirmation.
    /// Deleted items go to Recently Deleted and can be recovered for 30 days.
    func delete(assets: [PHAsset]) async throws {
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(assets as NSArray)
        }
    }
}
