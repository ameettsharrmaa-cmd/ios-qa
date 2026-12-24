import SwiftUI

enum ViewerSource: Hashable {
    case library(UUID)
    case file(URL)
}

private enum ViewerSheet: String, Identifiable {
    case bookmarks, convert, voice
    var id: String { rawValue }
}

/// Opens a document in the right viewer and adds bookmarks, read aloud, convert and share.
struct DocumentViewerView: View {
    let source: ViewerSource
    /// Opens here instead of at the last read position (from the Bookmarks tab).
    var startAt: ReadingPosition? = nil
    /// Starts read aloud as soon as the document has loaded (the play button on the home screen).
    var autoListen = false
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @StateObject private var speech = SpeechReader()
    @State private var position: ReadingPosition?
    @State private var jump: ReadingPosition?
    @State private var speakRequest = 0
    @State private var sheet: ViewerSheet?
    @State private var showPaywall = false
    @State private var toast: String?
    @State private var showPlayer = false
    @State private var wantsPlayer = false
    @State private var autoListenDone = false

    private var item: DocItem? {
        if case .library(let id) = source { return library.item(id) }
        return nil
    }

    private var fileURL: URL? {
        switch source {
        case .library: return item.map { library.url(for: $0) }
        case .file(let url): return url
        }
    }

    private var kind: DocKind {
        if let item { return item.kind }
        if let fileURL { return DocKind.detect(url: fileURL) }
        return .unknown
    }

    private var title: String {
        item?.title ?? fileURL?.deletingPathExtension().lastPathComponent ?? "Document"
    }

    private var unitName: String { kind.viewer == .pdf ? "Page" : "Paragraph" }

    var body: some View {
        Group {
            if let url = fileURL, kind != .unknown {
                content(url)
            } else {
                ContentUnavailableView("This file isn't available", systemImage: "doc.questionmark",
                                       description: Text("It may have been removed from your library."))
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarItems }
        .safeAreaInset(edge: .bottom) {
            if speech.isActive {
                ReadAloudBar(speech: speech, onExpand: { showPlayer = true }, onVoice: { sheet = .voice })
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: speech.isActive)
        .sheet(item: $sheet) { s in sheetContent(s) }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .fullScreenCover(isPresented: $showPlayer) { player }
        .toast($toast)
        .onAppear {
            if let id = item?.id { library.markOpened(id) }
        }
        .onDisappear {
            // The full-screen player covers this screen; that must not end the reading.
            if !showPlayer { speech.stop() }
        }
        .onChange(of: speech.isActive) { _, active in
            if !active {
                showPlayer = false
            } else if wantsPlayer {
                wantsPlayer = false
                showPlayer = true
            }
        }
        .onChange(of: position) { _, newValue in
            guard let newValue else { return }
            if let id = item?.id { library.savePosition(id, newValue) }
            // The first position means the document has loaded.
            if autoListen && !autoListenDone {
                autoListenDone = true
                Task { await listenAfterPush() }
            }
        }
        .onChange(of: speech.notice) { _, newValue in
            if let newValue {
                wantsPlayer = false
                toast = newValue
                speech.notice = nil
            }
        }
    }

    @ViewBuilder private var player: some View {
        if let url = fileURL {
            ListenView(speech: speech, title: title, kind: kind, url: url, unitName: unitName, unitCount: position?.total ?? 0)
        }
    }

    /// Waits for the push animation: a cover presented during it would be dropped.
    private func listenAfterPush() async {
        try? await Task.sleep(nanoseconds: 700_000_000)
        guard pro.isPro, !speech.isActive else { return }
        wantsPlayer = true
        speakRequest += 1
    }

    @ViewBuilder private func content(_ url: URL) -> some View {
        let start = startAt ?? item?.position
        switch kind.viewer {
        case .pdf:
            PDFReaderView(url: url, startIndex: start?.index ?? 0, position: $position, jump: $jump,
                          speakRequest: $speakRequest, speech: speech)
        case .reader:
            TextReaderView(url: url, kind: kind, start: start, position: $position, jump: $jump,
                           speakRequest: $speakRequest, speech: speech)
        case .quickLook, .web:
            OfficeViewer(url: url, kind: kind)
        }
    }

    @ToolbarContentBuilder private var toolbarItems: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            if item != nil && kind.supportsPosition {
                Button { sheet = .bookmarks } label: { Image(systemName: "bookmark") }
                    .accessibilityLabel("Bookmarks")
                    .accessibilityIdentifier("bookmarksButton")
            }
            if kind.supportsReadAloud {
                Button { readAloud() } label: {
                    Image(systemName: speech.isActive ? "speaker.slash" : "speaker.wave.2")
                }
                .accessibilityLabel(speech.isActive ? "Stop reading" : "Read aloud")
                .accessibilityIdentifier("readAloudButton")
            }
            Menu {
                if let item {
                    Button { library.toggleFavorite(item.id); Haptics.tap() } label: {
                        Label(item.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                              systemImage: item.isFavorite ? "star.slash" : "star")
                    }
                }
                if kind != .pdf && kind != .unknown {
                    Button { if pro.isPro { sheet = .convert } else { showPaywall = true } } label: {
                        Label("Convert to PDF", systemImage: "arrow.down.doc")
                    }
                }
                if let url = fileURL {
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("moreMenu")
        }
    }

    @ViewBuilder private func sheetContent(_ s: ViewerSheet) -> some View {
        switch s {
        case .bookmarks:
            if let id = item?.id {
                BookmarksView(itemID: id, current: position, unit: unitName) { target in jump = target }
            }
        case .convert:
            if let url = fileURL {
                ConvertView(sourceURL: url, kind: kind, title: title)
            }
        case .voice:
            VoicePickerView(speech: speech)
        }
    }

    private func readAloud() {
        guard pro.isPro else { showPaywall = true; return }
        if speech.isActive {
            speech.stop()
        } else {
            wantsPlayer = true
            speakRequest += 1
        }
    }
}
