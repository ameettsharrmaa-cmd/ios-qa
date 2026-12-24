import SwiftUI

/// Filter chips with real counts. Kinds the chat does not have are left out.
@MainActor
struct MediaFilterBar: View {
    let counts: [CVMediaFilter: Int]
    @Binding var selection: CVMediaFilter

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(CVMediaFilter.allCases.filter { (counts[$0] ?? 0) > 0 }) { f in
                    Button { selection = f; Haptics.tap() } label: {
                        KitChip(title: "\(f.rawValue) \((counts[f] ?? 0).formatted())", selected: selection == f)
                    }
                    .buttonStyle(.plain)
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(selection == f ? [.isSelected] : [])
                    .accessibilityIdentifier("media-\(f.rawValue)")
                }
            }
        }
    }

    /// Keeps the current filter if it has files, else the first one that does.
    static func usable(_ current: CVMediaFilter, _ counts: [CVMediaFilter: Int]) -> CVMediaFilter {
        if (counts[current] ?? 0) > 0 { return current }
        return CVMediaFilter.allCases.first { (counts[$0] ?? 0) > 0 } ?? .photos
    }
}

/// Square photo or video cell. On the free plan it shows only that something is there.
@MainActor
struct MediaCell: View {
    let file: CVMediaFile
    let action: () -> Void
    @EnvironmentObject var pro: ProStore

    var body: some View {
        Button(action: action) {
            Color.clear
                .aspectRatio(1, contentMode: .fit)
                .overlay { picture }
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(pro.isPro ? "galleryItem" : "lockedGalleryItem")
    }

    private var label: String {
        var text = file.kind.label
        if let date = file.date { text += ", " + date.formatted(date: .abbreviated, time: .omitted) }
        return pro.isPro ? text : text + ", locked"
    }

    @ViewBuilder private var picture: some View {
        if !pro.isPro {
            Rectangle().fill(Kit.tint).overlay {
                VStack(spacing: 7) {
                    Image(systemName: file.kind.symbol).font(.system(size: 22, weight: .semibold))
                    Image(systemName: "lock.fill").font(.system(size: 12, weight: .semibold)).opacity(0.7)
                }
                .foregroundStyle(CVTheme.accent)
            }
        } else if file.kind == .video {
            CVVideoFill(url: file.url, maxPixel: 360, playSize: 32)
        } else {
            CVPhotoFill(url: file.url, maxPixel: 360)
        }
    }
}

/// Voice note or document as a card.
@MainActor
struct MediaRow: View {
    let file: CVMediaFile
    let onLocked: () -> Void
    @EnvironmentObject var pro: ProStore

    private var caption: String {
        file.date?.formatted(date: .abbreviated, time: .shortened) ?? file.kind.label
    }

    var body: some View {
        content.kitCard(padding: 12)
    }

    @ViewBuilder private var content: some View {
        if file.kind.isViewable && !pro.isPro {
            Button(action: onLocked) {
                line(icon: file.kind.symbol, title: file.kind.label, trailing: "lock.fill")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("lockedGalleryItem")
        } else if file.kind == .audio {
            VStack(alignment: .leading, spacing: 4) {
                CVAudioRow(url: file.url, tint: Kit.blue)
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        } else {
            ShareLink(item: file.url) {
                line(icon: file.kind.symbol, title: file.url.lastPathComponent, trailing: "square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("galleryFile")
        }
    }

    private func line(icon: String, title: String, trailing: String) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                Text(caption).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: trailing).font(.footnote.weight(.semibold)).foregroundStyle(CVTheme.accent)
                .accessibilityHidden(true)
        }
        .contentShape(Rectangle())
    }
}

/// The media of one chat, for the Gallery tab.
struct MediaShelf: Identifiable {
    let chat: CVChatMeta
    let files: [CVMediaFile]
    var id: UUID { chat.id }
}

/// Gallery tab: what every chat's export brought along, a few items per chat.
@MainActor
struct GalleryTab: View {
    let go: (CVRoute) -> Void
    let onLocked: () -> Void
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var shelves: [MediaShelf] = []
    @State private var loaded = false
    @State private var filter: CVMediaFilter = .photos
    @State private var media: CVMediaItem?

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    private var counts: [CVMediaFilter: Int] { CVMediaLibrary.counts(shelves.flatMap(\.files)) }
    private var total: Int { shelves.reduce(0) { $0 + $1.files.count } }

    var body: some View {
        CVHeroPage {
            KitHero(title: "Gallery", subtitle: loaded ? CVFormat.counted(total, "file") : " ") { EmptyView() }
        } content: {
            if !loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            } else if total == 0 {
                KitEmpty(systemName: "photo.on.rectangle.angled", title: "No media yet",
                         message: "Choose Attach Media when you export a chat.")
            } else {
                MediaFilterBar(counts: counts, selection: $filter)
                LazyVStack(spacing: 22) {
                    ForEach(shelves) { shelf in shelfView(shelf) }
                }
            }
        }
        .mediaCover($media)
        .task(id: store.chats) { await load() }
    }

