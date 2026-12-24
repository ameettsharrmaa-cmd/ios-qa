import SwiftUI

@MainActor
struct HomeView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var query = ""
    @State private var filter: LibraryLogic.Filter = .all
    @State private var deleting: EPBook?
    @State private var renaming: EPBook?
    @State private var newTitle = ""

    private var visible: [EPBook] { LibraryLogic.visible(library.books, filter: filter, query: query) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    importTiles
                    if library.books.isEmpty { emptyLibrary } else { shelf }
                }
            }
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.immediately)
        .confirmationDialog("Delete this book?", isPresented: deletingShown, titleVisibility: .visible,
                            presenting: deleting) { book in
            Button("Delete “\(book.title)”", role: .destructive) { delete(book) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its place and bookmarks are deleted too. The original file isn't touched.")
        }
        .alert("Rename", isPresented: renamingShown, presenting: renaming) { book in
            TextField("Title", text: $newTitle)
            Button("Save") { library.rename(book.id, to: newTitle) }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Hero

    private var hero: some View {
        KitHero(eyebrow: "EarPages", title: "Listen to your books") {
            ProCrown()
        } extra: {
            if let book = LibraryLogic.continueBook(library.books) ?? library.books.first(where: { !$0.chapters.isEmpty && !$0.isFinished }) {
                ContinuePanel(book: book)
            }
        }
    }

    // MARK: Import tiles

    private var importTiles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: typeSize.isAccessibilitySize ? 2 : 4),
                  spacing: 10) {
            tile("PDF", "doc.richtext.fill", "import-pdf") { router.addFile(.pdf, library, pro) }
            tile("EPUB", "book.closed.fill", "import-epub") { router.addFile(.epub, library, pro) }
            tile("Text", "doc.text.fill", "import-text") { router.addFile(.text, library, pro) }
            tile("Paste", "doc.on.clipboard.fill", "import-paste") { router.addText(library, pro) }
        }
    }

    private func tile(_ title: String, _ icon: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 7) {
                KitIconBox(systemName: icon, size: 42)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title == "Paste" ? "Paste text" : "Add \(title) file")
        .accessibilityIdentifier(id)
    }

    // MARK: Shelf

    @ViewBuilder
    private var shelf: some View {
        HStack {
            KitSectionTitle("Library")
            if !pro.isPro {
                Text("\(LibraryLogic.countedBooks(library.books)) of \(LibraryLogic.freeLimit)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(LibraryLogic.countedBooks(library.books)) of \(LibraryLogic.freeLimit) free books used")
                    .accessibilityIdentifier("freeCount")
            }
        }
        .padding(.top, 4)
        searchField
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryLogic.Filter.allCases, id: \.self) { item in
                    Button { filter = item } label: { KitChip(title: item.rawValue, selected: filter == item) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(filter == item ? [.isSelected] : [])
                        .accessibilityIdentifier("filter-\(item.rawValue)")
                }
            }
        }
        if visible.isEmpty {
            KitEmpty(systemName: "magnifyingglass", title: "Nothing here", message: "Try another filter or search.")
        } else {
            grid
        }
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Search titles and authors", text: $query)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("librarySearch")
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("clearSearch")
            }
        }
        .padding(.leading, 14)
        .frame(minHeight: 46)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var grid: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top),
                            count: typeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 14) {
            ForEach(visible) { book in
                BookCard(book: book, rename: { newTitle = book.title; renaming = book }, delete: { deleting = book })
            }
        }
    }

    private var emptyLibrary: some View {
        VStack(spacing: 4) {
            KitEmpty(systemName: "headphones", title: "Your shelf is empty",
                     message: "Add a PDF, an EPUB or some text and press play.")
            Button("Add a book") { router.show(.add) }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("emptyAddButton")
        }
    }

    // MARK: Actions

    private var deletingShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    private var renamingShown: Binding<Bool> {
        Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })
    }

    private func delete(_ book: EPBook) {
        if player.bookID == book.id { player.close() }
        library.delete(book.id)
        router.toast = "Deleted"
    }
}

/// Glass panel in the hero: where the listener left off.
@MainActor
struct ContinuePanel: View {
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    let book: EPBook

    private var isPlayingThis: Bool { player.bookID == book.id && player.isPlaying }

    var body: some View {
        HStack(spacing: 13) {
            Button { router.open(book, player) } label: { info }
                .buttonStyle(.plain)
                .accessibilityLabel("\(book.isStarted ? "Continue" : "Start") \(book.title), \(book.statusLabel)")
                .accessibilityIdentifier("continuePanel")
            Button {
                if player.bookID == book.id { player.toggle() } else { player.open(book.id, autoplay: true) }
            } label: {
                Image(systemName: isPlayingThis ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: 52, height: 52)
                    .background(.white, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlayingThis ? "Pause" : "Play \(book.title)")
            .accessibilityIdentifier("continuePlay")
        }
        .kitGlass()
    }

    private var info: some View {
        HStack(spacing: 13) {
            BookCover(book: book, corner: 10).frame(width: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(book.isStarted ? "Continue listening" : "Start listening").font(.caption).opacity(0.9)
                Text(book.title).font(.headline).lineLimit(2)
                Text(book.chapterTitle).font(.caption).opacity(0.9).lineLimit(1)
                ProgressLine(value: book.progress, color: .white, track: .white.opacity(0.3)).padding(.top, 3)
            }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
    }
}

@MainActor
struct BookCard: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter
    let book: EPBook
    let rename: () -> Void
    let delete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { router.open(book, player) } label: { front }
                .buttonStyle(.plain)
                .accessibilityLabel("\(book.title), \(book.kind.label), \(book.statusLabel)")
                .accessibilityIdentifier("bookCard")
            HStack(spacing: 0) {
                Text(book.statusLabel).font(.caption.weight(.semibold)).foregroundStyle(Kit.blue)
                Text(" · \(book.kind.label)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                moreMenu
            }
            .frame(height: 30)
        }
        .kitCard(padding: 10)
        .overlay(alignment: .topTrailing) { heart }
    }

    private var front: some View {
        VStack(alignment: .leading, spacing: 8) {
            BookCover(book: book).overlay(alignment: .bottomLeading) { if book.scanPages > 0 { scanBadge } }
            Text(book.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
            ProgressLine(value: book.progress)
        }
        .contentShape(Rectangle())
    }

    private var scanBadge: some View {
        Label("Scan", systemImage: "text.viewfinder")
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Kit.blue, in: Capsule())
            .padding(8)
    }

    private var heart: some View {
        Button {
            Haptics.tap()
            library.toggleFavorite(book.id)
        } label: {
            Image(systemName: book.isFavorite ? "heart.fill" : "heart")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Kit.blue)
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.92), in: Circle())
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(8)
        .accessibilityLabel(book.isFavorite ? "Remove \(book.title) from favorites" : "Add \(book.title) to favorites")
        .accessibilityIdentifier("favoriteButton")
    }

    private var moreMenu: some View {
        Menu {
            if book.scanPages > 0 {
                Button { router.show(.scan(book.id)) } label: { Label("Recognize scanned pages", systemImage: "text.viewfinder") }
            }
            Button(action: rename) { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive, action: delete) { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Color.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("More for \(book.title)")
        .accessibilityIdentifier("bookMenu")
    }
}
