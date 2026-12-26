import Photos
import AVFoundation

actor VideoCompressService {

    func compress(asset: PHAsset, preset: CompressPreset) async -> CompressResult {
        let originalBytes = asset.fileSizeEstimate

        guard let avAsset = await requestAVAsset(for: asset) else {
            return CompressResult(outputURL: nil, originalBytes: originalBytes, compressedBytes: 0, error: "Cannot load video")
        }
        guard let session = AVAssetExportSession(asset: avAsset, presetName: preset.exportPreset) else {
            return CompressResult(outputURL: nil, originalBytes: originalBytes, compressedBytes: 0, error: "Export unsupported")
        }

        let out = FileManager.default.temporaryDirectory
            .appendingPathComponent("compressed_\(Int(Date().timeIntervalSince1970)).mp4")
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true

        await session.export()

        guard session.status == .completed else {
            return CompressResult(outputURL: nil, originalBytes: originalBytes, compressedBytes: 0,
                                  error: session.error?.localizedDescription ?? "Export failed")
        }
        let size = (try? out.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        return CompressResult(outputURL: out, originalBytes: originalBytes, compressedBytes: size)
    }

    private func requestAVAsset(for asset: PHAsset) async -> AVAsset? {
        await withCheckedContinuation { cont in
            let opts = PHVideoRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = true
            PHImageManager.default().requestAVAsset(forVideo: asset, options: opts) { av, _, _ in
                cont.resume(returning: av)
            }
        }
    }

    /// Save compressed file back to library, at the same date and place as the original.
    func saveToLibrary(url: URL, copyOf original: PHAsset) async -> Bool {
        (try? await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url)
            request?.creationDate = original.creationDate
            request?.location = original.location
            request?.isFavorite = original.isFavorite
        }) != nil
    }
}
