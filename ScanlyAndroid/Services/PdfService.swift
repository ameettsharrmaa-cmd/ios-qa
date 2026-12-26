import PDFKit
import UIKit

enum PdfError: LocalizedError, Equatable {
    case noPages
    case noDecodablePages
    case cannotOpen
    case locked
    case cannotWrite

    var errorDescription: String? {
        switch self {
        case .noPages: return "No pages to export"
        case .noDecodablePages: return "No decodable pages to export"
        case .cannotOpen: return "The PDF can't be opened"
        case .locked: return "The PDF is locked with a password"
        case .cannotWrite: return "Export failed"
        }
    }
}

/// PDF creation, watermarking and password protection.
/// Nothing here touches the screen: call it from a detached task.
final class PdfService: @unchecked Sendable {
    private let store: ImageStore

    init(store: ImageStore) {
        self.store = store
    }

    // MARK: Create

    /// Renders each picture as one PDF page with the picture's size in pixels as its size in points.
    @discardableResult
    func createPdf(imageFiles: [URL], output: URL) throws -> URL {
        if imageFiles.isEmpty { throw PdfError.noPages }
        var pages: [(url: URL, size: CGSize)] = []
        for url in imageFiles {
            guard let image = UIImage(contentsOfFile: url.path) else { continue }
            let size = ImageFilters.pixelSize(of: image)
            guard size.width >= 1, size.height >= 1 else { continue }
            pages.append((url, size))
        }
        if pages.isEmpty { throw PdfError.noDecodablePages }
        let rects: [CGRect] = pages.map { CGRect(origin: .zero, size: $0.size) }
        let data = PdfService.renderPDF(pageRects: rects) { index, _ in
            autoreleasepool {
                if let image = UIImage(contentsOfFile: pages[index].url.path) {
                    image.draw(in: rects[index])
                }
            }
        }
        guard !data.isEmpty else { throw PdfError.cannotWrite }
        do {
            try data.write(to: output, options: [.atomic])
        } catch {
            throw PdfError.cannotWrite
        }
        return output
    }

