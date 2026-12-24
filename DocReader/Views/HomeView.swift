import SwiftUI

private struct HeroBottomKey: PreferenceKey {
    static let defaultValue: CGFloat = .greatestFiniteMagnitude
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

/// Scrolling page made of a blue hero and a white sheet. Once the hero has scrolled away,
/// a blue strip stays behind the status bar so the clock never sits on top of cards.
struct HeroPage<Hero: View, Content: View>: View {
    let hero: Hero
    let content: Content
    @State private var heroGone = false

    init(@ViewBuilder hero: () -> Hero, @ViewBuilder content: () -> Content) {
        self.hero = hero()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero.background(heroReader)
                KitSheet { content }
            }
            .padding(.bottom, 20)
        }
        .coordinateSpace(name: "heroPage")
        .onPreferenceChange(HeroBottomKey.self) { bottom in heroGone = bottom < 30 }
        .background(Kit.page.ignoresSafeArea())
        .overlay(alignment: .top) {
            if heroGone {
                Color.clear.frame(height: 0).background(Kit.blue, ignoresSafeAreaEdges: .top)
            }
        }
    }

    private var heroReader: some View {
        GeometryReader { geo in
            Color.clear.preference(key: HeroBottomKey.self, value: geo.frame(in: .named("heroPage")).maxY)
        }
    }
}

/// Library tab: continue-reading hero, type tiles and the recent files.
struct HomeView: View {
    @ObservedObject var actions: ItemActionCenter
    let go: (LibraryRoute) -> Void
    let onImport: () -> Void
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @State private var group: FileGroup?
    @State private var tag: TagColor?

    /// The home screen shows this many files until a filter is chosen; "See all" has the rest.
    private static let recentCount = 8

    private var filtering: Bool { group != nil || tag != nil }
    private var current: DocItem? { LibraryLogic.continueReading(library.items) }

    private var visible: [DocItem] {
        let all = LibraryLogic.apply(LibraryQuery(tag: tag, sort: .recent, group: group), to: library.items)
        return filtering ? all : Array(all.prefix(Self.recentCount))
    }

    private var usedTags: [TagColor] {
        TagColor.allCases.filter { tag in library.items.contains { $0.tags.contains(tag) } }
    }

    private var listTitle: String {
        if let group { return group.name }
        if let tag { return "\(tag.name) tag" }
        return "Recent files"
    }

    private var countText: String {
        let n = library.items.count
        return n == 0 ? "Every document in one place" : "\(n) document\(n == 1 ? "" : "s") on this iPhone"
    }

    var body: some View {
        HeroPage {
            KitHero(eyebrow: "Doc Reader", title: current == nil ? "Library" : "Keep reading", subtitle: countText) {
                heroButtons
            } extra: {
                if let current {
                    ContinuePanel(item: current, url: library.url(for: current)) {
                        go(.item(current.id))
                    } listen: {
                        if pro.isPro { go(.listen(current.id)) } else { actions.showPaywall = true }
                    }
                }
            }
        } content: {
            if library.items.isEmpty {
                emptyShelf
            } else {
                shelf
            }
        }
    }

    private var heroButtons: some View {
        HStack(spacing: 10) {
            if !library.items.isEmpty {
                Button { go(.allFiles(searching: true)) } label: { KitHeroIcon(systemName: "magnifyingglass") }
                    .accessibilityLabel("Search")
                    .accessibilityIdentifier("searchButton")
            }
            Button { actions.showPaywall = true } label: { KitHeroIcon(systemName: pro.isPro ? "crown.fill" : "crown") }
                .accessibilityLabel(pro.isPro ? "Doc Reader Pro" : "Go Pro")
                .accessibilityIdentifier("proButton")
        }
        .buttonStyle(.plain)
    }

