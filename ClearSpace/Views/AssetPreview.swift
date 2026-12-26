import SwiftUI
import Photos
import AVKit

struct PreviewRequest: Identifiable {
    let id = UUID()
    let assets: [PHAsset]
    let start: Int
    /// The photo that "Keep best" would keep, when looking at a similar group.
    var bestID: String?
    /// Whether the photos can be ticked here. Nothing is ever deleted from the preview.
    var selectable = false
}

/// Large look at one item before deciding, with its real size and date.
struct AssetPreview: View {
    let request: PreviewRequest
    @Binding var selected: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int

    init(request: PreviewRequest, selected: Binding<Set<String>>) {
        self.request = request
        _selected = selected
        _index = State(initialValue: request.start)
    }

    private var asset: PHAsset? {
        request.assets.indices.contains(index) ? request.assets[index] : nil
    }

    var body: some View {
        VStack(spacing: 14) {
            header
            if let asset {
                media(asset)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if asset.localIdentifier == request.bestID { BestTag().padding(12) }
                    }
                facts(asset)
                footer(asset)
            }
        }
        .padding(16)
        .background(Kit.page.ignoresSafeArea())
    }

    private var header: some View {
        HStack {
            Button { dismiss() } label: { KitCircleIcon(systemName: "xmark") }
                .accessibilityLabel("Close")
                .accessibilityIdentifier("previewClose")
            Spacer()
            Text("\(index + 1) of \(request.assets.count)").font(.headline).monospacedDigit()
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func media(_ asset: PHAsset) -> some View {
        if asset.mediaType == .video {
            VideoPreview(asset: asset).id(asset.localIdentifier)
        } else {
            AssetLargeImage(asset: asset, fit: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(asset.spokenName)
        }
    }

    private func facts(_ asset: PHAsset) -> some View {
        HStack(spacing: 8) {
            fact(ScanText.size(bytes: asset.fileSizeEstimate, count: 1), "Size")
            fact("\(asset.pixelWidth) × \(asset.pixelHeight)", "Pixels")
            fact(asset.dayText, "Date")
        }
        .kitCard(padding: 12)
    }

    private func fact(_ value: String, _ name: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(name).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func footer(_ asset: PHAsset) -> some View {
        HStack(spacing: 12) {
            step("chevron.left", "Previous", by: -1)
            if request.selectable {
                selectButton(asset)
            } else {
                Text(asset.localIdentifier == request.bestID ? "This one stays" : asset.isFavorite ? "Favorite, stays" : "Extra copy")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
            step("chevron.right", "Next", by: 1)
        }
        .frame(minHeight: 54)
    }

    @ViewBuilder private func selectButton(_ asset: PHAsset) -> some View {
        let isOn = selected.contains(asset.localIdentifier)
        Button {
            if isOn { selected.remove(asset.localIdentifier) } else { selected.insert(asset.localIdentifier) }
        } label: {
            Text(isOn ? "Selected" : "Select")
        }
        .buttonStyle(KitSecondaryButtonStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier("previewSelect")
    }

    private func step(_ icon: String, _ label: String, by delta: Int) -> some View {
        let target = index + delta
        let possible = request.assets.indices.contains(target)
        return Button { index = target } label: { KitCircleIcon(systemName: icon) }
            .buttonStyle(.plain)
            .opacity(possible ? 1 : 0.35)
            .disabled(!possible)
            .accessibilityLabel(label)
    }
}

/// Poster with a play button; the video itself is only loaded when asked for.
private struct VideoPreview: View {
    let asset: PHAsset
    @State private var player: AVPlayer?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        ZStack {
            if let player {
                VideoPlayer(player: player)
            } else {
                AssetLargeImage(asset: asset, fit: true).accessibilityHidden(true)
                playButton
            }
        }
        .onDisappear { player?.pause() }
    }

    private var playButton: some View {
        VStack(spacing: 10) {
            Button(action: load) {
                ZStack {
                    Circle().fill(Kit.gradient)
                    if loading {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill").font(.system(size: 26, weight: .semibold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 72, height: 72)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(loading)
            .accessibilityLabel("Play video, \(AssetThumb.duration(asset.duration))")
            .accessibilityIdentifier("previewPlay")
            if failed { PhotoTag(text: "Couldn't load this video") }
        }
    }

    private func load() {
        loading = true
        failed = false
        let opts = PHVideoRequestOptions()
        opts.isNetworkAccessAllowed = true
        PHImageManager.default().requestPlayerItem(forVideo: asset, options: opts) { item, _ in
            DispatchQueue.main.async {
                loading = false
                guard let item else { failed = true; return }
                let new = AVPlayer(playerItem: item)
                player = new
                new.play()
            }
        }
    }
}

/// Screen-sized image. Fills its frame (swipe card) or shows the whole photo (`fit`).
struct AssetLargeImage: View {
    let asset: PHAsset
    var fit = false
    @State private var image: UIImage?
    @State private var pending: PHImageRequestID?

    var body: some View {
        ZStack {
            Kit.tint
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: fit ? .fit : .fill)
            } else {
                ProgressView()
            }
        }
        .task(id: asset.localIdentifier) { load() }
    }

    @MainActor private func load() {
        image = nil
        // A slow answer for the previous photo must not replace the one on screen.
        if let pending { PHImageManager.default().cancelImageRequest(pending) }
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true
        let side = UIScreen.main.bounds.width * UIScreen.main.scale
        pending = PHImageManager.default().requestImage(
            for: asset, targetSize: CGSize(width: side, height: side * 1.3),
            contentMode: fit ? .aspectFit : .aspectFill, options: opts
        ) { img, _ in if let img { image = img } }
    }
}
