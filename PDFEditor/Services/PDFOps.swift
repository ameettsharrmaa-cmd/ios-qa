import PDFKit
import UIKit

/// Document-level PDF operations. They work on PDFDocument / Data so they can be unit-tested without UI.
enum PDFOps {

    /// US Letter in points.
    static let letter = CGRect(x: 0, y: 0, width: 612, height: 792)

    /// Largest rect with the size's aspect ratio that fits inside `box`, centered. Pure, tested.
    static func fitRect(for size: CGSize, in box: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        let w = size.width * scale, h = size.height * scale
        return CGRect(x: box.midX - w / 2, y: box.midY - h / 2, width: w, height: h)
    }

    // MARK: Page ranges

    /// Parses "1-3, 5" into zero-based page indices, in order, without duplicates.
    /// Returns nil when the text is empty or mentions a page that doesn't exist. Pure, tested.
    static func parsePageRange(_ text: String, pageCount: Int) -> [Int]? {
        guard pageCount > 0 else { return nil }
        let normalized = text.replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
        let parts = normalized.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return nil }
        var result: [Int] = []
        for part in parts {
            let ends = part.split(separator: "-", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            var numbers: [Int] = []
            if ends.count == 1, let n = Int(ends[0]) {
                numbers = [n]
            } else if ends.count == 2, let a = Int(ends[0]), let b = Int(ends[1]) {
                // Checked before the list is made: "1-99999999999" would fill the memory.
                guard min(a, b) >= 1, max(a, b) <= pageCount else { return nil }
                numbers = a <= b ? Array(a...b) : Array((b...a).reversed())
            } else {
                return nil
            }
            for n in numbers {
                guard n >= 1, n <= pageCount else { return nil }
                if !result.contains(n - 1) { result.append(n - 1) }
            }
        }
        return result
    }

    // MARK: Pages

    static func rotate(_ doc: PDFDocument, page index: Int, by degrees: Int = 90) {
        guard let page = doc.page(at: index) else { return }
        page.rotation = ((page.rotation + degrees) % 360 + 360) % 360
    }

    static func delete(_ doc: PDFDocument, page index: Int) {
        guard doc.pageCount > 1, index >= 0, index < doc.pageCount else { return }
        doc.removePage(at: index)
    }

    static func move(_ doc: PDFDocument, from: Int, to: Int) {
        guard from != to, from >= 0, to >= 0, from < doc.pageCount, to < doc.pageCount,
              let page = doc.page(at: from) else { return }
        doc.removePage(at: from)
        doc.insert(page, at: to)
    }

    static func duplicate(_ doc: PDFDocument, page index: Int) {
        guard let copy = doc.page(at: index)?.copy() as? PDFPage else { return }
        doc.insert(copy, at: index + 1)
    }

    /// Inserts an empty page after `index` (or at the end), the same size as its neighbour.
    static func insertBlank(_ doc: PDFDocument, after index: Int) {
        let size = doc.page(at: max(0, min(index, doc.pageCount - 1)))?.bounds(for: .mediaBox).size ?? letter.size
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { ctx in
            ctx.beginPage()
        }
        guard let source = PDFDocument(data: data), let blank = source.page(at: 0)?.copy() as? PDFPage else { return }
        let at = min(max(index + 1, 0), doc.pageCount)
        doc.insert(blank, at: at)
    }

    /// Appends copies of every page of `other` to `doc`.
    static func append(_ other: PDFDocument, to doc: PDFDocument) {
        for i in 0..<other.pageCount {
            // Per-page pool: copying hundreds of pages shouldn't pile up temporary objects until the loop ends.
            autoreleasepool {
                if let page = other.page(at: i)?.copy() as? PDFPage { doc.insert(page, at: doc.pageCount) }
            }
        }
    }

    static func merge(_ docs: [PDFDocument]) -> PDFDocument {
        let out = PDFDocument()
        for d in docs { append(d, to: out) }
        return out
    }

    /// A separate copy of the document to take pages from. Pages copied straight out of the document that is
    /// on screen stay tied to it through their form fields; after such a copy went away the editor froze.
    /// A protected document needs its password for that; without it the document itself is returned.
    static func detached(_ doc: PDFDocument, password: String? = nil) -> PDFDocument {
        guard let data = doc.dataRepresentation(), let copy = PDFDocument(data: data) else { return doc }
        if copy.isLocked {
            guard let password, copy.unlock(withPassword: password) else { return doc }
        }
        return copy.pageCount == doc.pageCount ? copy : doc
    }

    /// New document with only the given pages, in the given order.
    static func extract(_ doc: PDFDocument, pages: [Int], password: String? = nil) -> PDFDocument {
        let out = PDFDocument()
        let source = detached(doc, password: password)
        for i in pages where i >= 0 && i < source.pageCount {
            autoreleasepool { // per-page pool, same reason as append
                if let page = source.page(at: i)?.copy() as? PDFPage { out.insert(page, at: out.pageCount) }
            }
        }
        return out
    }

    /// Two documents: pages 1...n and the rest.
    static func split(_ doc: PDFDocument, after n: Int, password: String? = nil) -> (PDFDocument, PDFDocument) {
        let cut = min(max(n, 0), doc.pageCount)
        let source = detached(doc, password: password)
        return (extract(source, pages: Array(0..<cut), password: password),
                extract(source, pages: Array(cut..<source.pageCount), password: password))
    }

    // MARK: Watermark and free-plan footer

    static let footerText = "Edited with LucyPDF"

