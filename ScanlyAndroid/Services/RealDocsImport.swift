import Foundation

/// The step every imported picture goes through before it becomes a page (photo picker and `-realDocs`).
enum PictureImport {
    /// JPEG bytes are kept; HEIC, PNG, WebP, GIF, BMP and TIFF are converted to JPEG. Nil = not a picture.
    static func prepared(_ data: Data) -> Data? {
        ImageStore.jpegBytes(from: data)
    }
}

/// `-realDocs` (tests on CI): every picture of the bundled `RealDocs` folder becomes its own document,
/// through the same steps as "Import images". The folder is not in the repository; without it nothing happens.
/// The app takes pictures only, so the PDFs and Office files next to them are left alone.
enum RealDocsImport {
    static let pictureExtensions: Set<String> = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "tif", "tiff", "heic"]

    /// The picture files, by name. They are in a `RealDocs` subfolder or flat among the app's resources.
    static func pictureFiles(in bundle: Bundle = .main) -> [URL] {
        guard let resources = bundle.resourceURL else { return [] }
        return pictureFiles(inFolder: resources)
    }

    static func pictureFiles(inFolder resources: URL) -> [URL] {
        let files = FileManager.default
        let sub = resources.appendingPathComponent("RealDocs", isDirectory: true)
        var isDir: ObjCBool = false
        let hasSub: Bool = files.fileExists(atPath: sub.path, isDirectory: &isDir) && isDir.boolValue
        let folder: URL = hasSub ? sub : resources
        let all: [URL] = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        let pictures = all.filter { url in
            let name = url.lastPathComponent
            if name.hasPrefix("AppIcon") || name.hasPrefix("LaunchImage") { return false }
            return pictureExtensions.contains(url.pathExtension.lowercased())
        }
        return pictures.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Returns the names of the documents that were made. The first file by name is the newest document.
    @MainActor
    @discardableResult
    static func run(into repo: DocRepository, files: [URL]? = nil) -> [String] {
        let list: [URL] = files ?? pictureFiles()
        let now = ScanFormat.nowMillis()
        var made: [String] = []
        for (index, url) in list.enumerated() {
            guard let raw = try? Data(contentsOf: url), let picture = PictureImport.prepared(raw) else { continue }
            let name = url.deletingPathExtension().lastPathComponent
            let created: Int64 = now - Int64(index) * 1000
            repo.createDocFromPictures([picture], source: "gallery", name: name, createdAt: created)
            made.append(name)
        }
        return made
    }
}
