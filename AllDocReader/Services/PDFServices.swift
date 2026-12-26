import Foundation
import PDFKit
import UIKit

enum PDFOpenError: LocalizedError {
    case unreadable
    case locked
    case empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Could not open file"
        case .locked: return "This PDF is locked with a password."
        case .empty: return "This PDF has no pages."
        }
    }
}

enum PDFOpen {
    /// Opens a PDF or says why not. A locked file is reported as locked.
    static func document(_ url: URL) throws -> PDFDocument {
        guard let document = PDFDocument(url: url) else { throw PDFOpenError.unreadable }
        if document.isLocked { throw PDFOpenError.locked }
        guard document.pageCount > 0 else { throw PDFOpenError.empty }
        return document
    }

    static func document(_ data: Data) throws -> PDFDocument {
        guard let document = PDFDocument(data: data) else { throw PDFOpenError.unreadable }
        if document.isLocked { throw PDFOpenError.locked }
        guard document.pageCount > 0 else { throw PDFOpenError.empty }
        return document
    }

    /// Page size in points as it is shown (a page turned by 90° or 270° swaps its sides).
    static func displaySize(of page: PDFPage) -> CGSize {
        let bounds = page.bounds(for: .mediaBox)
        if page.rotation % 180 != 0 { return CGSize(width: bounds.height, height: bounds.width) }
        return bounds.size
    }

    /// A page as a picture, `width` pixels wide, on white.
    static func image(of page: PDFPage, width: CGFloat) -> UIImage {
        let points = displaySize(of: page)
        let scale: CGFloat = max(width, 1) / max(points.width, 1)
        let pixels = CGSize(width: max(1, (points.width * scale).rounded()), height: max(1, (points.height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: pixels, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: pixels))
            let cg = context.cgContext
            cg.translateBy(x: 0, y: pixels.height)
            cg.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: cg)
        }
    }

    /// Height / width of a page as it is shown.
    static func aspect(of page: PDFPage) -> CGFloat {
        let size = displaySize(of: page)
        return max(size.height, 1) / max(size.width, 1)
    }
}

/// PDF text search: the text of each page is read once and kept, then searched.
final class PDFTextSearcher {
    private var document: PDFDocument?
    private var pageTexts: [String]?

    @discardableResult
    func open(_ url: URL) throws -> Int {
        close()
        let opened = try PDFOpen.document(url)
        document = opened
        return opened.pageCount
    }

    /// Pages containing `query` (case-insensitive), in order.
    func search(_ query: String) -> [SearchHit] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty, let document else { return [] }
        let texts: [String]
        if let cached = pageTexts {
            texts = cached
        } else {
            var all: [String] = []
            for index in 0..<document.pageCount { all.append(document.page(at: index)?.string ?? "") }
            pageTexts = all
            texts = all
        }
        var hits: [SearchHit] = []
        for (index, raw) in texts.enumerated() {
            let count = PDFTextSearcher.countOccurrences(raw.lowercased(), q)
            if count > 0 { hits.append(SearchHit(page: index, snippet: PDFTextSearcher.snippet(raw, q), count: count)) }
        }
        return hits
    }

    static func countOccurrences(_ haystack: String, _ needle: String) -> Int {
        guard !needle.isEmpty else { return 0 }
        var count = 0
        var start = haystack.startIndex
        while let range = haystack.range(of: needle, range: start..<haystack.endIndex) {
            count += 1
            start = range.upperBound
        }
        return count
    }

    /// About 30 characters before the first match and 50 after it, on one line.
    static func snippet(_ raw: String, _ q: String) -> String {
        let chars = Array(raw)
        let lower = Array(raw.lowercased())
        let needle = Array(q)
        var found = -1
        if !needle.isEmpty && lower.count == chars.count && lower.count >= needle.count {
            var i = 0
            while i <= lower.count - needle.count {
                if Array(lower[i..<(i + needle.count)]) == needle { found = i; break }
                i += 1
            }
        }
        if found < 0 {
            return String(chars.prefix(80)).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        }
        let start: Int = max(found - 30, 0)
        let end: Int = min(found + needle.count + 50, chars.count)
        let prefix = start > 0 ? "…" : ""
        let suffix = end < chars.count ? "…" : ""
        let middle = String(chars[start..<end]).replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return prefix + middle + suffix
    }

    func close() {
        document = nil
        pageTexts = nil
    }
}

/// On-device PDF tools: merge, split (extract pages) and compress.
enum PDFTools {
    struct CompressResult {
        let file: URL
        let beforeBytes: Int64
        let afterBytes: Int64
    }

    enum ToolError: LocalizedError {
        case needTwo
        case noPages
        case failed

