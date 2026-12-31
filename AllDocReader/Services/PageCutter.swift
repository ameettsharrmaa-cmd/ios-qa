import CoreGraphics
import Foundation
import PDFKit
import UIKit

/// Cuts the one tall page WebKit makes of a document into paper pages, without cutting through a line of text,
/// a table row, a picture or a signature.
///
/// The tall page is looked at as a picture, row by row: a page ends at an empty row, or just below the line of a
/// table. Where the document itself starts a new page, so does the PDF.
enum PageCutter {
    /// What one row of the picture holds.
    enum Row: UInt8 {
        case blank
        /// A thin line across a good part of the page: the border of a table row.
        case line
        case ink
    }

    /// Where each page takes its rows from. `top` is the empty space above them.
    struct Slice: Equatable {
        var rows: Range<Int>
        var top: Int
    }

    // MARK: Where to cut (pure, tested)

    /// - Parameters:
    ///   - height: rows on one sheet of paper.
    ///   - margin: rows left empty at the top and bottom of a page that starts or ends inside the text.
    ///   - breaks: rows at which the document asks for a new page.
    static func slices(_ rows: [Row], height: Int, margin: Int, breaks: [Int] = []) -> [Slice] {
        guard height > 0 else { return [Slice(rows: 0..<rows.count, top: 0)] }
        // Empty paper after the last row is not a page.
        var bottom = rows.count
        while bottom > 0 && rows[bottom - 1] == .blank { bottom -= 1 }
        guard bottom > 0 else { return [Slice(rows: 0..<min(rows.count, height), top: 0)] }
        let margin = min(max(margin, 0), height / 4)
        let asked: [Int] = breaks.filter { $0 > 0 && $0 < bottom }.sorted()
        var next = 0
        var out: [Slice] = []
        var start = 0
        while start < bottom {
            let top: Int = out.isEmpty ? 0 : margin
            let room: Int = height - top
            while next < asked.count && asked[next] <= start { next += 1 }
            if next < asked.count && asked[next] - start <= room {
                out.append(Slice(rows: start..<asked[next], top: top))
                start = asked[next]
                continue
            }
            if bottom - start <= room {
                out.append(Slice(rows: start..<bottom, top: top))
                break
            }
            let limit: Int = start + room - margin
            let end: Int = cut(rows, from: start + room / 4, to: limit) ?? limit
            out.append(Slice(rows: start..<end, top: top))
            start = end
            // The gap between two paragraphs is not repeated at the top of the next page.
            let stop: Int = next < asked.count ? asked[next] : bottom
            while start < stop && rows[start] == .blank { start += 1 }
        }
        return out
    }

    /// The lowest row a page can end at, or nil when something without a gap fills the whole stretch.
    private static func cut(_ rows: [Row], from: Int, to: Int) -> Int? {
        let from = max(from, 0)
        func gap(above bottom: Int, until top: Int) -> Int? {
            var row = bottom
            while row > top {
                if rows[row - 1] == .blank && rows[row] == .blank { return row }
                row -= 1
            }
            return nil
        }
        // An empty row close to the end of the paper comes first: a line there can also be underlined text, whose
        // letters go through it. Inside a table there are no empty rows, only its lines.
        if let row = gap(above: to, until: max(from, to - (to - from) / 3)) { return row }
        var row = to
        while row > from {
            if rows[row - 1] == .line && rows[row] != .line { return row }
            if rows[row - 1] == .blank && rows[row] == .blank { return row }
            row -= 1
        }
        return nil
    }

    /// Reads one row of grey pixels. `long` means: a line across a fifth of the width, or
    /// across everything there is in the row, as in a narrow table. Thin or thick.
    static func read(_ pixels: UnsafeBufferPointer<UInt8>) -> (blank: Bool, long: Bool) {
        var low = UInt8.max
        var high = UInt8.min
        for value in pixels {
            low = min(low, value)
            high = max(high, value)
        }
        if high - low <= 6 { return (blank: true, long: false) }
        let dark = Int(high) - 12
        var run = 0
        var longest = 0
        var before = -100
        var first = -1
        var last = -1
        var filled = 0
        for (column, value) in pixels.enumerated() {
            let now = Int(value)
            if now < dark {
                run = abs(now - before) <= 6 ? run + 1 : 1
                if first < 0 { first = column }
                last = column
                filled += 1
            } else {
                run = 0
            }
            longest = max(longest, run)
            before = now
        }
        let extent = last - first + 1
        let whole: Bool = extent * 25 >= pixels.count && filled * 100 >= extent * 97
        return (blank: false, long: whole || longest * 5 >= pixels.count)
    }

