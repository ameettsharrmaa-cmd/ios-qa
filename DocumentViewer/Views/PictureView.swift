import ImageIO
import SwiftUI
import UIKit

/// Reads photos for the viewer.
enum PictureLoader {
    static let endings: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "bmp", "tif", "tiff"]
    /// Longest side kept in memory: sharp when zoomed in, and a 48-megapixel photo does not fill the memory.
    static let maxPixels = 3000

    static func isPicture(_ fileName: String) -> Bool {
        endings.contains((fileName as NSString).pathExtension.lowercased())
    }

    /// The picture, turned the right way up, or `nil` when the file is no picture.
    static func load(_ url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// A photo, fitted to the screen at 100%. The zoom buttons and two fingers make it bigger; then it can be moved.
struct PictureView: View {
    let image: UIImage
    let name: String
    @Binding var zoom: Int

    @State private var zoomAtStart: Int?

    var body: some View {
        GeometryReader { area in
            let scale: CGFloat = fit(in: area.size) * CGFloat(zoom) / 100
            let width: CGFloat = image.size.width * scale
            let height: CGFloat = image.size.height * scale
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: width, height: height)
                    .accessibilityLabel("Photo " + name)
                    .accessibilityIdentifier("viewerPicture")
                    .frame(minWidth: area.size.width, minHeight: area.size.height)
            }
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        let start: Int = zoomAtStart ?? zoom
                        zoomAtStart = start
                        zoom = min(max(Int(CGFloat(start) * value.magnification), 50), 300)
                    }
                    .onEnded { _ in zoomAtStart = nil }
            )
        }
    }

    private func fit(in size: CGSize) -> CGFloat {
        guard image.size.width > 0, image.size.height > 0, size.width > 0, size.height > 0 else { return 1 }
        return min(size.width / image.size.width, size.height / image.size.height)
    }
}
