import Foundation
import AVFoundation

struct VaultItem: Identifiable, Hashable {
    var id: String { fileName }
    let fileName: String
    let sizeBytes: Int64
    let addedAt: Date

    /// Original name without the timestamp prefix added on import.
    var displayName: String {
        let parts = fileName.split(separator: "_", maxSplits: 1)
        return parts.count == 2 ? String(parts[1]) : fileName
    }

    /// Number for the next "item_N" name: one above the highest that is still in the vault.
    static func nextNumber(after items: [VaultItem]) -> Int {
        let used = items.compactMap { item -> Int? in
            let base = (item.displayName as NSString).deletingPathExtension
            return base.hasPrefix("item_") ? Int(base.dropFirst(5)) : nil
        }
        return (used.max() ?? 0) + 1
    }

    var isVideo: Bool {
        let ext = (fileName as NSString).pathExtension.lowercased()
        return ["mov", "mp4", "m4v", "avi", "3gp"].contains(ext)
    }
}

enum CompressPreset: String, CaseIterable, Identifiable {
    case hd720 = "720p — Smaller file"
    case fhd1080 = "1080p — Higher quality"
    var id: String { rawValue }
    var shortName: String { self == .hd720 ? "720p" : "1080p" }
    var detail: String { self == .hd720 ? "Smaller file" : "Higher quality" }
    var exportPreset: String {
        switch self {
        case .hd720: return AVAssetExportPreset1280x720
        case .fhd1080: return AVAssetExportPreset1920x1080
        }
    }
}

struct CompressResult {
    let outputURL: URL?
    let originalBytes: Int64
    let compressedBytes: Int64
    var error: String? = nil

    /// False when the new copy is no smaller, so it would only take more space.
    var worthSaving: Bool { originalBytes == 0 || compressedBytes < originalBytes }
}

enum AppLinks {
    /// Apple's standard EULA — accepted by App Review as Terms of Use.
    static let terms = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// TODO before submission: host docs/privacy.html and put its public URL here.
    static let privacy = URL(string: "https://digitalamit4.github.io/clearspace-legal/privacy.html")!
}

enum ByteFormat {
    static func string(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

enum Plural {
    static func items(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }
    static func groups(_ n: Int) -> String { n == 1 ? "1 group" : "\(n) groups" }
}