    /// Long rows are the lines of a table only when they are thin: a coloured area is not.
    static func rows(_ read: [(blank: Bool, long: Bool)], thickest: Int) -> [Row] {
        var out: [Row] = read.map { $0.blank ? .blank : .ink }
        var index = 0
        while index < read.count {
            if !read[index].long { index += 1; continue }
            var end = index
            while end < read.count && read[end].long { end += 1 }
            if end - index <= thickest { for row in index..<end { out[row] = .line } }
            index = end
        }
        return out
    }

    // MARK: The picture of the page

    /// The rows of the page from top to bottom. Drawn a few sheets at a time: a long document does not fit in memory.
    static func rows(of page: PDFPage, scale: CGFloat) -> [Row] {
        let box = page.bounds(for: .mediaBox)
        let width = Int(box.width * scale)
        let total = Int((box.height * scale).rounded(.up))
        guard width > 0, total > 0 else { return [] }
        let strip = 6_000
        var found: [(blank: Bool, long: Bool)] = []
        found.reserveCapacity(total)
        var from = 0
        while from < total {
            let count: Int = min(strip, total - from)
            autoreleasepool {
                var pixels = [UInt8](repeating: 255, count: width * count)
                pixels.withUnsafeMutableBytes { buffer in
                    guard let context = CGContext(data: buffer.baseAddress, width: width, height: count, bitsPerComponent: 8, bytesPerRow: width,
                                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
                    context.scaleBy(x: scale, y: scale)
                    context.translateBy(x: -box.minX, y: -(box.maxY - CGFloat(from + count) / scale))
                    page.draw(with: .mediaBox, to: context)
                }
                pixels.withUnsafeBufferPointer { all in
                    for row in 0..<count { found.append(read(UnsafeBufferPointer(rebasing: all[(row * width)..<((row + 1) * width)]))) }
                }
            }
            from += count
        }
        return rows(found, thickest: max(2, Int(3 * scale)))
    }

    // MARK: Cutting

    /// How a tall page is divided: the paper, and for each sheet of it the part of the tall page it shows.
    struct Plan {
        let paper: CGRect
        let parts: [Part]
    }

    /// In points, counted from the top of the tall page. `length` is 0 for an empty page.
    struct Part: Equatable {
        let start: CGFloat
        let length: CGFloat
        /// Empty space above it on the paper.
        let top: CGFloat
    }

    /// - Parameter breaks: places where the document starts a new page, 0 at the top of the tall page and 1 at its end.
    static func plan(_ data: Data, aspect: CGFloat, breaks: [Double] = []) -> Plan? {
        guard aspect > 0, let document = PDFDocument(data: data), document.pageCount == 1, let page = document.page(at: 0) else { return nil }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let paper = CGRect(x: 0, y: 0, width: box.width, height: box.width * aspect)
        // Whole numbers: WebKit lays out in whole points, and a row must not lie across two of them.
        let scale: CGFloat = box.width > 1_200 ? 1 : 2
        let found: [Row] = rows(of: page, scale: scale)
        // Later pages get the same space at the top as the first one.
        let first: CGFloat = CGFloat(found.firstIndex { $0 != .blank } ?? 0) / scale
        let margin: CGFloat = min(max(first, box.width * 0.03), box.width * 0.12)
        let parts = slices(found, height: Int(paper.height * scale), margin: Int(margin * scale),
                           breaks: breaks.map { Int($0 * Double(found.count)) })
        return Plan(paper: paper, parts: parts.map { slice -> Part in
            // Only the rows with something on them: the next line begins right below.
            var low = slice.rows.lowerBound
            var high = slice.rows.upperBound
            while high > low && found[high - 1] == .blank { high -= 1 }
            let skipped = low
            while low < high && found[low] == .blank { low += 1 }
            return Part(start: CGFloat(low) / scale, length: CGFloat(high - low) / scale, top: CGFloat(slice.top + low - skipped) / scale)
        })
    }

    /// The part of the tall page to ask for: whole points, as WebKit rounds anything else its own way.
    static func rect(of part: Part, width: CGFloat) -> CGRect {
        let start: CGFloat = part.start.rounded(.down)
        return CGRect(x: 0, y: start, width: width, height: (part.start + part.length).rounded(.up) - start)
    }

    /// The pages of a plan. `pieces` holds one PDF for each part, with nothing else in it; without them the parts are
    /// taken from the tall page, and then the text of the neighbouring pages can still be found by a search.
    static func pages(_ plan: Plan, tall: Data, pieces: [Data?] = []) -> Data {
        let whole = PDFDocument(data: tall)?.page(at: 0)
        return UIGraphicsPDFRenderer(bounds: plan.paper).pdfData { ctx in
            for (index, part) in plan.parts.enumerated() {
                autoreleasepool {
                    ctx.beginPage()
                    let cg = ctx.cgContext
                    UIColor.white.setFill()
                    cg.fill(plan.paper)
                    if part.length <= 0 { return }
                    let own: PDFDocument? = (index < pieces.count ? pieces[index] : nil).flatMap { PDFDocument(data: $0) }
                    guard let page = own?.page(at: 0) ?? whole else { return }
                    let box = page.bounds(for: .mediaBox)
                    let start: CGFloat = own == nil ? part.start : part.start - rect(of: part, width: 0).minY
                    cg.saveGState()
                    cg.clip(to: CGRect(x: 0, y: part.top, width: plan.paper.width, height: part.length))
                    // Flip to PDF space, then move the first row of this part to its place.
                    cg.translateBy(x: 0, y: plan.paper.height)
                    cg.scaleBy(x: 1, y: -1)
                    cg.translateBy(x: -box.minX, y: plan.paper.height - part.top - (box.maxY - start))
                    page.draw(with: .mediaBox, to: cg)
                    cg.restoreGState()
                }
            }
        }
    }
}

/// Page breaks of a Word file. WebKit's page of the file has them as a control character, which it draws as a small
/// empty box.
enum PageBreaks {
    struct Found: Decodable {
        let height: Double
        let breaks: [Double]
    }

