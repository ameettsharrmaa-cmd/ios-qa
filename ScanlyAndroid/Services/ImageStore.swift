import Foundation
import UIKit

/// Owns the app's file layout: Documents/docs/<docId>/page_*.jpg, Documents/signatures, Caches/exports.
final class ImageStore: @unchecked Sendable {
    let root: URL
    let cache: URL

    init(root: URL? = nil, cache: URL? = nil) {
        let files = FileManager.default
        self.root = root ?? files.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.cache = cache ?? files.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }

    var databaseFile: URL { root.appendingPathComponent("scanly.json") }

    private func made(_ dir: URL) -> URL {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func docDir(_ docId: Int64) -> URL {
        made(root.appendingPathComponent("docs", isDirectory: true).appendingPathComponent("\(docId)", isDirectory: true))
    }

    /// Path of a new page file, relative to `root`.
    func newPagePath(_ docId: Int64) -> String {
        _ = docDir(docId)
        let millis: Int64 = ScanFormat.nowMillis()
        let random: Int = Int.random(in: 0...99999)
        return "docs/\(docId)/page_\(millis)_\(random).jpg"
    }

    func url(for relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    /// Writes picked or scanned picture bytes as a JPEG page file. False when the bytes are no picture.
    @discardableResult
    func writePage(_ data: Data, to relativePath: String) -> Bool {
        guard let jpeg = ImageStore.jpegBytes(from: data) else { return false }
        do {
            try jpeg.write(to: url(for: relativePath), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    /// JPEG bytes are kept as they are; any other picture format is converted to JPEG.
    static func jpegBytes(from data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        if data.count > 2 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8 { return data }
        return ImageFilters.jpegData(ImageFilters.upright(image))
    }

    func deleteDocDir(_ docId: Int64) {
        let dir = root.appendingPathComponent("docs", isDirectory: true).appendingPathComponent("\(docId)", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
    }

    func exportDir() -> URL {
        made(cache.appendingPathComponent("exports", isDirectory: true))
    }

    func signatureFile() -> URL {
        made(root.appendingPathComponent("signatures", isDirectory: true)).appendingPathComponent("signature.png")
    }

    var hasSignature: Bool {
        FileManager.default.fileExists(atPath: signatureFile().path)
    }

    /// Removes everything the app has stored.
    func wipe() {
        let files = FileManager.default
        try? files.removeItem(at: databaseFile)
        try? files.removeItem(at: root.appendingPathComponent("docs", isDirectory: true))
        try? files.removeItem(at: root.appendingPathComponent("signatures", isDirectory: true))
        try? files.removeItem(at: cache.appendingPathComponent("exports", isDirectory: true))
    }
}
