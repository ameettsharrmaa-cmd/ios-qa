import SwiftUI

/// The library grid of the Home and Favorites tabs, with its rename and delete dialogs.
@MainActor
struct DocGridView: View {
    let items: [DocWithMeta]
    let emptyMessage: String
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)]

    var body: some View {
        if items.isEmpty {
            Text(emptyMessage)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.leading)
                .padding(24)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("emptyMessage")
        } else {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(items) { item in
                        DocCard(item: item, stamp: Int64(repo.revision),
                                onOpen: { router.push(.doc(item.doc.id)) },
                                onToggleFavorite: { repo.setFavorite(docId: item.doc.id, favorite: !item.doc.favorite) },
                                onRename: { askRename(item) },
                                onDelete: { askDelete(item) })
                    }
                }
                .padding(12)
            }
            .scrollDismissesKeyboard(.immediately)
        }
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

@MainActor
struct DocCard: View {
    let item: DocWithMeta
    let stamp: Int64
    let onOpen: () -> Void
    let onToggleFavorite: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    @EnvironmentObject private var repo: DocRepository

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                Button(action: onOpen) { cover }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.doc.name)
                    .accessibilityIdentifier("docCard")
                IconButton(systemName: "star.fill",
                           label: item.doc.favorite ? "Remove from favorites" : "Add to favorites",
                           tint: item.doc.favorite ? Palette.brandBlue : Palette.onSurfaceVariant,
                           id: "docStar", action: onToggleFavorite)
            }
            footer
        }
        .cardSurface()
    }

    @ViewBuilder
    private var cover: some View {
        if let path = item.previewPath {
            FileImage(url: repo.store.url(for: path), stamp: stamp)
                .aspectRatio(0.75, contentMode: .fit)
        } else {
            Palette.surfaceContainerHighest
                .aspectRatio(0.75, contentMode: .fit)
                .overlay {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 22))
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
        }
    }

    private var footer: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.doc.name)
                    .font(Typo.titleSmall)
                    .foregroundStyle(Palette.onSurface)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .accessibilityIdentifier("docName")
                Text("\(item.pageCount) pages · \(ScanFormat.cardDate(millis: item.doc.createdAt))")
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .lineLimit(1)
                    .accessibilityIdentifier("docMeta")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .onTapGesture(perform: onOpen)
            Menu {
                Button("Rename", action: onRename)
                Button("Delete", action: onDelete)
            } label: {
                Image(systemName: "ellipsis")
                    .rotationEffect(.degrees(90))
                    .font(.system(size: 18))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("More options")
            .accessibilityIdentifier("docMenu")
        }
        .padding(.leading, 12)
        .padding(.vertical, 4)
    }
}