    @ViewBuilder private func shelfView(_ shelf: MediaShelf) -> some View {
        let files = shelf.files.filter { CVMediaFilter(kind: $0.kind) == filter }
        if !files.isEmpty {
            VStack(spacing: 10) {
                shelfHeader(shelf.chat, count: files.count)
                if filter.isGrid {
                    LazyVGrid(columns: columns, spacing: 8) {
                        ForEach(files.prefix(6)) { file in
                            MediaCell(file: file) { open(file, among: files) }
                        }
                    }
                } else {
                    ForEach(files.prefix(3)) { file in MediaRow(file: file, onLocked: onLocked) }
                }
            }
        }
    }

    private func shelfHeader(_ chat: CVChatMeta, count: Int) -> some View {
        Button { go(.media(chat.id)) } label: {
            HStack(spacing: 10) {
                CVMonogram(name: chat.title, initials: chat.initials, size: 34)
                Text(chat.title).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                Text("See all \(count.formatted())").font(.subheadline.weight(.semibold)).foregroundStyle(CVTheme.accent)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("galleryChat")
    }

    private func open(_ file: CVMediaFile, among files: [CVMediaFile]) {
        guard pro.isPro else { onLocked(); return }
        media = CVMediaItem(url: file.url, kind: file.kind, photos: file.kind == .video ? [] : files.map(\.url))
    }

    /// Lists the media folders; no chat has to be decoded for this screen.
    private func load() async {
        let folders = store.chats.map { (chat: $0, folder: store.mediaFolder($0.id)) }
        let found = await Task.detached(priority: .userInitiated) { () -> [MediaShelf] in
            folders.map { MediaShelf(chat: $0.chat, files: CVMediaLibrary.files(in: $0.folder)) }
        }.value
        if Task.isCancelled { return }
        shelves = found.filter { !$0.files.isEmpty }
        filter = MediaFilterBar.usable(filter, counts)
        loaded = true
    }
}

/// Everything one chat's export brought along, by month, newest first.
@MainActor
struct ChatGalleryView: View {
    let chatID: UUID
    let go: (CVRoute) -> Void
    @EnvironmentObject var store: ChatStore
    @EnvironmentObject var pro: ProStore
    @State private var files: [CVMediaFile] = []
    @State private var counts: [CVMediaFilter: Int] = [:]
    @State private var months: [CVMediaMonth] = []
    @State private var loaded = false
    @State private var filter: CVMediaFilter = .photos
    @State private var media: CVMediaItem?
    @State private var showPaywall = false

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !loaded {
                    ProgressView().padding(.vertical, 60)
                } else if files.isEmpty {
                    KitEmpty(systemName: "photo.on.rectangle.angled", title: "No media in this chat",
                             message: "Export it again with Attach Media to add photos and voice notes.")
                } else {
                    MediaFilterBar(counts: counts, selection: $filter)
                    if !pro.isPro { unlockCard }
                    monthList
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Gallery")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .mediaCover($media)
        .onChange(of: filter) { _, _ in regroup() }
        .task { await load() }
    }

    @ViewBuilder private var monthList: some View {
        if filter.isGrid {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(months) { month in
                    Section {
                        ForEach(month.files) { file in cell(file) }
                    } header: {
                        monthHeader(month)
                    }
                }
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(months) { month in
                    Section {
                        ForEach(month.files) { file in
                            MediaRow(file: file) { showPaywall = true }.contextMenu { showInChat(file) }
                        }
                    } header: {
                        monthHeader(month)
                    }
                }
            }
        }
    }

    private func cell(_ file: CVMediaFile) -> some View {
        MediaCell(file: file) { open(file) }
            .contextMenu { showInChat(file) }
    }

    @ViewBuilder private func showInChat(_ file: CVMediaFile) -> some View {
        if let message = file.messageID {
            Button { go(.chat(chatID, message)) } label: {
                Label("Show in Chat", systemImage: "bubble.left.and.text.bubble.right")
            }
        }
    }

    private func monthHeader(_ month: CVMediaMonth) -> some View {
        HStack {
            Text(month.start.formatted(.dateTime.month(.wide).year())).font(.headline)
            Spacer()
            Text(month.files.count.formatted()).font(.footnote).foregroundStyle(.secondary)
        }
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("galleryMonth")
    }

    private var unlockCard: some View {
        Button { showPaywall = true } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: "crown.fill")
                Text("Unlock photos, videos and voice notes").font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("galleryUnlock")
    }

    private func open(_ file: CVMediaFile) {
        guard pro.isPro else { showPaywall = true; return }
        let photos = file.kind == .video ? [] : months.flatMap(\.files).map(\.url)
        media = CVMediaItem(url: file.url, kind: file.kind, photos: photos)
    }

    private func regroup() {
        months = CVMediaLibrary.months(files.filter { CVMediaFilter(kind: $0.kind) == filter })
    }

    private func load() async {
        guard !loaded else { return }
        let messages = await store.loadMessages(for: chatID)
        let folder = store.mediaFolder(chatID)
        files = await Task.detached(priority: .userInitiated) { CVMediaLibrary.files(from: messages, in: folder) }.value
        counts = CVMediaLibrary.counts(files)
        filter = MediaFilterBar.usable(filter, counts)
        regroup()
        loaded = true
    }
}
