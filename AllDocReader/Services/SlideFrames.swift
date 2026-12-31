import CoreGraphics
import Foundation
import PDFKit
import UIKit

/// Finds the slides on the one tall page WebKit makes of a presentation, and cuts out exactly those.
///
/// WebKit lays the slides out on a grey page: a margin at the left and above each slide, none at the right, and
/// for a short presentation more grey below, as high as the web view. Cutting that page into equal parts took
/// the grey along and moved every slide off its centre.
enum SlideFrames {
    /// What `script` returns: the size of the web page, and left, top, width and height of its slide-shaped boxes.
    struct Found: Decodable, Equatable {
        let width: Double
        let height: Double
        let boxes: [[Double]]
    }

    /// Asks the web page for every element with the shape of a slide. `aspect` is height / width.
    static func script(aspect: CGFloat) -> String { script(aspects: [aspect]) }

    /// The shapes PowerPoint makes: 4:3, 16:9 and 16:10. For an old .ppt, whose own shape is not read here.
    static let usualAspects: [CGFloat] = [0.75, 0.5625, 0.625]

    static func script(aspects: [CGFloat]) -> String {
        let list: String = aspects.map { String(Double($0)) }.joined(separator: ", ")
        return [
            "(function () {",
            "var shapes = [\(list)];",
            "var out = [], all = document.getElementsByTagName('*');",
            "for (var i = 0; i < all.length; i++) {",
            "var r = all[i].getBoundingClientRect();",
            "var shape = r.height / r.width;",
            "if (r.width < 50 || !shapes.some(function (s) { return Math.abs(shape - s) <= 0.006; })) { continue; }",
            "out.push([r.left + window.pageXOffset, r.top + window.pageYOffset, r.width, r.height]);",
            "}",
            "var d = document.documentElement;",
            "return JSON.stringify({ width: d.scrollWidth, height: d.scrollHeight, boxes: out });",
            "})()",
        ].joined(separator: "\n")
    }