        var errorDescription: String? {
            switch self {
            case .needTwo: return "Pick at least 2 PDFs to merge"
            case .noPages: return "No valid pages selected"
            case .failed: return "The PDF could not be written"
            }
        }
    }

    static func pageCount(_ url: URL) throws -> Int {
        try PDFOpen.document(url).pageCount
    }

    /// The name without its last ".ext" (the whole name when it has no dot).
    static func baseName(_ name: String) -> String {
        guard let dot = name.lastIndex(of: ".") else { return name }
        return String(name[..<dot])
    }

    static func sanitize(_ name: String, fallback: String) -> String {
        var base = baseName(name)
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = fallback }
        var out = ""
        for scalar in base.unicodeScalars {
            let v = scalar.value
            let letter = (v >= 65 && v <= 90) || (v >= 97 && v <= 122) || (v >= 48 && v <= 57)
            if letter || scalar == "." || scalar == "_" || scalar == "-" {
                out.unicodeScalars.append(scalar)
            } else {
                out += "_"
            }
        }
        return out + ".pdf"
    }

    static func mergeData(_ urls: [URL]) throws -> Data {
        guard urls.count >= 2 else { throw ToolError.needTwo }
        let out = PDFDocument()
        for url in urls {
            let document = try PDFOpen.document(url)
            for index in 0..<document.pageCount {
                autoreleasepool {
                    if let page = document.page(at: index)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
                }
            }
        }
        guard out.pageCount > 0, let data = out.dataRepresentation() else { throw ToolError.failed }
        return data
    }

    static func merge(_ urls: [URL], outName: String) throws -> URL {
        let data = try mergeData(urls)
        let out = AppPaths.exportFile(sanitize(outName, fallback: "merged"))
        try data.write(to: out, options: .atomic)
        return out
    }

    /// Extracts `pageIndices` (0-based) into a new PDF, in the given order.
    static func splitData(_ url: URL, pageIndices: [Int]) throws -> Data {
        let source = try PDFOpen.document(url)
        let out = PDFDocument()
        for index in pageIndices where index >= 0 && index < source.pageCount {
            autoreleasepool {
                if let page = source.page(at: index)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
            }
        }
        guard out.pageCount > 0 else { throw ToolError.noPages }
        guard let data = out.dataRepresentation() else { throw ToolError.failed }
        return data
    }

    static func split(_ url: URL, pageIndices: [Int], outName: String) throws -> URL {
        let data = try splitData(url, pageIndices: pageIndices)
        let out = AppPaths.exportFile(sanitize(outName, fallback: "extracted"))
        try data.write(to: out, options: .atomic)
        return out
    }

    /// Every page drawn as a JPEG picture at `targetDpi`. Text becomes a picture.
    static func rasterized(_ document: PDFDocument, targetDpi: Int, quality: CGFloat) -> Data {
        let data = NSMutableData()
        UIGraphicsBeginPDFContextToData(data, .zero, nil)
        for index in 0..<document.pageCount {
            autoreleasepool {
                guard let page = document.page(at: index) else { return }
                let size = PDFOpen.displaySize(of: page)
                let widthPt: CGFloat = max(size.width, 1)
                let heightPt: CGFloat = max(size.height, 1)
                let pixels: CGFloat = min(max(widthPt * CGFloat(targetDpi) / 72, 1), 3000)
                let picture = PDFOpen.image(of: page, width: pixels)
                let rect = CGRect(x: 0, y: 0, width: widthPt, height: heightPt)
                UIGraphicsBeginPDFPageWithInfo(rect, nil)
                if let jpeg = picture.jpegData(compressionQuality: quality), let small = UIImage(data: jpeg) {
                    small.draw(in: rect)
                } else {
                    picture.draw(in: rect)
                }
            }
        }
        UIGraphicsEndPDFContext()
        return data as Data
    }

    /// Compresses by drawing each page as a JPEG. If the result is not smaller, the original is kept unchanged.
    static func compress(_ url: URL, outName: String, targetDpi: Int = 120, quality: CGFloat = 0.5) throws -> CompressResult {
        let original = try Data(contentsOf: url)
        let document = try PDFOpen.document(original)
        let out = AppPaths.exportFile(sanitize(outName, fallback: "compressed"))
        let smaller = rasterized(document, targetDpi: targetDpi, quality: quality)
        if !smaller.isEmpty && smaller.count < original.count {
            try smaller.write(to: out, options: .atomic)
            return CompressResult(file: out, beforeBytes: Int64(original.count), afterBytes: Int64(smaller.count))
        }
        // Didn't help (for example an already small text PDF): keep the original.
        try original.write(to: out, options: .atomic)
        return CompressResult(file: out, beforeBytes: Int64(original.count), afterBytes: Int64(original.count))
    }

    /// Parses "1-3, 5, 8-9" (1-based, inclusive) into 0-based indices within 0..<total.
    static func parseRanges(_ spec: String, total: Int) -> [Int] {
        if total <= 0 { return [] }
        var out: [Int] = []
        func add(_ page: Int) {
            if page >= 1 && page <= total && !out.contains(page - 1) { out.append(page - 1) }
        }
        for part in spec.components(separatedBy: ",") {
            let t = part.trimmingCharacters(in: .whitespaces)
            if t.isEmpty { continue }
            let chars = Array(t)
            var dash = -1
            for (i, ch) in chars.enumerated() where ch == "-" { dash = i; break }
            if dash > 0 {
                let a = Int(String(chars[0..<dash]).trimmingCharacters(in: .whitespaces))
                let b = Int(String(chars[(dash + 1)...]).trimmingCharacters(in: .whitespaces))
                if let a, let b {
                    let low: Int = max(min(a, b), 1)
                    let high: Int = min(max(a, b), total)
                    if low <= high { for page in low...high { add(page) } }
                }
            } else if let page = Int(t) {
                add(page)
            }
        }
        return out
    }

    static func fmtKb(_ bytes: Int64) -> String {
        if bytes >= 1024 * 1024 { return String(format: "%.1f MB", Double(bytes) / 1024.0 / 1024.0) }
        return "\(max(bytes / 1024, 1)) KB"
    }

    /// The note under a finished compression: "120 KB → 40 KB (−66%)".
    static func compressNote(before: Int64, after: Int64) -> String {
        let percent: Int64 = before > 0 ? 100 - after * 100 / before : 0
        let tail: String = after < before ? "(−\(percent)%)" : "(no smaller — kept original)"
        return "\(fmtKb(before)) → \(fmtKb(after)) \(tail)"
    }
}

