import Photos
import Foundation

/// Concrete repositories — the ONLY layer ViewModels talk to.
final class MediaRepository: MediaRepositoryProtocol {
    private let scanner = PhotoScanner()
    func requestAccess() async -> Bool { await scanner.requestAccess() }
    func fullScan(progress: @escaping (Int, Int) -> Void) async -> PhotoScanner.ScanResult {
        await scanner.fullScan(progress: progress)
    }
    func delete(assets: [PHAsset]) async throws { try await scanner.delete(assets: assets) }
}

final class VaultRepository: VaultRepositoryProtocol {
    private let service = VaultService()
    func items() async -> [VaultItem] { await service.items() }
    func importFile(_ source: URL, name: String) async throws { try await service.importFile(source, name: name) }
    func exportFile(_ item: VaultItem) async throws -> URL { try await service.exportFile(item) }
    func remove(item: VaultItem) async { await service.remove(item: item) }
}

final class CompressRepository: CompressRepositoryProtocol {
    private let service = VideoCompressService()
    func compress(asset: PHAsset, preset: CompressPreset) async -> CompressResult {
        await service.compress(asset: asset, preset: preset)
    }
    func saveToLibrary(url: URL, copyOf original: PHAsset) async -> Bool {
        await service.saveToLibrary(url: url, copyOf: original)
    }
}

/// Lightweight DI container
enum AppDI {
    static let media = MediaRepository()
    static let vault = VaultRepository()
    static let compress = CompressRepository()
}
