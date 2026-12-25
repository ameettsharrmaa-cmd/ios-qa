import SwiftUI

enum PlayerSheet: String, Identifiable {
    case chapters, speed, sleep
    var id: String { rawValue }
}

/// Full-screen player.
@MainActor
struct PlayerView: View {
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @State private var sheet: PlayerSheet?
    @State private var showText = false
    @State private var toast: String?

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ScrollView {
                    if let book = player.book {
                        content(book, geo.size).frame(minHeight: geo.size.height)
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(background)
            .foregroundStyle(.white)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(isPresented: $showText) { ReadAlongView() }
        }
        .tint(Kit.blue)
        .toast($toast)
        .sheet(item: $sheet) { PlayerSheetView(sheet: $0) }
        .onChange(of: player.bookID) { _, id in if id == nil { dismiss() } }
        .onChange(of: player.notice) { _, notice in
            guard let notice else { return }
            toast = notice
            player.notice = nil
        }
    }

    private var background: some View {
        ZStack {
            LinearGradient(colors: [Kit.blue, Color(red: 0.05, green: 0.12, blue: 0.32)], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Kit.sky.opacity(0.6), .clear], center: .top, startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }

    private func content(_ book: EPBook, _ size: CGSize) -> some View {
        VStack(spacing: 18) {
            topBar
            Spacer(minLength: 0)
            BookCover(book: book, corner: 24)
                .frame(height: min(max(size.height * 0.38, 170), 340))
                .shadow(color: .black.opacity(0.35), radius: 22, y: 12)
            VStack(spacing: 5) {
                Text(book.title).font(.title2.bold()).lineLimit(2).accessibilityIdentifier("playerTitle")
                Text(book.chapterTitleOrTitle(player.chapterIndex))
                    .font(.subheadline)
                    .opacity(0.85)
                    .lineLimit(2)
                    .accessibilityIdentifier("playerChapter")
            }
            .multilineTextAlignment(.center)
            Spacer(minLength: 0)
            ChapterScrubber()
            TransportControls(color: .white, playIcon: Kit.blue, playSize: 82)
            bottomRow
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 14)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { KitHeroIcon(systemName: "chevron.down") }
                .accessibilityLabel("Close player")
                .accessibilityIdentifier("playerClose")
            Spacer()
            Text("Now playing").font(.headline)
            Spacer()
            Button(action: toggleBookmark) {
                KitHeroIcon(systemName: player.currentBookmark == nil ? "bookmark" : "bookmark.fill")
            }
            .accessibilityLabel(player.currentBookmark == nil ? "Add bookmark" : "Remove bookmark")
            .disabled(!player.isReady)
            .accessibilityIdentifier("bookmarkButton")
        }
        .padding(.top, 6)
    }

    private var bottomRow: some View {
        HStack(alignment: .top, spacing: 0) {
            option(SpeedCurve.label(player.effectiveSpeed), "Speed", nil, "speedButton") { sheet = .speed }
            option(nil, "Sleep", player.sleep == .off ? "moon" : "moon.fill", "sleepButton") { sheet = .sleep }
            option(nil, "Chapters", "list.bullet", "chaptersButton") { sheet = .chapters }
            option(nil, "Read along", "text.alignleft", "readAlongButton") { showText = true }
        }
    }

    private func option(_ value: String?, _ title: String, _ icon: String?, _ id: String,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Group {
                    if let value {
                        Text(value).font(.system(size: 16, weight: .bold))
                    } else {
                        Image(systemName: icon ?? "circle").font(.system(size: 18, weight: .semibold))
                    }
                }
                .frame(width: 52, height: 44)
                .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value.map { "\(title), \($0)" } ?? title)
        .accessibilityIdentifier(id)
    }

    private func toggleBookmark() {
        Haptics.tap()
        toast = player.toggleBookmark() ? "Bookmark added" : "Bookmark removed"
    }
}

/// Back one sentence, play or pause, forward one sentence.
@MainActor
struct TransportControls: View {
    @EnvironmentObject var player: ListenPlayer
    let color: Color
    let playIcon: Color
    let playSize: CGFloat

    var body: some View {
        HStack(spacing: 30) {
            skip("backward.end.fill", "Previous sentence", "previousSentence") { player.previousSentence() }
            Button {
                Haptics.tap()
                player.toggle()
            } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: playSize * 0.38, weight: .bold))
                    .foregroundStyle(playIcon)
                    .frame(width: playSize, height: playSize)
                    .background(color, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
            .accessibilityIdentifier("playPause")
            skip("forward.end.fill", "Next sentence", "nextSentence") { player.nextSentence() }
        }
        .frame(maxWidth: .infinity)
    }

    private func skip(_ icon: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 56, height: 56)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

/// Place in the chapter. The bars show how long the sentences are along the way; drag to move.
@MainActor
struct ChapterScrubber: View {
    @EnvironmentObject var player: ListenPlayer
    @State private var dragging: Double?

    private var shown: Double { dragging ?? player.chapterProgress }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                KitWaveform(levels: SentenceBars.levels(player.sentences, count: 44), progress: shown)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { dragging = fraction($0.location.x, geo.size.width) }
                            .onEnded { value in
                                player.seek(toFraction: fraction(value.location.x, geo.size.width))
                                dragging = nil
                            }
                    )
            }
            .frame(height: 52)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Place in chapter")
            .accessibilityValue("\(Int(shown * 100)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: player.nextSentence()
                case .decrement: player.previousSentence()
                @unknown default: break
                }
            }
            .accessibilityIdentifier("scrubber")
            HStack {
                Text("\(Int(shown * 100))%")
                Spacer()
                if player.isReady { Text(ListenTime.label(player.secondsLeftInChapter) + " left in chapter") }
            }
            .font(.caption.monospacedDigit())
            .opacity(0.85)
        }
    }

    private func fraction(_ x: CGFloat, _ width: CGFloat) -> Double {
        width > 0 ? Double(min(max(x / width, 0), 1)) : 0
    }
}

/// Bar heights from the real sentence lengths. Pure, unit-tested.
enum SentenceBars {
    static func levels(_ sentences: [NSRange], count: Int) -> [CGFloat] {
        guard let last = sentences.last, count > 0 else { return Array(repeating: 0.1, count: max(count, 0)) }
        let end = max(NSMaxRange(last), 1)
        let longest = max(sentences.map(\.length).max() ?? 1, 1)
        return (0..<count).map { i in
            let offset = end * i / count
            let length = sentences[SentenceSplitter.index(at: offset, in: sentences)].length
            return 0.15 + 0.85 * CGFloat(Double(length) / Double(longest)).squareRoot()
        }
    }
}
