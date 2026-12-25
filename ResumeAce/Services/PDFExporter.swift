import SwiftUI

/// Turns a resume or letter into a US Letter PDF, with as many pages as it needs.
@MainActor
enum PDFExporter {

    /// White space above and below the text where a document goes on to another page.
    nonisolated static let margin: CGFloat = 40

    static func resumePDF(_ resume: Resume, watermark: Bool) -> URL? {
        let name = resume.fullName.isEmpty ? "Resume" : "\(resume.fullName) Resume"
        return render(ResumeDocument(resume: resume), backdrop: PageBackdrop(template: resume.template),
                      fileName: name, watermark: watermark)
    }

    static func letterPDF(name: String, contact: String, text: String, watermark: Bool) -> URL? {
        render(LetterDocument(name: name, contact: contact, text: text), backdrop: Color.white,
               fileName: "\(name.isEmpty ? "Cover" : name) Cover Letter", watermark: watermark)
    }

    /// How many pages the PDF of this resume has.
    static func pageCount(of resume: Resume) -> Int {
        var count = 1
        renderer(ResumeDocument(resume: resume)).render { size, draw in
            count = pageSlices(height: size.height, draw: draw).count
        }
        return count
    }

    private static func renderer<V: View>(_ view: V) -> ImageRenderer<V> {
        let renderer = ImageRenderer(content: view)
        renderer.proposedSize = ProposedViewSize(width: pageWidth, height: nil)
        return renderer
    }

    /// `backdrop` fills every page, so a colored sidebar also covers the margins.
    private static func render<V: View, B: View>(_ document: V, backdrop: B, fileName: String, watermark: Bool) -> URL? {
        let safeName = fileName.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName).pdf")
        try? FileManager.default.removeItem(at: url)
        let backdropPage = renderer(backdrop.frame(width: pageWidth, height: pageHeight))
        let watermarkPage = renderer(Watermark().frame(width: pageWidth, height: pageHeight, alignment: .bottom))

        var ok = false
        renderer(document).render { size, draw in
            var box = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
            guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return }
            let slices = pageSlices(height: size.height, draw: draw)
            for (page, slice) in slices.enumerated() {
                ctx.beginPDFPage(nil)
                backdropPage.render { _, drawBackdrop in drawBackdrop(ctx) }
                // PDF space is bottom-up: shift so that this page's slice of the tall view is visible.
                let top = pageHeight - (page == 0 ? 0 : margin)
                let length = slice.upperBound - slice.lowerBound
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: top - length, width: pageWidth, height: length))
                ctx.translateBy(x: 0, y: top - size.height + slice.lowerBound)
                draw(ctx)
                ctx.restoreGState()
                if watermark && page == slices.count - 1 {
                    watermarkPage.render { _, drawWatermark in drawWatermark(ctx) }
                }
                ctx.endPDFPage()
            }
            ctx.closePDF()
            ok = true
        }
        return ok ? url : nil
    }

    // MARK: Page breaks

    /// The part of the tall view that each page shows, in points from its top. Pages break between lines of text.
    nonisolated static func pageSlices(height: CGFloat, draw: (CGContext) -> Void) -> [Range<CGFloat>] {
        guard height > pageHeight + 0.5 else { return [0..<pageHeight] }
        let end = textEnd(height: height, draw: draw)
        var slices: [Range<CGFloat>] = []
        var start: CGFloat = 0
        while start < end {
            let limit = start + pageHeight - (slices.isEmpty ? margin : 2 * margin)
            if end <= limit {
                slices.append(start..<limit)
                break
            }
            // Search the lower part of the page for the last gap between two lines.
            let depth: CGFloat = 360
            let rows = blankRows(top: limit - depth, length: depth, height: height, draw: draw)
            let gap = lastGap(in: rows, atLeast: 3) ?? lastGap(in: rows, atLeast: 1)
            let cut = gap.map { limit - depth + CGFloat($0) / rowsPerPoint } ?? limit
            slices.append(start..<cut)
            start = cut
        }
        return slices
    }

    /// The last blank row that ends a run of at least `count` blank rows.
    nonisolated static func lastGap(in blank: [Bool], atLeast count: Int) -> Int? {
        var row = blank.count - 1
        while row >= 0 {
            guard blank[row] else { row -= 1; continue }
            var first = row
            while first > 0 && blank[first - 1] { first -= 1 }
            if row - first + 1 >= count { return row }
            row = first - 1
        }
        return nil
    }

    /// Where the last line ends. Below it there is only the document's own padding.
    nonisolated private static func textEnd(height: CGFloat, draw: (CGContext) -> Void) -> CGFloat {
        let depth: CGFloat = 160
        let rows = blankRows(top: height - depth, length: depth, height: height, draw: draw)
        guard let last = rows.lastIndex(of: false) else { return height }
        return height - depth + CGFloat(last + 1) / rowsPerPoint
    }

    nonisolated private static let rowsPerPoint: CGFloat = 2

    /// Draws a strip of the view and tells for each row of pixels whether it is free of text and lines.
    /// Along a free row the color changes at most once, at the edge of a sidebar.
    nonisolated static func blankRows(top: CGFloat, length: CGFloat, height: CGFloat, draw: (CGContext) -> Void) -> [Bool] {
        let width = Int(pageWidth * rowsPerPoint)
        let rows = Int(length * rowsPerPoint)
        guard let ctx = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: rows))
        ctx.scaleBy(x: rowsPerPoint, y: rowsPerPoint)
        ctx.translateBy(x: 0, y: top + length - height)
        draw(ctx)
        guard let data = ctx.data else { return [] }
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let rowBytes = ctx.bytesPerRow
        return (0..<rows).map { row in
            var changes = 0
            for x in 1..<width {
                let left = Int(pixels[row * rowBytes + x - 1])
                let right = Int(pixels[row * rowBytes + x])
                if abs(left - right) > 6 { changes += 1 }
                if changes > 1 { return false }
            }
            return true
        }
    }
}
