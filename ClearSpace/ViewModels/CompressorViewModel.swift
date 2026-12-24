import SwiftUI
import Photos

@MainActor
final class CompressorViewModel: ObservableObject {
    @Published var videos: [PHAsset] = []
    @Published var selected: PHAsset?
    @Published var preset: CompressPreset = .hd720
    @Published var running = false
    @Published var result: CompressResult?
    @Published var accessDenied = false
    @Published var loaded = false

    private let repo: CompressRepositoryProtocol

    init(repo: CompressRepositoryProtocol = AppDI.compress) {
        self.repo = repo
    }

    func loadVideos() {
        Task {
            guard await AppDI.media.requestAccess() else { accessDenied = true; loaded = true; return }
            accessDenied = false
            // Reading the sizes is slow in a big library, so not on the main thread.
            videos = await Task.detached { () -> [PHAsset] in
                let opts = PHFetchOptions()
                opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
                let fetch = PHAsset.fetchAssets(with: .video, options: opts)
                var out: [PHAsset] = []
                fetch.enumerateObjects { asset, _, _ in out.append(asset) }
                return out.sorted { $0.fileSizeEstimate > $1.fileSizeEstimate }
            }.value
            loaded = true
        }
    }

    func run() {
        guard let selected, !running else { return }
        running = true
        result = nil
        ScreenAwake.begin()
        Task {
            defer { ScreenAwake.end() }
            var res = await repo.compress(asset: selected, preset: preset)
            if let url = res.outputURL {
                if res.worthSaving, !(await repo.saveToLibrary(url: url, copyOf: selected)) {
                    res.error = "The copy couldn't be saved to Photos."
                }
                try? FileManager.default.removeItem(at: url)
            }
            result = res
            running = false
        }
    }
}
