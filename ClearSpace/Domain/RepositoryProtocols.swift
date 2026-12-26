import Photos
import Foundation

protocol MediaRepositoryProtocol {
    func requestAccess() async -> Bool
    func fullScan(progress: @escaping (Int, Int) -> Void) async -> PhotoScanner.ScanResult
    func delete(assets: [PHAsset]) async throws
}

protocol VaultRepositoryProtocol {
    func items() async -> [VaultItem]
    func importFile(_ source: URL, name: String) async throws
    func exportFile(_ item: VaultItem) async throws -> URL
    func remove(item: VaultItem) async
}

protocol CompressRepositoryProtocol {
    func compress(asset: PHAsset, preset: CompressPreset) async -> CompressResult
    func saveToLibrary(url: URL, copyOf original: PHAsset) async -> Bool
}
