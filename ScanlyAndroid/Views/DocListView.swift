import SwiftUI

/// The document rows of the Documents and Favorites tabs, with their rename and delete dialogs.
@MainActor
struct DocListView: View {
    let items: [DocWithMeta]
    let emptyMessage: String
    /// A light blue card under the rows (Favorites).
    var hint: String? = nil
    var topPadding: CGFloat = 16
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        if items.isEmpty {
            VStack(spacing: 14) {
                EmptyArt(width: 210, star: hint != nil)
                Text(emptyMessage)
                    .font(Typo.body)
                    .foregroundStyle(Palette.ink2)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("emptyMessage")
            }
            .padding(24)
            .padding(.bottom, Metrics.barClearance - 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(items) { item in
                        DocRow(item: item, stamp: Int64(repo.revision),
                               onOpen: { router.push(.doc(item.doc.id)) },
                               onToggleFavorite: { repo.setFavorite(docId: item.doc.id, favorite: !item.doc.favorite) },
                               onRename: { askRename(item) },
                               onDelete: { askDelete(item) })
                    }
                    if let hint {
                        hintCard(hint)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, Metrics.side)
                .padding(.top, topPadding)
                .padding(.bottom, Metrics.barClearance)
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    private func hintCard(_ text: String) -> some View {
        HStack(spacing: 12) {
            IconTile(systemName: "star", side: 40, radius: 13, iconSize: 18, background: Palette.page)
            Text(text)
                .font(Typo.font(14, .medium))
                .foregroundStyle(Palette.blueDeep)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("favHint")
        }
        .padding(14)
        .background(Palette.blueLight, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func askRename(_ item: DocWithMeta) {
        let docId = item.doc.id
        overlays.dialog = .rename(initialName: item.doc.name, onConfirm: { name in
            repo.rename(docId: docId, name: name)
        })
    }

    private func askDelete(_ item: DocWithMeta) {
        let docId = item.doc.id
        overlays.dialog = .confirm(title: "Delete document?",
                                   text: "\"\(item.doc.name)\" and all its pages will be permanently deleted.",
                                   confirmLabel: "Delete", onConfirm: {
            repo.deleteDoc(docId)
        })
    }
}

/// One document: page picture, name, "N pages · date", then the favourite star and the menu (Rename, Delete).
@MainActor
struct DocRow: View {
    let item: DocWithMeta
    let stamp: Int64
    let onOpen: () -> Void
    let onToggleFavorite: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    @EnvironmentObject private var repo: DocRepository

    var body: some View {
        let favorite: Bool = item.doc.favorite
        HStack(spacing: 0) {
            Button(action: onOpen) {
                DocThumb(url: item.previewPath.map { repo.store.url(for: $0) }, stamp: stamp)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.doc.name)
            .accessibilityIdentifier("docCard")
            VStack(alignment: .leading, spacing: 3) {
                Text(item.doc.name)
                    .font(Typo.rowTitle)
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("docName")
                Text(ScanFormat.rowMeta(pageCount: item.pageCount, createdAt: item.doc.createdAt))
                    .font(Typo.meta)
                    .foregroundStyle(Palette.ink2)
                    .lineLimit(2)
                    .accessibilityIdentifier("docMeta")
            }
            .padding(.leading, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            Button(action: onToggleFavorite) {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(favorite ? Palette.blueDark : Palette.ink2)
                    .frame(width: 40, height: 40)
                    .background(favorite ? Palette.blueLight : Color.clear,
                                in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityIdentifier("docStar")
            Menu {
                Button("Rename", action: onRename)
                Button("Delete", role: .destructive, action: onDelete)
            } label: {
                // A Label, not a bare Image: the menu button takes its VoiceOver name from the title.
                Label("More options", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Palette.ink2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("More options")
            }
            .accessibilityLabel("More options")
            .accessibilityIdentifier("docMenu")
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .padding(.vertical, 10)
        .cardSurface(radius: 18)
    }
}
