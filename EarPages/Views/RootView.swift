import SwiftUI

@MainActor
struct RootView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var meter: SpeedMeter
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var imports: ImportCenter
    @EnvironmentObject var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        messages
            .sheet(item: $router.sheet, onDismiss: { router.sheetClosed() }) { sheetView($0) }
            .fullScreenCover(isPresented: $router.showPlayer) { PlayerView() }
            .fileImporter(isPresented: $router.showPicker, allowedContentTypes: router.pick.types) { result in
                if case .success(let url) = result { imports.importFile(url, into: library) }
            }
            .alert(imports.failure?.title ?? "", isPresented: failureShown, presenting: imports.failure) { _ in
                Button("OK", role: .cancel) {}
            } message: { failure in
                Text(failure.message)
            }
            .onOpenURL { url in Task { await pro.settle(); openIncoming(url) } }
            .onAppear(perform: connect)
            .onChange(of: pro.isPro) { _, isPro in player.isPro = isPro }
            .onChange(of: imports.added) { _, added in bookAdded(added) }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { library.retryLoading() } else { _ = library.saveNow() }
            }
            .task(id: player.voiceIdentifier) { await timeVoice() }
    }

    private var messages: some View {
        screen
            .alert("Your library", isPresented: problemShown, presenting: library.problem) { _ in
                Button("OK", role: .cancel) {}
            } message: { Text($0) }
            .onChange(of: player.notice) { _, notice in
                // The full player shows its own notices.
                guard let notice, !router.showPlayer else { return }
                router.toast = notice
                player.notice = nil
            }
    }

    private var screen: some View {
        tabContent
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .overlay { if imports.isRunning { ImportOverlay() } }
            .toast($router.toast)
            .tint(Kit.blue)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch router.tab {
        case .library: HomeView()
        case .bookmarks: BookmarksView()
        case .voices: VoicesView()
        case .settings: SettingsView()
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            if player.bookID != nil { MiniPlayer() }
            KitTabBar(tabs: [
                KitTab(EPTab.library, "Library", "books.vertical.fill"),
                KitTab(EPTab.bookmarks, "Bookmarks", "bookmark.fill"),
                KitTab(EPTab.voices, "Voices", "waveform"),
                KitTab(EPTab.settings, "Settings", "gearshape.fill")
            ], selection: $router.tab, actionIcon: "plus", actionLabel: "Add a book", actionID: "addButton") {
                router.show(.add)
            }
        }
    }

    @ViewBuilder
    private func sheetView(_ item: EPSheet) -> some View {
        switch item {
        case .add: AddSheet()
        case .paste: PasteSheet()
        case .paywall: PaywallView()
        case .scan(let id): ScanSheet(bookID: id)
        }
    }

    private var failureShown: Binding<Bool> {
        Binding(get: { imports.failure != nil }, set: { if !$0 { imports.failure = nil } })
    }

    /// Waits until the player or a sheet is closed: an alert can't appear below them.
    private var problemShown: Binding<Bool> {
        Binding(get: { library.problem != nil && !router.showPlayer && router.sheet == nil },
                set: { if !$0 { library.problem = nil } })
    }

    private func connect() {
        player.attach(library: library, meter: meter)
        player.isPro = pro.isPro
    }

    private func openIncoming(_ url: URL) {
        guard url.isFileURL else { return }
        router.showPlayer = false
        guard LibraryLogic.canAdd(library.books, isPro: pro.isPro) else { return router.show(.paywall) }
        router.sheet = nil
        router.tab = .library
        imports.importFile(url, into: library)
    }

    private func bookAdded(_ added: ImportCenter.Added?) {
        guard let added else { return }
        imports.added = nil
        router.tab = .library
        Haptics.success()
        if added.needsScan {
            router.show(.scan(added.bookID))
        } else if added.skippedFiles > 0 {
            router.toast = added.skippedFiles == 1 ? "Added. One damaged part was left out."
                : "Added. \(added.skippedFiles) damaged parts were left out."
        } else {
            router.toast = "Added to your library"
        }
    }

    /// Times the chosen voice once, silently, while nothing is playing.
    private func timeVoice() async {
        try? await Task.sleep(nanoseconds: 1_500_000_000)
        guard !Task.isCancelled, !player.isPlaying else { return }
        await meter.measureIfNeeded(player.voice)
    }
}

/// Shown while a file is being turned into chapters.
@MainActor
struct ImportOverlay: View {
    @EnvironmentObject var imports: ImportCenter

    var body: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 16) {
                KitIconBox(systemName: "book.pages.fill", size: 64)
                Text(imports.name).font(.headline).lineLimit(2).multilineTextAlignment(.center)
                ProgressView(value: imports.progress)
                    .tint(Kit.blue)
                    .accessibilityLabel("Preparing chapters")
                Button("Cancel") { imports.cancel() }
                    .buttonStyle(KitSecondaryButtonStyle())
                    .accessibilityIdentifier("cancelImport")
            }
            .padding(22)
            .frame(maxWidth: 300)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .accessibilityAddTraits(.isModal)
    }
}

/// Small player above the bottom bar.
@MainActor
struct MiniPlayer: View {
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter

    var body: some View {
        if let book = player.book {
            HStack(spacing: 4) {
                Button { router.showPlayer = true } label: { info(book) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(book.title), \(book.chapterTitleOrTitle(player.chapterIndex))")
                    .accessibilityHint("Opens the player")
                    .accessibilityIdentifier("miniPlayer")
                Button { player.toggle() } label: {
                    icon(player.isPlaying ? "pause.fill" : "play.fill", Kit.blue)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                .accessibilityIdentifier("miniPlayPause")
                Button { player.pause(); player.close() } label: { icon("xmark", .secondary) }
                    .accessibilityLabel("Close player")
                    .accessibilityIdentifier("miniClose")
            }
            .buttonStyle(.plain)
            .padding(8)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(alignment: .bottom) { ProgressLine(value: book.progress).padding(.horizontal, 18) }
            .shadow(color: .black.opacity(0.10), radius: 10, y: 3)
            .padding(.horizontal, 14)
            .padding(.top, 6)
        }
    }

    private func info(_ book: EPBook) -> some View {
        HStack(spacing: 11) {
            BookCover(book: book, corner: 7).frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(book.title).font(.subheadline.weight(.semibold))
                Text(book.chapterTitleOrTitle(player.chapterIndex)).font(.caption).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(color)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
    }
}