    /// Takes the control characters out of the page and returns where the page breaks were.
    static let script = #"""
    (function () {
        var bad = /[\u0000-\u0008\u000B\u000C\u000E-\u001F]/;
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), nodes = [], node;
        while ((node = walker.nextNode())) { if (bad.test(node.data)) { nodes.push(node); } }
        var marks = [];
        nodes.forEach(function (node) {
            var parent = node.parentNode, parts = node.data.split('\u000C');
            parts.forEach(function (part, index) {
                parent.insertBefore(document.createTextNode(part.replace(/[\u0000-\u0008\u000B\u000E-\u001F]/g, ' ')), node);
                if (index === parts.length - 1) { return; }
                // An empty line stays where the break was; what follows it starts on the next line.
                var mark = document.createElement('span');
                mark.textContent = '\u00A0';
                parent.insertBefore(mark, node);
                parent.insertBefore(document.createElement('br'), node);
                marks.push(mark);
            });
            parent.removeChild(node);
        });
        var places = marks.map(function (mark) { return mark.getBoundingClientRect().bottom + window.pageYOffset; });
        return JSON.stringify({ height: document.documentElement.scrollHeight, breaks: places });
    })()
    """#

    /// The breaks as parts of the page's height, 0 at the top and 1 at the end.
    static func places(_ answer: String?) -> [Double] {
        guard let answer, let found = try? JSONDecoder().decode(Found.self, from: Data(answer.utf8)), found.height > 0 else { return [] }
        return found.breaks.map { $0 / found.height }.filter { $0 > 0 && $0 < 1 }
    }
}
