import CoreImage
import Foundation
import UIKit
import Vision

/// Image work for the document scanner, all on the device:
/// perspective crop of a 4-corner selection, the four filters, text recognition, and the Word export.
enum ScanEngine {
    enum Filter: String, CaseIterable {
        case original, grayscale, bw, auto

        var label: String {
            switch self {
            case .auto: return "Auto"
            case .grayscale: return "Grayscale"
            case .bw: return "B&W"
            case .original: return "Original"
            }
        }
    }

    /// The picture upright with scale 1, no larger than `maxDimension` on its longer side.
    static func normalized(_ image: UIImage, maxDimension: CGFloat = 2000) -> UIImage {
        let size = image.size
        let longest: CGFloat = max(size.width, size.height)
        var target = CGSize(width: max(size.width.rounded(), 1), height: max(size.height.rounded(), 1))
        if longest > maxDimension {
            let scale = maxDimension / longest
            target = CGSize(width: max((size.width * scale).rounded(), 1), height: max((size.height * scale).rounded(), 1))
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: target))
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }

    /// Warps the quad tl, tr, br, bl (pixels of `src`, origin top-left) into an outW x outH rectangle.
    static func cropQuad(_ src: UIImage, tl: CGPoint, tr: CGPoint, br: CGPoint, bl: CGPoint, outW: Int, outH: Int) -> UIImage {
        let w: CGFloat = CGFloat(max(outW, 1))
        let h: CGFloat = CGFloat(max(outH, 1))
        guard let cg = src.cgImage, let filter = CIFilter(name: "CIPerspectiveCorrection") else { return src }
        let input = CIImage(cgImage: cg)
        let height = input.extent.height
        // Core Image has its origin at the bottom left.
        func flipped(_ p: CGPoint) -> CIVector { CIVector(x: p.x, y: height - p.y) }
        filter.setValue(input, forKey: kCIInputImageKey)
        filter.setValue(flipped(tl), forKey: "inputTopLeft")
        filter.setValue(flipped(tr), forKey: "inputTopRight")
        filter.setValue(flipped(br), forKey: "inputBottomRight")
        filter.setValue(flipped(bl), forKey: "inputBottomLeft")
        guard let output = filter.outputImage, !output.extent.isEmpty, !output.extent.isInfinite,
              let corrected = CIContext(options: nil).createCGImage(output, from: output.extent) else { return src }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: w, height: h)
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: corrected).draw(in: CGRect(origin: .zero, size: size))
        }
    }

    static func applyFilter(_ src: UIImage, _ filter: Filter) -> UIImage {
        switch filter {
        case .original: return src
        case .grayscale: return mapPixels(src) { r, g, b in
            let gray: Double = 0.213 * r + 0.715 * g + 0.072 * b
            return gray
        }
        case .auto: return mapPixels(src) { r, g, b in
            // Grayscale plus a contrast and brightness lift for a clean "document" look.
            let gray: Double = 0.213 * r + 0.715 * g + 0.072 * b
            return 1.5 * gray - 40
        }
        case .bw: return mapPixels(src) { r, g, b in
            let lum: Double = 0.299 * r + 0.587 * g + 0.114 * b
            return lum < 135 ? 0 : 255
        }
        }
    }

    /// Replaces every pixel by a gray value computed from its red, green and blue (0...255).
    private static func mapPixels(_ src: UIImage, _ gray: (Double, Double, Double) -> Double) -> UIImage {
        guard let cg = src.cgImage else { return src }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0 else { return src }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)
        let space = CGColorSpaceCreateDeviceRGB()
        let info: UInt32 = CGImageAlphaInfo.noneSkipLast.rawValue
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return false }
            context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        if !drawn { return src }
        pixels.withUnsafeMutableBufferPointer { buffer in
            var i = 0
            let count = buffer.count
            while i + 3 < count {
                let value: Double = gray(Double(buffer[i]), Double(buffer[i + 1]), Double(buffer[i + 2]))
                let byte = UInt8(min(max(value, 0), 255))
                buffer[i] = byte
                buffer[i + 1] = byte
                buffer[i + 2] = byte
                buffer[i + 3] = 255
                i += 4
            }
        }
        let made: CGImage? = pixels.withUnsafeMutableBytes { buffer -> CGImage? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: bytesPerRow, space: space, bitmapInfo: info) else { return nil }
            return context.makeImage()
        }
        guard let made else { return src }
        return UIImage(cgImage: made)
    }

    /// Saves a picture as a JPEG in the scratch folder and returns the file.
    static func saveJPEG(_ image: UIImage, quality: CGFloat = 0.9, prefix: String = "scan") -> URL? {
        guard let data = image.jpegData(compressionQuality: quality) else { return nil }
        let url = AppPaths.temporaryFile("\(prefix)_\(UUID().uuidString).jpg")
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }

    /// Recognised text of a page picture ("" when nothing is found).
    static func ocr(_ image: UIImage) async -> String {
        guard let cg = image.cgImage else { return "" }
        return await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let request = VNRecognizeTextRequest()
                request.recognitionLevel = .accurate
                request.usesLanguageCorrection = true
                do {
                    try VNImageRequestHandler(cgImage: cg, options: [:]).perform([request])
                } catch {
                    continuation.resume(returning: "")
                    return
                }
                let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
                continuation.resume(returning: lines.joined(separator: "\n"))
            }
        }
    }

    static let ocrNote = "Scanned with OCR — text is approximate; please proofread."
    static let noTextNote = "(No readable text found — page image below.)"

    /// A .docx from the scanned pages. A page whose text was recognised goes in as editable paragraphs;
    /// otherwise the page picture is embedded with a note.
    static func buildDocx(pages: [UIImage], ocrTexts: [String]) -> Data {
        var items: [DocxBuilder.Item] = [.paragraph(ocrNote, bold: false, italic: true, heading: 0)]
        for (index, page) in pages.enumerated() {
            if pages.count > 1 { items.append(.paragraph("Page \(index + 1)", bold: true, italic: false, heading: 0)) }
            let text: String = (index < ocrTexts.count ? ocrTexts[index] : "").trimmingCharacters(in: .whitespacesAndNewlines)
            if text.count >= 8 {
                for line in text.components(separatedBy: "\n") { items.append(DocxBuilder.text(line)) }
            } else {
                items.append(.paragraph(noTextNote, bold: false, italic: true, heading: 0))
                if let jpeg = page.jpegData(compressionQuality: 0.8) {
                    let ratio: Double = page.size.width > 0 ? Double(page.size.height / page.size.width) : 1.4
                    let widthPt = 400.0
                    let heightPt: Double = min(max(widthPt * ratio, 40), 640)
                    items.append(.image(jpeg, ext: "jpeg", widthPt: widthPt, heightPt: heightPt))
                }
            }
        }
        return DocxBuilder.build(items)
    }

    static func ensureExt(_ name: String, _ ext: String) -> String {
        var base = PDFTools.baseName(name)
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "scan" }
        return base + "." + ext
    }

    /// An invented page for `-sampleScan`: a photo of a sheet of paper on a dark desk, with a few lines of text.
    static func samplePage(_ number: Int) -> UIImage {
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(white: 0.25, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let paper = CGRect(x: 80, y: 100, width: 740, height: 1000)
            UIColor(white: 0.97, alpha: 1).setFill()
            context.fill(paper)
            let title: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 44), .foregroundColor: UIColor.black]
            let body: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 30), .foregroundColor: UIColor.black]
            ("Workshop notes \(number)" as NSString).draw(at: CGPoint(x: 130, y: 160), withAttributes: title)
            let lines: [String] = [
                "The oak shelf needs two coats of oil.",
                "Order twelve brass hooks on Monday.",
                "Sharpen the chisels before the class.",
                "Page \(number) of the sample scan.",
            ]
            for (i, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 130, y: 260 + CGFloat(i) * 70), withAttributes: body)
            }
        }
    }
}
