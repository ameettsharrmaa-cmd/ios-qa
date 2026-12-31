import ImageIO
import SwiftUI
import UIKit

/// A picture of a Word file, in its own size or as wide as the screen allows.
@MainActor
struct DocxPictureView: View {
    let picture: DocxPicture
    let id: String

    @State private var image: UIImage?
    @State private var failed = false

    private var aspect: CGFloat {
        if picture.widthPt > 0 && picture.heightPt > 0 { return CGFloat(picture.widthPt / picture.heightPt) }
        if let image, image.size.height > 0 { return image.size.width / image.size.height }
        return 1.5
    }

    private var maxWidth: CGFloat { picture.widthPt > 0 ? CGFloat(picture.widthPt) : 468 }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable()
            } else if failed {
                // Windows drawings (EMF, WMF) cannot be shown on an iPhone.
                RoundedRectangle(cornerRadius: 6)
                    .fill(Pal.surfaceGray)
                    .overlay(Image(systemName: "photo").font(.system(size: 22)).foregroundStyle(Pal.textHint))
            } else {
                Color.clear
            }
        }
        .aspectRatio(max(aspect, 0.05), contentMode: .fit)
        .frame(maxWidth: maxWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(failed ? "Picture that cannot be shown" : "Picture")
        .accessibilityIdentifier(id)
        .task(id: picture.name) { await load() }
    }

    private func load() async {
        let data = picture.data
        let made: UIImage? = try? await Background.run { () throws -> UIImage in
            guard let small = DocxPictureView.thumbnail(data, maxPixels: 1400) else { throw FileStoreError.unreadable }
            return small
        }
        image = made
        failed = made == nil
    }

    /// The picture upright, read no larger than needed.
    nonisolated static func thumbnail(_ data: Data, maxPixels: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        guard let small = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: small)
    }
}
