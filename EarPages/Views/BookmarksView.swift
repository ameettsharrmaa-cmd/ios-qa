import SwiftUI

@MainActor
struct BookmarksView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var router: AppRouter

    private struct Target: Equatable {
        let bookID: UUID
        let bookmarkID: UUID
    }

    @State private var deleting: Target?

    private var marked: [EPBook] { library.books.filter { !$0.bookmarks.isEmpty } }
    private var count: Int { marked.reduce(0) { $0 + $1.bookmarks.count } }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(eyebrow: "Saved places", title: "Bookmarks",
                        subtitle: count == 1 ? "1 bookmark" : "\(count) bookmarks") {
                    KitHeroIcon(systemName: "bookmark.fill").accessibilityHidden(true)
                }
                KitSheet {
                    if marked.isEmpty {
                        KitEmpty(systemName: "bookmark", title: "No bookmarks yet",
                                 message: "Tap the bookmark in the player to save a line.")
                    }
                    ForEach(marked) { section($0) }
                }
            }
            .padding(.bottom, 12)
        }
        .confirmationDialog("Delete this bookmark?", isPresented: deletingShown, titleVisibility: .visible,
                            presenting: deleting) { target in
            Button("Delete bookmark", role: .destructive) { library.removeBookmark(target.bookID, target.bookmarkID) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func section(_ book: EPBook) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                BookCover(book: book, corner: 8).frame(width: 40)
                Text(book.title).font(.headline).lineLimit(2)
            }
            .padding(.bottom, 6)
            ForEach(book.bookmarks.sorted { isEarlier($0, $1) }) { mark in
                Divider()
                row(book, mark)
            }
        }
        .kitCard()
    }

    private func isEarlier(_ a: EPBookmark, _ b: EPBookmark) -> Bool {
        if a.position.chapter != b.position.chapter { return a.position.chapter < b.position.chapter }
        return a.position.offset < b.position.offset
    }

    private func row(_ book: EPBook, _ mark: EPBookmark) -> some View {
        HStack(spacing: 4) {
            Button { router.open(book, player, at: mark.position) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(mark.snippet).font(.subheadline).foregroundStyle(Color.primary).lineLimit(3)
                    Text(place(book, mark)).font(.caption).foregroundStyle(Kit.blue).lineLimit(1)
                }
                .multilineTextAlignment(.leading)
                .padding(.vertical, 11)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("bookmarkRow")
            Button { deleting = Target(bookID: book.id, bookmarkID: mark.id) } label: {
                Image(systemName: "trash").foregroundStyle(.secondary).frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete bookmark")
            .accessibilityIdentifier("bookmarkDelete")
        }
    }

    private func place(_ book: EPBook, _ mark: EPBookmark) -> String {
        let percent = Int((ReadingProgress.fraction(book.chapters, mark.position) * 100).rounded())
        return "\(book.chapterTitleOrTitle(mark.position.chapter)) · \(percent)%"
    }

    private var deletingShown: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }
}
