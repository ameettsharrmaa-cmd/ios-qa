import SwiftUI
import UIKit
import AVKit
import AVFoundation

/// Shows an attachment inside a bubble: inline media for Pro, a locked tile otherwise.
@MainActor
struct CVAttachmentView: View {
    let attachment: CVAttachment
    let chatID: UUID
    let isMe: Bool
    let onLocked: () -> Void
    let onOpen: (URL, CVMediaKind) -> Void

    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore

    private var ink: Color { isMe ? Color.white : CVTheme.accent }
    private var secondary: Color { isMe ? Color.white.opacity(0.88) : Color.secondary }

    var body: some View {
        if attachment.isOmitted {
            Label("\(attachment.kind.label) not included in the export", systemImage: attachment.kind.symbol)
                .font(.subheadline.italic())
                .foregroundStyle(secondary)
                .accessibilityIdentifier("omittedMedia")
        } else if let url = store.mediaURL(chat: chatID, fileName: attachment.fileName) {
            if attachment.kind.isViewable && !pro.isPro {
                lockedTile
            } else {
                file(url)
            }
        } else {
            Label("\(attachment.kind.label) · \(attachment.fileName ?? "")", systemImage: attachment.kind.symbol)
                .font(.subheadline)
                .foregroundStyle(secondary)
                .lineLimit(2)
                .accessibilityIdentifier("missingMedia")
        }
    }

    private var lockedTile: some View {
        Button(action: onLocked) {
            HStack(spacing: 10) {
                Image(systemName: attachment.kind.symbol).font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(attachment.kind.label).font(.subheadline.weight(.semibold))
                    Label("Unlock media with Pro", systemImage: "crown.fill").font(.caption)
                }
            }
            .foregroundStyle(ink)
            .padding(12)
            .frame(minHeight: 60, alignment: .leading)
            .background((isMe ? Color.white : Kit.blue).opacity(0.14), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("lockedMedia")
    }

    @ViewBuilder private func file(_ url: URL) -> some View {
        switch attachment.kind {
        case .photo, .sticker:
            Button { onOpen(url, attachment.kind) } label: { CVPhotoThumb(url: url) }
                .buttonStyle(.plain)
                .accessibilityLabel(attachment.kind.label)
                .accessibilityIdentifier("photoTile")
        case .video:
            Button { onOpen(url, .video) } label: { CVVideoThumb(url: url) }
                .buttonStyle(.plain)
                .accessibilityLabel("Play video")
                .accessibilityIdentifier("videoTile")
        case .audio:
            CVAudioRow(url: url, tint: ink, playInk: isMe ? Kit.blue : Color.white)
                .accessibilityIdentifier("audioTile")
        case .document, .contact, .other:
            ShareLink(item: url) {
                Label(url.lastPathComponent, systemImage: attachment.kind.symbol)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .foregroundStyle(ink)
                    .frame(minHeight: 44)
            }
            .accessibilityIdentifier("documentTile")
        }
    }
}

/// Fills the space it is given with a downsampled photo. The picture is dropped when it scrolls away, so a
/// long chat or a big gallery never holds every photo in memory.
struct CVPhotoFill: View {
    let url: URL
    let maxPixel: Int
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Kit.tint)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").foregroundStyle(Kit.blue.opacity(0.4))
                }
            }
            .clipped()
            .task(id: url) {
                let u = url
                let size = maxPixel
                let loaded = await Task.detached(priority: .userInitiated) { ChatExporter.thumbnail(u, maxPixel: size) }.value
                if !Task.isCancelled { image = loaded }
            }
            .onDisappear { image = nil }
    }
}

/// First frame of a video with a play button.
struct CVVideoFill: View {
    let url: URL
    let maxPixel: CGFloat
    var playSize: CGFloat = 44
    @State private var image: UIImage?

    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.75))
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFill() }
            }
            .clipped()
            .overlay {
                Image(systemName: "play.fill")
                    .font(.system(size: playSize * 0.4, weight: .semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: playSize, height: playSize)
                    .background(Color.white.opacity(0.94), in: Circle())
            }
            .task(id: url) {
                let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: maxPixel, height: maxPixel)
                if let frame = try? await generator.image(at: .zero), !Task.isCancelled {
                    image = UIImage(cgImage: frame.image)
                }
            }
            .onDisappear { image = nil }
    }
}

/// Photo inside a bubble. Narrower on small screens, always the same height, so rows never jump.
struct CVPhotoThumb: View {
    let url: URL

    var body: some View {
        CVPhotoFill(url: url, maxPixel: 700)
            .frame(maxWidth: 220)
            .frame(height: 165)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
    }
}

struct CVVideoThumb: View {
    let url: URL

    var body: some View {
        CVVideoFill(url: url, maxPixel: 600)
            .frame(maxWidth: 220)
            .frame(height: 140)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
    }
}

@MainActor
final class CVAudioModel: ObservableObject {
    @Published var isPlaying = false
    @Published var duration: Double = 0
    private var player: AVPlayer?
    private var endObserver: NSObjectProtocol?
    let url: URL

    init(url: URL) { self.url = url }