    /// Free-plan export: a small footer note on every page. Returns a new document; the original is untouched.
    static func footerStamped(_ doc: PDFDocument, password: String? = nil) -> PDFDocument {
        guard let data = doc.dataRepresentation(), let copy = PDFDocument(data: data) else { return doc }
        if copy.isLocked, let password { _ = copy.unlock(withPassword: password) }
        for i in 0..<copy.pageCount {
            guard let page = copy.page(at: i) else { continue }
            let b = page.bounds(for: .mediaBox)
            // The bottom edge as the page is shown.
            let rect: CGRect
            switch Annotations.turn(of: page) {
            case 90: rect = CGRect(x: b.maxX - 20, y: b.midY - 80, width: 14, height: 160)
            case 180: rect = CGRect(x: b.midX - 80, y: b.maxY - 20, width: 160, height: 14)
            case 270: rect = CGRect(x: b.minX + 6, y: b.midY - 80, width: 14, height: 160)
            default: rect = CGRect(x: b.midX - 80, y: b.minY + 6, width: 160, height: 14)
            }
            let a = Annotations.uprightText(footerText, in: rect, on: page, fontSize: 8,
                                            color: UIColor(white: 0.45, alpha: 1), alignment: .center)
            page.addAnnotation(a)
        }
        return copy
    }

    static let watermarkColor = UIColor(red: 0.882, green: 0.114, blue: 0.282, alpha: 0.28)

    /// Large, light text across the middle of every page.
    static func addWatermark(_ text: String, to doc: PDFDocument) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        for i in 0..<doc.pageCount {
            guard let page = doc.page(at: i) else { continue }
            let b = page.bounds(for: .mediaBox)
            // Across the page as it is shown, also when it is turned.
            let isSideways = Annotations.turn(of: page) % 180 != 0
            let width = isSideways ? b.height : b.width
            let wide = (trimmed.uppercased() as NSString).size(withAttributes: [.font: Annotations.textFont(size: 72, bold: true)]).width
            let size = max(18, min(72, 72 * (width * 0.9 - 12) / max(wide, 1)))
            let box = isSideways ? CGSize(width: size * 2, height: width * 0.9) : CGSize(width: width * 0.9, height: size * 2)
            let rect = CGRect(x: b.midX - box.width / 2, y: b.midY - box.height / 2, width: box.width, height: box.height)
            let a = Annotations.uprightText(trimmed.uppercased(), in: rect, on: page, fontSize: size,
                                            color: watermarkColor, alignment: .center, bold: true)
            a.userName = "Watermark"
            page.addAnnotation(a)
        }
    }

    // MARK: Compress

    enum Quality: String, CaseIterable, Identifiable {
        case high = "High", medium = "Medium", small = "Smallest"
        var id: String { rawValue }
        var jpeg: CGFloat { self == .high ? 0.7 : self == .medium ? 0.5 : 0.3 }
        /// Render scale relative to 72 dpi page points.
        var scale: CGFloat { self == .high ? 2.0 : self == .medium ? 1.5 : 1.1 }
    }

    /// Re-renders every page as a JPEG at the chosen quality. Text in the result becomes an image.
    static func compressed(_ doc: PDFDocument, quality: Quality) -> Data {
        // Big files: keep only the small JPEG bytes per page (not UIImages), and free each page's full-size
        // render right away with an autoreleasepool, so memory doesn't climb with the page count.
        var pages: [(CGRect, Data)] = []
        for i in 0..<doc.pageCount {
            autoreleasepool {
                guard let page = doc.page(at: i) else { return }
                var box = page.bounds(for: .mediaBox)
                if page.rotation % 180 != 0 { box = CGRect(x: 0, y: 0, width: box.height, height: box.width) }
                let size = CGSize(width: box.width * quality.scale, height: box.height * quality.scale)
                let image = page.thumbnail(of: size, for: .mediaBox)
                guard let jpeg = image.jpegData(compressionQuality: quality.jpeg) else { return }
                pages.append((CGRect(origin: .zero, size: box.size), jpeg))
            }
        }
        let renderer = UIGraphicsPDFRenderer(bounds: pages.first?.0 ?? letter)
        return renderer.pdfData { ctx in
            for (box, jpeg) in pages {
                autoreleasepool {
                    ctx.beginPage(withBounds: box, pageInfo: [:])
                    UIImage(data: jpeg)?.draw(in: box)
                }
            }
        }
    }

    // MARK: Passwords

    /// The document's bytes, encrypted with `password` when one is given.
    static func data(of doc: PDFDocument, password: String?) -> Data? {
        guard let password, !password.isEmpty else { return doc.dataRepresentation() }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: password,
            .ownerPasswordOption: password
        ]
        guard doc.write(to: tmp, withOptions: options) else { return nil }
        return try? Data(contentsOf: tmp)
    }

    /// A copy without encryption. The source must already be unlocked.
    static func unlockedCopy(_ doc: PDFDocument) -> PDFDocument {
        guard doc.isEncrypted else { return doc }
        let out = PDFDocument()
        append(doc, to: out)
        return out
    }
}

/// Geometry for the drawing overlay. Pure, tested.
enum ShapeGeometry {
    static func rect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// The two outer points of an open arrow head at `tip`, coming from `tail`.
    static func arrowHead(from tail: CGPoint, to tip: CGPoint, length: CGFloat) -> (CGPoint, CGPoint) {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let spread = CGFloat.pi / 7
        let left = CGPoint(x: tip.x - length * cos(angle - spread), y: tip.y - length * sin(angle - spread))
        let right = CGPoint(x: tip.x - length * cos(angle + spread), y: tip.y - length * sin(angle + spread))
        return (left, right)
    }

    static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }
}
