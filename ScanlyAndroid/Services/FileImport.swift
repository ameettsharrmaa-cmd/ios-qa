import PDFKit
import UIKit

/// Turns files picked in the phone's Files screen into page pictures: every page of a PDF, and pictures as they are.
enum FileImport {
    /// A long PDF is cut here, so that the phone does not run out of memory.
    static let maxPages = 100
    /// The longest side of a page picture made from a PDF.
    static let pageSide: CGFloat = 2000

    struct Result {
        var pages: [Data] = []
        /// The file's own name without its ending, when one file was picked.
        var name: String?
        /// What could not be taken in, in words for the user. Nil when everything was.
        var problem: String?
    }

    /// Reads the files one after the other. Call it off the main thread.
    static func read(_ urls: [URL], limit: Int = maxPages) -> Result {
        var out = Result()
        if urls.count == 1, let only = urls.first {
            out.name = only.deletingPathExtension().lastPathComponent
        }
        for url in urls {
            let scoped: Bool = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                out.problem = "\(url.lastPathComponent) could not be opened"
                continue
            }
            if url.pathExtension.lowercased() == "pdf" || data.starts(with: Data("%PDF".utf8)) {
                addPdf(data, fileName: url.lastPathComponent, limit: limit, to: &out)
            } else if let picture = PictureImport.prepared(data) {
                if out.pages.count < limit {
                    out.pages.append(picture)
                } else {
                    out.problem = "Only the first \(limit) pages were added"
                }
            } else {
                out.problem = "\(url.lastPathComponent) could not be opened"
            }
        }
        return out
    }

    private static func addPdf(_ data: Data, fileName: String, limit: Int, to out: inout Result) {
        guard let document = PDFDocument(data: data) else {
            out.problem = "\(fileName) could not be opened"
            return
        }
        if document.isLocked {
            out.problem = "\(fileName) is locked with a password"
            return
        }
        for index in 0..<document.pageCount {
            if out.pages.count >= limit {
                out.problem = "Only the first \(limit) pages were added"
                return
            }
            // Each page is drawn, encoded and released before the next one.
            autoreleasepool {
                if let page = document.page(at: index), let jpeg = picture(of: page) {
                    out.pages.append(jpeg)
                }
            }
        }
    }

    /// One PDF page as JPEG on white, upright and in its own proportions.
    static func picture(of page: PDFPage) -> Data? {
        image(of: page, side: pageSide)?.jpegData(compressionQuality: ImageFilters.jpegQuality)
    }

    /// The page's size in points as it is shown, so a page turned by 90 degrees is wide.
    static func shownSize(of page: PDFPage) -> CGSize {
        let box: CGRect = page.bounds(for: .cropBox)
        let turned: Bool = page.rotation % 180 != 0
        return turned ? CGSize(width: box.height, height: box.width) : box.size
    }

    static func image(of page: PDFPage, side: CGFloat) -> UIImage? {
        let shown: CGSize = shownSize(of: page)
        guard shown.width > 0, shown.height > 0 else { return nil }
        let scale: CGFloat = side / max(shown.width, shown.height)
        let size = CGSize(width: max(1, (shown.width * scale).rounded()), height: max(1, (shown.height * scale).rounded()))
        return page.thumbnail(of: size, for: .cropBox)
    }
}
