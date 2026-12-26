import SwiftUI
import Photos

/// Thumbnail that fills whatever frame it is given.
struct AssetFill: View {
    let asset: PHAsset
    /// Longest side it is shown at, in points; decides how many pixels are requested.
    var points: CGFloat = 120
    @State private var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Kit.tint
                }
            }
            .clipped()
            // A filled photo is larger than its frame: never let the hidden part take taps meant for a neighbour.
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task(id: asset.localIdentifier) { load() }
    }

    @MainActor private func load() {
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        let side = points * UIScreen.main.scale
        PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: side, height: side),
            contentMode: .aspectFill, options: opts
        ) { img, _ in if let img { image = img } }
    }
}

/// Square thumbnail of a fixed size, with the length of videos.
struct AssetThumb: View {
    let asset: PHAsset
    var size: CGFloat = 84

    var body: some View {
        AssetFill(asset: asset, points: size)
            .frame(width: size, height: size)
            .overlay(alignment: .bottomTrailing) {
                if asset.mediaType == .video { PhotoTag(text: Self.duration(asset.duration)).padding(4) }
            }
            .clipShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous))
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Small dark label that stays readable on any photo.
struct PhotoTag: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.55), in: Capsule())
    }
}

/// "Best" mark on the photo that stays.
struct BestTag: View {
    var body: some View {
        Text("BEST")
            .font(.caption2.weight(.heavy))
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Kit.blue, in: Capsule())
    }
}

/// Mosaic of real photos from the library: one big and up to four small.
struct PhotoCollage: View {
    let assets: [PHAsset]
    var compact = false
    let emptyIcon: String

    private var shown: [PHAsset] {
        let limit = compact ? 3 : 5
        return Array(assets.prefix(assets.count == 4 ? 3 : limit))
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        let list = shown
        if list.isEmpty {
            ZStack {
                Kit.tint
                Image(systemName: emptyIcon).font(.system(size: 30, weight: .semibold)).foregroundStyle(Kit.blue)
            }
        } else {
            HStack(spacing: 3) {
                tile(list[0], points: 200)
                if list.count == 2 {
                    tile(list[1], points: 200)
                } else if list.count >= 3 {
                    column(Array(list[1..<3]))
                }
                if list.count == 5 {
                    column(Array(list[3..<5]))
                }
            }
        }
    }

    private func column(_ pair: [PHAsset]) -> some View {
        VStack(spacing: 3) {
            ForEach(pair, id: \.localIdentifier) { tile($0, points: 120) }
        }
    }

    private func tile(_ asset: PHAsset, points: CGFloat) -> some View {
        AssetFill(asset: asset, points: points).id(asset.localIdentifier)
    }
}

/// One category on the home screen: collage, name, count and measured size. Use as a NavigationLink label.
struct CategoryCard: View {
    let title: String
    let detail: String
    let count: Int
    let bytes: Int64
    let assets: [PHAsset]
    let icon: String
    var compact = false

    private var sizeText: String { ScanText.size(bytes: bytes, count: count) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PhotoCollage(assets: assets, compact: compact, emptyIcon: icon)
                .frame(height: compact ? 104 : 148)
            if compact {
                VStack(alignment: .leading, spacing: 2) {
                    titleText
                    sizeLabel
                    detailText
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        titleText
                        detailText
                    }
                    Spacer(minLength: 0)
                    sizeLabel
                }
            }
        }
        .kitCard(padding: 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail), \(sizeText)")
    }

    private var titleText: some View {
        Text(title).font(.headline).foregroundStyle(Color.primary).lineLimit(1).minimumScaleFactor(0.8)
    }

    private var detailText: some View {
        Text(detail).font(.footnote).foregroundStyle(Color.secondary).lineLimit(1)
    }

    private var sizeLabel: some View {
        Text(sizeText)
            .font(.headline)
            .foregroundStyle(count == 0 ? Color.secondary : Kit.blue)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}