/// Combines pictures into one PDF. Each picture is fitted onto an A4 page, keeping its shape.
enum ImageToPDF {
    static let a4 = CGRect(x: 0, y: 0, width: 595.27563, height: 841.8898)
    static let maxDimension: CGFloat = 2000
    static let jpegQuality: CGFloat = 0.8

    enum ImageError: LocalizedError {
        case none
        case unreadable

        var errorDescription: String? {
            switch self {
            case .none: return "No images to combine"
            case .unreadable: return "None of the images could be read"
            }
        }
    }

    static func sanitize(_ name: String) -> String {
        let given = name.trimmingCharacters(in: .whitespaces).isEmpty ? "images" : name
        return PDFTools.sanitize(given, fallback: "images")
    }

    /// The picture no larger than `maxDimension` on its longer side, upright, as a JPEG-backed image.
    static func prepared(_ image: UIImage) -> UIImage {
        let size = image.size
        let longest: CGFloat = max(size.width, size.height)
        var target = size
        if longest > maxDimension && longest > 0 {
            let scale = maxDimension / longest
            target = CGSize(width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let drawn = UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        if let jpeg = drawn.jpegData(compressionQuality: jpegQuality), let compact = UIImage(data: jpeg) { return compact }
        return drawn
    }

    /// Where a picture of this size goes on the page: as large as fits, centred.
    static func fitRect(imageSize: CGSize, page: CGRect) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0 else { return page }
        let scale: CGFloat = min(page.width / imageSize.width, page.height / imageSize.height)
        let w: CGFloat = imageSize.width * scale
        let h: CGFloat = imageSize.height * scale
        return CGRect(x: (page.width - w) / 2, y: (page.height - h) / 2, width: w, height: h)
    }

    static func data(images: [UIImage]) throws -> Data {
        guard !images.isEmpty else { throw ImageError.none }
        var pages = 0
        let data = UIGraphicsPDFRenderer(bounds: a4).pdfData { context in
            for image in images where image.size.width > 0 && image.size.height > 0 {
                autoreleasepool {
                    let picture = prepared(image)
                    context.beginPage()
                    picture.draw(in: fitRect(imageSize: picture.size, page: a4))
                    pages += 1
                }
            }
        }
        guard pages > 0 else { throw ImageError.unreadable }
        return data
    }

    /// Reads the picture files and writes the PDF into the exports folder.
    static func create(imageURLs: [URL], outName: String) throws -> URL {
        guard !imageURLs.isEmpty else { throw ImageError.none }
        var images: [UIImage] = []
        for url in imageURLs {
            if let image = UIImage(contentsOfFile: url.path) { images.append(image) }
        }
        guard !images.isEmpty else { throw ImageError.unreadable }
        let out = AppPaths.exportFile(sanitize(outName))
        try data(images: images).write(to: out, options: .atomic)
        return out
    }
}