    /// Renders one PDF page per rect, each with exactly that size. A renderer keeps one page size,
    /// so pages of the same size share one renderer and mixed sizes are rendered one by one and joined.
    static func renderPDF(pageRects: [CGRect], draw: (Int, UIGraphicsPDFRendererContext) -> Void) -> Data {
        guard let first = pageRects.first else { return Data() }
        if pageRects.allSatisfy({ $0.size == first.size }) {
            return UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: first.size)).pdfData { ctx in
                for index in pageRects.indices {
                    ctx.beginPage()
                    draw(index, ctx)
                }
            }
        }
        let out = PDFDocument()
        var sources: [PDFDocument] = [] // keep the source documents alive while their pages are copied
        for (index, rect) in pageRects.enumerated() {
            let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: rect.size)).pdfData { ctx in
                ctx.beginPage()
                draw(index, ctx)
            }
            guard let doc = PDFDocument(data: data), let page = doc.page(at: 0)?.copy() as? PDFPage else { continue }
            sources.append(doc)
            out.insert(page, at: out.pageCount)
        }
        let result = out.dataRepresentation() ?? Data()
        sources.removeAll()
        return result
    }

    // MARK: Watermark

    static let watermarkFontSize: CGFloat = 28

    /// Where each copy of the watermark starts, in PDF coordinates (origin bottom left), row by row.
    static func watermarkPositions(width: CGFloat, height: CGFloat) -> [CGPoint] {
        var points: [CGPoint] = []
        var y: CGFloat = 0
        var row = 0
        while y < height + 150 {
            var x: CGFloat = -80 + CGFloat(row % 2) * 120
            while x < width + 150 {
                points.append(CGPoint(x: x, y: y))
                x += 240
            }
            y += 160
            row += 1
        }
        return points
    }

    /// Tiles `text` diagonally across every page of `input`.
    @discardableResult
    func addWatermark(input: URL, output: URL, text: String) throws -> URL {
        guard let document = PDFDocument(url: input) else { throw PdfError.cannotOpen }
        if document.isLocked { throw PdfError.locked }
        var pages: [PDFPage] = []
        for index in 0..<document.pageCount {
            if let page = document.page(at: index) { pages.append(page) }
        }
        if pages.isEmpty { throw PdfError.noPages }
        let boxes: [CGRect] = pages.map { $0.bounds(for: .mediaBox) }
        let rects: [CGRect] = boxes.map { CGRect(x: 0, y: 0, width: $0.width, height: $0.height) }
        let font = UIFont(name: "Helvetica-Bold", size: PdfService.watermarkFontSize)
            ?? UIFont.boldSystemFont(ofSize: PdfService.watermarkFontSize)
        let grey: CGFloat = 160.0 / 255.0
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor(red: grey, green: grey, blue: grey, alpha: 0.35),
        ]
        let label = text as NSString
        let data = PdfService.renderPDF(pageRects: rects) { index, ctx in
            let rect = rects[index]
            let box = boxes[index]
            let cg = ctx.cgContext
            // The page itself, drawn in PDF space (origin bottom left).
            cg.saveGState()
            cg.translateBy(x: 0, y: rect.height)
            cg.scaleBy(x: 1, y: -1)
            cg.translateBy(x: -box.minX, y: -box.minY)
            pages[index].draw(with: .mediaBox, to: cg)
            cg.restoreGState()
            // The text, each copy turned 45 degrees around its start point on the baseline.
            for point in PdfService.watermarkPositions(width: rect.width, height: rect.height) {
                cg.saveGState()
                cg.translateBy(x: point.x, y: rect.height - point.y)
                cg.rotate(by: -CGFloat.pi / 4)
                label.draw(at: CGPoint(x: 0, y: -font.ascender), withAttributes: attributes)
                cg.restoreGState()
            }
        }
        guard !data.isEmpty else { throw PdfError.cannotWrite }
        do {
            try data.write(to: output, options: [.atomic])
        } catch {
            throw PdfError.cannotWrite
        }
        return output
    }

    // MARK: Password

    /// Encrypts `input`; the same password is used as owner and user password.
    @discardableResult
    func encrypt(input: URL, output: URL, password: String) throws -> URL {
        guard let document = PDFDocument(url: input) else { throw PdfError.cannotOpen }
        if document.isLocked { throw PdfError.locked }
        let options: [PDFDocumentWriteOption: Any] = [
            .userPasswordOption: password,
            .ownerPasswordOption: password,
        ]
        guard document.write(to: output, withOptions: options) else { throw PdfError.cannotWrite }
        return output
    }

    // MARK: Export

    /// File-name-safe version of a document name: everything but letters, digits, space, `_`, `.` and `-` becomes `_`.
    static func safeName(_ baseName: String) -> String {
        var out = ""
        for scalar in baseName.unicodeScalars {
            let v: UInt32 = scalar.value
            let isLetter: Bool = (v >= 65 && v <= 90) || (v >= 97 && v <= 122)
            let isDigit: Bool = v >= 48 && v <= 57
            let isOther: Bool = v == 32 || v == 95 || v == 46 || v == 45
            if isLetter || isDigit || isOther {
                out.unicodeScalars.append(scalar)
            } else {
                // Android replaces each UTF-16 unit, so a character outside the basic plane gives two.
                out += v > 0xFFFF ? "__" : "_"
            }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "document" : out
    }

    /// Full export: pictures -> PDF, then the optional watermark, then the optional password.
    /// Returns the final file in the export folder, named after `baseName`.
    func exportDoc(imageFiles: [URL], baseName: String, watermarkText: String? = nil, password: String? = nil) throws -> URL {
        let files = FileManager.default
        let dir = store.exportDir()
        let safe = PdfService.safeName(baseName)
        let finalFile = dir.appendingPathComponent("\(safe).pdf")
        defer {
            let names = (try? files.contentsOfDirectory(atPath: dir.path)) ?? []
            for name in names where name.hasPrefix("\(safe).tmp") {
                try? files.removeItem(at: dir.appendingPathComponent(name))
            }
        }
        var current = try createPdf(imageFiles: imageFiles, output: dir.appendingPathComponent("\(safe).tmp1.pdf"))
        let mark = (watermarkText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !mark.isEmpty {
            current = try addWatermark(input: current, output: dir.appendingPathComponent("\(safe).tmp2.pdf"), text: mark)
        }
        if let password, !password.isEmpty {
            current = try encrypt(input: current, output: dir.appendingPathComponent("\(safe).tmp3.pdf"), password: password)
        }
        if files.fileExists(atPath: finalFile.path) { try? files.removeItem(at: finalFile) }
        do {
            try files.moveItem(at: current, to: finalFile)
        } catch {
            throw PdfError.cannotWrite
        }
        return finalFile
    }
}
