import SwiftUI
import UIKit

enum ReaderSettings {
    static let sizeKey = "reader.size"
    static let wordKey = "reader.highlightWord"
    static let defaultSize = 20.0
    static let sizes: ClosedRange<Double> = 14...34
}

/// The chapter's text, following the voice.
@MainActor
struct ReadAlongView: View {
    @EnvironmentObject var player: ListenPlayer
    @AppStorage(ReaderSettings.sizeKey) private var size = ReaderSettings.defaultSize
    @AppStorage(ReaderSettings.wordKey) private var highlightWord = true
    @State private var following = true
    @State private var sheet: PlayerSheet?
    @State private var toast: String?

    var body: some View {
        reader
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { panel }
            .navigationTitle(player.book?.chapterTitleOrTitle(player.chapterIndex) ?? "")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { sheet = .chapters } label: { Label("Chapters", systemImage: "list.bullet") }
                        .accessibilityIdentifier("readChapters")
                    Button(action: toggleBookmark) {
                        Label(player.currentBookmark == nil ? "Add bookmark" : "Remove bookmark",
                              systemImage: player.currentBookmark == nil ? "bookmark" : "bookmark.fill")
                    }
                    .disabled(!player.isReady)
                    .accessibilityIdentifier("readBookmark")
                }
            }
            .sheet(item: $sheet) { PlayerSheetView(sheet: $0) }
            .toast($toast)
            .foregroundStyle(Color.primary)
    }

    private var reader: some View {
        ReadAlongText(
            words: player.words,
            text: player.text,
            contentID: "\(player.bookID?.uuidString ?? "")-\(player.chapterIndex)-\(player.isReady)",
            fontSize: CGFloat(size),
            sentence: player.sentenceRange,
            highlightWord: highlightWord,
            following: following,
            onTap: { offset in
                following = true
                player.seek(toOffset: offset)
            },
            onDrag: { following = false }
        )
        .ignoresSafeArea(edges: .horizontal)
        .overlay { if !player.isReady { ProgressView() } }
        .overlay(alignment: .bottom) { if !following { returnButton } }
    }

    private var returnButton: some View {
        Button { following = true } label: {
            Label("Back to the voice", systemImage: "arrow.up.and.down.text.horizontal")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Kit.blue, in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.bottom, 12)
        .accessibilityIdentifier("followButton")
    }

    private var panel: some View {
        VStack(spacing: 10) {
            ProgressLine(value: player.chapterProgress)
            HStack(spacing: 0) {
                sizeButton("textformat.size.smaller", "Smaller text", "textSmaller", -2)
                TransportControls(color: Kit.blue, playIcon: .white, playSize: 62)
                sizeButton("textformat.size.larger", "Larger text", "textLarger", 2)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(Kit.card.ignoresSafeArea(edges: .bottom))
    }

    private func sizeButton(_ icon: String, _ label: String, _ id: String, _ step: Double) -> some View {
        let next = size + step
        return Button { size = next } label: {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 46, height: 46)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(!ReaderSettings.sizes.contains(next))
        .opacity(ReaderSettings.sizes.contains(next) ? 1 : 0.4)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func toggleBookmark() {
        Haptics.tap()
        toast = player.toggleBookmark() ? "Bookmark added" : "Bookmark removed"
    }
}

/// UITextView handles very long chapters smoothly and knows which character was tapped.
@MainActor
struct ReadAlongText: UIViewRepresentable {
    @ObservedObject var words: WordTracker
    let text: String
    let contentID: String
    let fontSize: CGFloat
    let sentence: NSRange?
    let highlightWord: Bool
    let following: Bool
    let onTap: (Int) -> Void
    let onDrag: () -> Void

    private static let sentenceColor = UIColor(Kit.blue).withAlphaComponent(0.16)
    private static let wordColor = UIColor(Kit.blue).withAlphaComponent(0.38)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        // TextKit 1: exact line positions for scrolling and taps.
        let view = UITextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = false
        view.alwaysBounceVertical = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 18, left: 18, bottom: 40, right: 18)
        view.layoutManager.allowsNonContiguousLayout = true
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "readAlongText"
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onTap = onTap
        coordinator.onDrag = onDrag
        let scaled = UIFontMetrics(forTextStyle: .body).scaledValue(for: fontSize, compatibleWith: view.traitCollection)
        let key = "\(contentID)-\(scaled)"
        var mustScroll = following && !coordinator.wasFollowing
        if coordinator.key != key {
            coordinator.key = key
            coordinator.sentence = nil
            coordinator.word = nil
            view.attributedText = Self.styled(text, size: scaled)
            view.setContentOffset(CGPoint(x: 0, y: -view.adjustedContentInset.top), animated: false)
            mustScroll = following
        }
        coordinator.wasFollowing = following

        let word = highlightWord ? words.range : nil
        if coordinator.sentence != sentence || coordinator.word != word {
            if coordinator.sentence != sentence, following { mustScroll = true }
            paint(view.textStorage, coordinator, word)
        }
        if mustScroll, let sentence {
            // After SwiftUI has given the view its size.
            DispatchQueue.main.async { Self.scroll(view, to: sentence) }
        }
    }

    private func paint(_ storage: NSTextStorage, _ coordinator: Coordinator, _ word: NSRange?) {
        let length = storage.length
        storage.beginEditing()
        for old in [coordinator.sentence, coordinator.word] {
            if let old, NSMaxRange(old) <= length { storage.removeAttribute(.backgroundColor, range: old) }
        }
        if let sentence, NSMaxRange(sentence) <= length {
            storage.addAttribute(.backgroundColor, value: Self.sentenceColor, range: sentence)
        }
        if let word, NSMaxRange(word) <= length {
            storage.addAttribute(.backgroundColor, value: Self.wordColor, range: word)
        }
        storage.endEditing()
        coordinator.sentence = sentence
        coordinator.word = word
    }

    private static func styled(_ text: String, size: CGFloat) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = size * 0.32
        paragraph.paragraphSpacing = size * 0.75
        let base = UIFont.systemFont(ofSize: size)
        let serif = base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: size) } ?? base
        return NSAttributedString(string: text, attributes: [
            .font: serif, .foregroundColor: UIColor.label, .paragraphStyle: paragraph
        ])
    }

    /// Puts the sentence about a third of the way down the screen.
    private static func scroll(_ view: UITextView, to range: NSRange) {
        guard view.bounds.height > 0, NSMaxRange(range) <= view.textStorage.length else { return }
        let manager = view.layoutManager
        manager.ensureLayout(forCharacterRange: NSRange(location: 0, length: NSMaxRange(range)))
        let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        let rect = manager.boundingRect(forGlyphRange: glyphs, in: view.textContainer)
        let inset = view.adjustedContentInset
        let top = -inset.top
        let bottom = max(top, view.contentSize.height - view.bounds.height + inset.bottom)
        let target = rect.minY + view.textContainerInset.top - view.bounds.height * 0.3
        let animated = !UIAccessibility.isReduceMotionEnabled
        view.setContentOffset(CGPoint(x: 0, y: min(max(target, top), bottom)), animated: animated)
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var key = ""
        var sentence: NSRange?
        var word: NSRange?
        var wasFollowing = true
        var onTap: (Int) -> Void = { _ in }
        var onDrag: () -> Void = {}

        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view as? UITextView, view.textStorage.length > 0 else { return }
            var point = gesture.location(in: view)
            point.x -= view.textContainerInset.left
            point.y -= view.textContainerInset.top
            let index = view.layoutManager.characterIndex(for: point, in: view.textContainer,
                                                          fractionOfDistanceBetweenInsertionPoints: nil)
            onTap(index)
        }

        func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { onDrag() }
    }
}