    private var emptyShelf: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: "books.vertical", title: "Your shelf is empty",
                     message: "Word, Excel, PowerPoint, iWork, PDF, text and images all open here.")
            Button(action: onImport) { Label("Import Files", systemImage: "plus") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("emptyImportButton")
        }
    }

    @ViewBuilder private var shelf: some View {
        TypeTiles(counts: LibraryLogic.groupCounts(library.items), selection: $group)
        if !usedTags.isEmpty {
            TagFilterBar(tags: usedTags, selection: $tag)
        }
        HStack {
            KitSectionTitle(listTitle)
            Button { go(.allFiles(searching: false)) } label: {
                Text("See all")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(minWidth: 60, minHeight: 44, alignment: .trailing)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("seeAllButton")
        }
        if visible.isEmpty {
            KitEmpty(systemName: "doc", title: "Nothing here yet", message: "No files match this filter.")
        } else {
            LazyVStack(spacing: 12) {
                ForEach(visible) { item in
                    ItemCard(item: item, actions: actions) { id in go(.item(id)) }
                }
            }
        }
        if !pro.isPro {
            Button { actions.showPaywall = true } label: { FreeMeter(count: library.items.count) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("freeMeter")
        }
    }
}

/// Frosted panel in the hero with the document that was read last and its saved progress.
struct ContinuePanel: View {
    let item: DocItem
    let url: URL
    let open: () -> Void
    let listen: () -> Void

    private var progressText: String {
        guard let p = item.position, p.total > 0 else { return item.kind.label }
        if item.kind.viewer == .pdf { return "Page \(p.index + 1) of \(p.total)" }
        return "\(Int((p.progress * 100).rounded()))% read"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) { summary }
                .buttonStyle(.plain)
                .accessibilityIdentifier("continueReading")
            if item.kind.supportsReadAloud {
                Button(action: listen) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(width: 46, height: 46)
                        .background(Color.white, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Listen")
                .accessibilityIdentifier("continueListen")
            }
        }
        .kitGlass()
    }

    private var summary: some View {
        HStack(spacing: 13) {
            DocCover(kind: item.kind, ext: item.fileExtension, url: url)
                .frame(width: 52, height: 66)
            VStack(alignment: .leading, spacing: 5) {
                Text(item.title).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                Text(progressText).font(.caption).opacity(0.92)
                if let p = item.position, p.total > 1 {
                    ProgressView(value: p.progress).tint(.white).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .contentShape(Rectangle())
    }
}

/// Coloured tiles that filter the list by file type. Tapping the selected tile clears the filter.
struct TypeTiles: View {
    let counts: [FileGroupCount]
    @Binding var selection: FileGroup?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(counts) { entry in
                    Button {
                        selection = selection == entry.group ? nil : entry.group
                        Haptics.tap()
                    } label: {
                        tile(entry)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(entry.group.name), \(entry.count)")
                    .accessibilityAddTraits(selection == entry.group ? .isSelected : [])
                    .accessibilityIdentifier("type-\(entry.group.rawValue)")
                }
            }
            .padding(2)
        }
    }

    private func tile(_ entry: FileGroupCount) -> some View {
        let tint = entry.group.tint
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 3) {
            Text(entry.group.title).font(.headline.weight(.heavy))
            Text("\(entry.count)").font(.caption.weight(.semibold)).monospacedDigit().opacity(0.8)
        }
        .foregroundStyle(tint)
        .frame(width: 76)
        .frame(minHeight: 72)
        .background(tint.opacity(0.13), in: shape)
        .overlay(shape.stroke(selection == entry.group ? tint : Color.clear, lineWidth: 2))
        .contentShape(Rectangle())
    }
}

/// How much of the free library is used.
struct FreeMeter: View {
    let count: Int

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "crown.fill", solid: false, size: 40)
            VStack(alignment: .leading, spacing: 7) {
                Text("\(count) of \(LibraryLogic.freeLimit) free files").font(.subheadline.weight(.semibold))
                ProgressView(value: Double(min(count, LibraryLogic.freeLimit)), total: Double(LibraryLogic.freeLimit))
                    .tint(Kit.blue)
                    .accessibilityHidden(true)
            }
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .foregroundStyle(Color.primary)
        .kitCard()
        .contentShape(Rectangle())
    }
}

/// "See all": the whole library with search, scopes, tags and sorting.
struct AllFilesView: View {
    let startSearching: Bool
    let open: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    @StateObject private var actions = ItemActionCenter()
    @AppStorage("library.sort") private var sortRaw = SortOrder.recent.rawValue
    @State private var scope: LibraryScope = .all
    @State private var tag: TagColor?
    @State private var search = ""
    @State private var searching = false
    @State private var startedSearch = false

    private var visible: [DocItem] {
        LibraryLogic.apply(LibraryQuery(scope: scope, tag: tag, search: search, sort: SortOrder(rawValue: sortRaw) ?? .recent),
                           to: library.items)
    }

    private var usedTags: [TagColor] {
        TagColor.allCases.filter { tag in library.items.contains { $0.tags.contains(tag) } }
    }

    private var browsing: Bool { search.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        List {
            scopeRow.kitRow()
            if !usedTags.isEmpty {
                TagFilterBar(tags: usedTags, selection: $tag).kitRow()
            }
            if visible.isEmpty {
                emptyResults.kitRow()
            } else {
                ForEach(visible) { item in
                    ItemListRow(item: item, actions: actions, open: open)
                }
            }
        }
        .listStyle(.plain)
        .kitListBackground()
        .navigationTitle("All Files")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $search, isPresented: $searching, placement: .navigationBarDrawer(displayMode: .always),
                    prompt: "Search your library")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { sortMenu }
        }
        .itemActions(actions)
        .task {
            // Opened from the magnifier: put the cursor in the field once the push has finished.
            guard startSearching, !startedSearch else { return }
            startedSearch = true
            try? await Task.sleep(nanoseconds: 600_000_000)
            searching = true
        }
    }

    private var scopeRow: some View {
        HStack(spacing: 8) {
            ForEach(LibraryScope.allCases) { option in
                Button { scope = option; Haptics.tap() } label: { KitChip(title: option.title, selected: scope == option) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(scope == option ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("scopePicker")
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort by", selection: $sortRaw) {
                ForEach(SortOrder.allCases) { order in
                    Label(order.title, systemImage: order.symbol).tag(order.rawValue)
                }
            }
        } label: {
            Image(systemName: "arrow.up.arrow.down")
        }
        .accessibilityLabel("Sort")
        .accessibilityIdentifier("sortMenu")
    }

    @ViewBuilder private var emptyResults: some View {
        if !browsing {
            KitEmpty(systemName: "magnifyingglass", title: "No results", message: "Nothing in your library matches “\(search)”.")
        } else if tag != nil {
            KitEmpty(systemName: "tag", title: "No files with this tag", message: "Tap the tag again to clear the filter.")
        } else {
            switch scope {
            case .favorites:
                KitEmpty(systemName: "star", title: "No favorites yet", message: "Tap the star on a file to add it here.")
            case .recent:
                KitEmpty(systemName: "clock", title: "Nothing read yet", message: "Documents you open appear here.")
            case .all:
                KitEmpty(systemName: "books.vertical", title: "Your shelf is empty", message: "Import files with the + button in the library.")
            }
        }
    }
}
