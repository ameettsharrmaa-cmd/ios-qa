import PDFKit
import UIKit

/// How strongly a PDF is made smaller.
enum CompressLevel: String, CaseIterable, Identifiable {
    case smallest
    case balanced
    case best

    var id: String { rawValue }

    var title: String {
        switch self {
        case .smallest: return "Smallest file"
        case .balanced: return "Balanced"
        case .best: return "Best quality"
        }
    }

    var detail: String {
        switch self {
        case .smallest: return "For mail and upload limits"
        case .balanced: return "Small, and easy to read"
        case .best: return "Good for printing"
        }
    }

    /// The longest side of a page picture, in pixels.
    var side: CGFloat {
        switch self {
        case .smallest: return 1240
        case .balanced: return 1650
        case .best: return 2200
        }
    }

    var quality: CGFloat {
        switch self {
        case .smallest: return 0.35
        case .balanced: return 0.5
        case .best: return 0.65
        }
    }
}

struct CompressResult {
    let url: URL
    let before: Int64
    let after: Int64

    var percentSmaller: Int {
        guard before > 0 else { return 0 }
        return max(0, Int((100.0 * Double(before - after) / Double(before)).rounded()))
    }
}

enum CompressError: LocalizedError, Equatable {
    case alreadySmall

    var errorDescription: String? { "This PDF is already as small as it gets" }
}

/// Makes a PDF smaller. The result is only handed over when it really is smaller than what went in.
/// Nothing here touches the screen: call it from a detached task.
struct PdfCompressor {
    let store: ImageStore

    /// Smaller by at least this share, or it is not worth a second file.
    private static let wanted = 0.95

    /// Compresses the pages of one of the app's documents.
    func compress(imageFiles: [URL], baseName: String, level: CompressLevel) throws -> CompressResult {
        let dir = try workFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let plain = dir.appendingPathComponent("plain.pdf")
        // The size that "Save PDF" gives, without the time for its text layer.
        try PdfService(store: store).createPdf(imageFiles: imageFiles, output: plain, textLayer: false)
        let before: Int64 = PdfCompressor.size(of: plain)
        let small = dir.appendingPathComponent("small.pdf")
        try write(count: imageFiles.count, level: level, to: small) { index in
            guard let image = UIImage(contentsOfFile: imageFiles[index].path) else { return nil }
            return (image, ImageFilters.pixelSize(of: image))
        }
        return try finish(small, before: before, baseName: baseName)
    }

    /// Compresses a PDF from Files. Two ways are tried: only its pictures made smaller, which keeps the text and
    /// links as they are, and every page redrawn as a picture with a searchable text layer.
    func compress(pdf input: URL, baseName: String, level: CompressLevel) throws -> CompressResult {
        guard let document = PDFDocument(url: input) else { throw PdfError.cannotOpen }
        if document.isLocked { throw PdfError.locked }
        if document.pageCount == 0 { throw PdfError.noPages }
        let before: Int64 = PdfCompressor.size(of: input)
        let dir = try workFolder()
        defer { try? FileManager.default.removeItem(at: dir) }

        let kept = dir.appendingPathComponent("kept.pdf")
        let options: [PDFDocumentWriteOption: Any] = [.saveImagesAsJPEGOption: true, .optimizeImagesForScreenOption: true]
        let keptSize: Int64 = document.write(to: kept, withOptions: options) ? PdfCompressor.size(of: kept) : .max

        let redrawn = dir.appendingPathComponent("redrawn.pdf")
        // A page that is written text, not a scan, stays text: redrawing it would only blur it.
        let hasText: Bool = (0..<document.pageCount).contains { index in
            (document.page(at: index)?.string ?? "").count > 200
        }
        var redrawnSize: Int64 = .max
        if !hasText || Double(keptSize) > Double(before) * 0.8 {
            try write(count: document.pageCount, level: level, to: redrawn) { index in
                guard let page = document.page(at: index) else { return nil }
                let shape: CGSize = FileImport.shownSize(of: page)
                guard let image = FileImport.image(of: page, side: level.side) else { return nil }
                return (image, shape)
            }
            redrawnSize = PdfCompressor.size(of: redrawn)
        }
        // The untouched text is worth a somewhat larger file.
        let useKept: Bool = Double(keptSize) <= Double(before) * PdfCompressor.wanted
            && Double(keptSize) <= Double(redrawnSize) * (hasText ? 2.0 : 1.1)
        return try finish(useKept ? kept : redrawn, before: before, baseName: baseName)
    }

    static func size(of url: URL) -> Int64 {
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attributes?[.size] as? NSNumber)?.int64Value ?? 0
    }

    /// "2.4 MB", "620 KB".
    static func sizeText(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// Writes one JPEG per page at the level's size. The page keeps its own measure (A4 stays A4).
    private func write(count: Int, level: CompressLevel, to output: URL,
                       page: (Int) -> (image: UIImage, shape: CGSize)?) throws {
        var pages: [(jpeg: Data, rect: CGRect)] = []
        for index in 0..<count {
            autoreleasepool {
                guard let source = page(index), source.shape.width >= 1, source.shape.height >= 1,
                      let jpeg = PdfCompressor.jpeg(source.image, level: level) else { return }
                pages.append((jpeg, CGRect(origin: .zero, size: source.shape)))
            }
        }
        // A page that cannot be read must not silently go missing.
        guard pages.count == count, !pages.isEmpty else { throw PdfError.noDecodablePages }
        let deadline = Date().addingTimeInterval(min(90, 15 + 3 * Double(count)))
        let data = PdfService.renderPDF(pageRects: pages.map { $0.rect }) { index, _ in
            autoreleasepool {
                guard let image = UIImage(data: pages[index].jpeg) else { return }
                image.draw(in: pages[index].rect)
                if Date() < deadline {
                    PdfService.drawTextLayer(of: image, in: pages[index].rect)
                }
            }
        }
        guard !data.isEmpty else { throw PdfError.cannotWrite }
        do {
            try data.write(to: output, options: [.atomic])
        } catch {
            throw PdfError.cannotWrite
        }
    }

    /// The picture on white, never larger than it was, as JPEG.
    private static func jpeg(_ image: UIImage, level: CompressLevel) -> Data? {
        let full: CGSize = ImageFilters.pixelSize(of: image)
        let longest: CGFloat = max(full.width, full.height)
        guard longest >= 1 else { return nil }
        let scale: CGFloat = min(1, level.side / longest)
        let size = CGSize(width: max(1, (full.width * scale).rounded()), height: max(1, (full.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        let small = UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return small.jpegData(compressionQuality: level.quality)
    }

    private func workFolder() throws -> URL {
        let dir = store.exportDir().appendingPathComponent("compress-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw PdfError.cannotWrite
        }
        return dir
    }

    private func finish(_ file: URL, before: Int64, baseName: String) throws -> CompressResult {
        let after: Int64 = PdfCompressor.size(of: file)
        guard after > 0 else { throw PdfError.cannotWrite }
        guard Double(after) <= Double(before) * PdfCompressor.wanted else { throw CompressError.alreadySmall }
        let target = store.exportDir().appendingPathComponent(PdfService.safeName(baseName) + ".pdf")
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: file, to: target)
        } catch {
            throw PdfError.cannotWrite
        }
        return CompressResult(url: target, before: before, after: after)
    }
}