    /// The slides in the units of the PDF page, counted from its top left corner. Nil when the boxes do not fit
    /// the number of slides or the page.
    static func frames(_ found: Found, count: Int, page: CGSize) -> [CGRect]? {
        guard count > 0, found.width > 0, found.height > 0, page.width > 0, page.height > 0 else { return nil }
        // The PDF shows the whole web page, so both have the same shape.
        let webShape: Double = found.height / found.width
        let pdfShape = Double(page.height / page.width)
        if abs(webShape - pdfShape) > pdfShape * 0.03 { return nil }
        let boxes: [CGRect] = found.boxes.filter { $0.count == 4 }.map { CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) }
        // The slides are the widest boxes; a picture on a slide can have the same shape.
        let widest: CGFloat = boxes.map { $0.width }.max() ?? 0
        let wide: [CGRect] = boxes.filter { $0.width >= widest * 0.98 }.sorted { $0.minY < $1.minY }
        var slides: [CGRect] = []
        for box in wide {
            // A slide and its background are two boxes in the same place.
            if let last = slides.last, box.minY - last.minY < box.height / 2 { continue }
            slides.append(box)
        }
        if slides.count != count { return nil }
        let scale: CGFloat = page.width / CGFloat(found.width)
        let out: [CGRect] = slides.map {
            CGRect(x: $0.minX * scale, y: $0.minY * scale, width: $0.width * scale, height: $0.height * scale)
        }
        let fits: Bool = out.allSatisfy { $0.minX >= -1 && $0.minY >= -1 && $0.maxX <= page.width * 1.01 && $0.maxY <= page.height * 1.01 }
        return fits ? out : nil
    }

    /// The slides worked out from the grey margin at the top left: the way back when the web page gives no boxes.
    static func layout(page: CGSize, left: CGFloat, top: CGFloat, count: Int, aspect: CGFloat) -> [CGRect] {
        let width: CGFloat = max(page.width - left, 1)
        let height: CGFloat = width * aspect
        var step: CGFloat = height + top
        if count > 0 && step * CGFloat(count) > page.height * 1.01 { step = page.height / CGFloat(count) }
        var out: [CGRect] = []
        for i in 0..<max(count, 0) { out.append(CGRect(x: left, y: top + CGFloat(i) * step, width: width, height: height)) }
        return out
    }

    /// The slides when their number is not known: the boxes must follow each other down the whole page without a
    /// gap that could hide a slide of another shape. Nil when they do not.
    static func framesOfUnknownCount(_ found: Found, page: CGSize) -> [CGRect]? {
        for count in 1...max(found.boxes.count, 1) {
            guard let slides = frames(found, count: count, page: page), let last = slides.last else { continue }
            var bottom: CGFloat = 0
            for slide in slides {
                if slide.minY - bottom > slide.height * 0.25 { return nil }
                bottom = slide.maxY
            }
            // Grey below the last slide is only there when all slides fit in the web view.
            let short: Bool = page.height <= page.width * OfficePDFConverter.pageRect.height / OfficePDFConverter.pageRect.width * 1.05
            if page.height - bottom > last.height * 0.25 && !short { return nil }
            return slides
        }
        return nil
    }

    /// Width and height of the grey margin at the top left corner of a page, in the units of the page.
    static func margin(of page: PDFPage) -> (left: CGFloat, top: CGFloat) {
        let box = page.bounds(for: .mediaBox)
        let width = 1000
        let height = 200
        guard box.width > 0, box.height > 0 else { return (left: 0, top: 0) }
        let scale: CGFloat = CGFloat(width) / box.width
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            // The top of the page, 200 pixels of it.
            context.scaleBy(x: scale, y: scale)
            context.translateBy(x: -box.minX, y: -(box.maxY - CGFloat(height) / scale))
            page.draw(with: .mediaBox, to: context)
            return true
        }
        if !drawn { return (left: 0, top: 0) }
        func isMargin(_ x: Int, _ y: Int) -> Bool {
            let at: Int = (y * width + x) * 4
            let corner: Int = (width + 1) * 4
            var difference = 0
            for c in 0..<3 { difference += abs(Int(pixels[at + c]) - Int(pixels[corner + c])) }
            return difference < 24
        }
        var top = 0
        while top < height / 2 && isMargin(width / 2, top) { top += 1 }
        var left = 0
        while left < height / 2 && isMargin(left, height - 1) { left += 1 }
        // No edge within a tenth of the width: the slide has the colour of the margin.
        if top == height / 2 || left == height / 2 { return (left: 0, top: 0) }
        return (left: CGFloat(left) / scale, top: CGFloat(top) / scale)
    }

    /// One PDF page per slide, exactly as large as the slide.
    static func cut(_ tall: Data, found: String?, count: Int, aspect: CGFloat) -> Data {
        guard count > 0, let document = PDFDocument(data: tall), document.pageCount == 1, let page = document.page(at: 0) else {
            return OfficePDFConverter.cutIntoEqualPages(tall, count: count)
        }
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return tall }
        var slides: [CGRect]?
        if let found, let read = try? JSONDecoder().decode(Found.self, from: Data(found.utf8)) {
            slides = frames(read, count: count, page: box.size)
        }
        if slides == nil {
            let edge = margin(of: page)
            slides = layout(page: box.size, left: edge.left, top: edge.top, count: count, aspect: aspect)
        }
        guard let slides, !slides.isEmpty else { return tall }
        return pages(slides, of: page, box: box)
    }

    /// An old .ppt: one page per slide where the web page tells its slides, else landscape pages.
    static func cutUnknownCount(_ tall: Data, found: String?) -> Data {
        guard let found, let read = try? JSONDecoder().decode(Found.self, from: Data(found.utf8)),
              let document = PDFDocument(data: tall), document.pageCount == 1, let page = document.page(at: 0) else {
            return OfficePDFConverter.cutIntoPages(tall, aspect: 0.75)
        }
        let box = page.bounds(for: .mediaBox)
        guard let slides = framesOfUnknownCount(read, page: box.size) else {
            return OfficePDFConverter.cutIntoPages(tall, aspect: 0.75)
        }
        return pages(slides, of: page, box: box)
    }

    private static func pages(_ slides: [CGRect], of page: PDFPage, box: CGRect) -> Data {
        let first: CGRect = slides.first ?? box
        let bounds = CGRect(x: 0, y: 0, width: first.width, height: first.height)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { context in
            for slide in slides {
                autoreleasepool {
                    context.beginPage()
                    let cg = context.cgContext
                    cg.saveGState()
                    cg.clip(to: bounds)
                    // Flip to PDF space, then bring the slide's corner to the corner of the page.
                    cg.translateBy(x: 0, y: bounds.height)
                    cg.scaleBy(x: 1, y: -1)
                    cg.translateBy(x: -(box.minX + slide.minX), y: -(box.maxY - slide.minY - bounds.height))
                    page.draw(with: .mediaBox, to: cg)
                    cg.restoreGState()
                }
            }
        }
    }
}