    func loadDuration() async {
        if let d = try? await AVURLAsset(url: url).load(.duration) {
            let seconds = d.seconds
            if seconds.isFinite { duration = seconds }
        }
    }

    func toggle() {
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if player == nil {
            let p = AVPlayer(url: url)
            player = p
            endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                                 object: p.currentItem, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.isPlaying = false
                    self?.player?.seek(to: .zero)
                }
            }
        }
        player?.play()
        isPlaying = true
    }

    func stop() {
        player?.pause()
        isPlaying = false
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }
}

struct CVAudioRow: View {
    let url: URL
    let tint: Color
    let playInk: Color
    private let levels: [CGFloat]
    @StateObject private var model: CVAudioModel

    init(url: URL, tint: Color, playInk: Color = .white) {
        self.url = url
        self.tint = tint
        self.playInk = playInk
        levels = KitWaveform.shape(18, seed: CVTheme.seed(url.lastPathComponent))
        _model = StateObject(wrappedValue: CVAudioModel(url: url))
    }

    var body: some View {
        HStack(spacing: 10) {
            Button { model.toggle() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(playInk)
                    .frame(width: 44, height: 44)
                    .background(tint, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.isPlaying ? "Pause" : "Play")
            KitWaveform(levels: levels, color: tint)
                .frame(minWidth: 60, idealWidth: 100, maxWidth: 160)
                .frame(height: 26)
            Text(timeString(model.duration)).font(.caption.monospacedDigit()).foregroundStyle(tint)
        }
        .task { await model.loadDuration() }
        .onDisappear { model.stop() }
    }

    private func timeString(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }
}

/// Something opened full screen. `photos` lets the viewer step to the neighbours.
struct CVMediaItem: Identifiable {
    let url: URL
    let kind: CVMediaKind
    var photos: [URL] = []
    var id: String { url.absoluteString }
}

extension View {
    func mediaCover(_ item: Binding<CVMediaItem?>) -> some View {
        fullScreenCover(item: item) { media in
            if media.kind == .video || media.kind == .audio {
                CVVideoScreen(url: media.url)
            } else {
                CVPhotoScreen(url: media.url, photos: media.photos)
            }
        }
    }
}

/// Full-screen player for videos (and audio from the media viewer).
struct CVVideoScreen: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let player {
                VideoPlayer(player: player).ignoresSafeArea(edges: .bottom)
            }
            Button {
                player?.pause()
                dismiss()
            } label: {
                KitHeroIcon(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .padding()
            .accessibilityLabel("Close")
            .accessibilityIdentifier("closeMedia")
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
        .onDisappear { player?.pause() }
    }
}

/// Full-screen photo. Only the photo on screen is in memory; swipe or use the arrows for the others.
struct CVPhotoScreen: View {
    let photos: [URL]
    @State private var index: Int
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    init(url: URL, photos: [URL] = []) {
        let all = photos.isEmpty ? [url] : photos
        self.photos = all
        _index = State(initialValue: all.firstIndex(of: url) ?? 0)
    }

    private var url: URL { photos[min(max(index, 0), photos.count - 1)] }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image { photo(image) }
            VStack {
                topBar
                Spacer()
                if photos.count > 1 { stepper }
            }
            .padding()
        }
        .task(id: index) {
            let u = url
            let loaded = await Task.detached(priority: .userInitiated) { ChatExporter.thumbnail(u, maxPixel: 2400) }.value
            if !Task.isCancelled { image = loaded }
        }
    }

    private func photo(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .scaleEffect(scale)
            .gesture(MagnifyGesture().onChanged { scale = max(1, min($0.magnification, 4)) }
                .onEnded { _ in withAnimation { scale = 1 } })
            .simultaneousGesture(DragGesture(minimumDistance: 40).onEnded { drag in
                guard scale == 1, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                step(drag.translation.width < 0 ? 1 : -1)
            })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Photo")
            .accessibilityIdentifier("photoViewer")
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { KitHeroIcon(systemName: "xmark") }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
                .accessibilityIdentifier("closeMedia")
            Spacer()
            ShareLink(item: url) { KitHeroIcon(systemName: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
        }
    }

    private var stepper: some View {
        HStack(spacing: 18) {
            Button { step(-1) } label: { KitHeroIcon(systemName: "chevron.left") }
                .disabled(index == 0)
                .opacity(index == 0 ? 0.4 : 1)
                .accessibilityLabel("Previous photo")
                .accessibilityIdentifier("previousPhoto")
            Text("\(index + 1) of \(photos.count)")
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .accessibilityIdentifier("photoPosition")
            Button { step(1) } label: { KitHeroIcon(systemName: "chevron.right") }
                .disabled(index >= photos.count - 1)
                .opacity(index >= photos.count - 1 ? 0.4 : 1)
                .accessibilityLabel("Next photo")
                .accessibilityIdentifier("nextPhoto")
        }
        .buttonStyle(.plain)
    }

    private func step(_ delta: Int) {
        let next = index + delta
        guard photos.indices.contains(next) else { return }
        index = next
        Haptics.tap()
    }
}
