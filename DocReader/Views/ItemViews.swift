import SwiftUI

/// One document on the shelf.
struct ItemRow: View {
    let item: DocItem

    private var subtitle: String {
        let when: String
        if let opened = item.lastOpened {
            when = "Read " + opened.formatted(.relative(presentation: .named))
        } else {
            when = "Added " + item.added.formatted(.relative(presentation: .named))
        }
        return "\(item.kind.label) · \(Bytes.string(item.size)) · \(when)"
    }

    var body: some View {
        HStack(spacing: 13) {
            KindBadge(kind: item.kind, ext: item.fileExtension)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(subtitle).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                if !item.tags.isEmpty || (item.position?.total ?? 0) > 1 { marks }
            }
        }
    }

    private var marks: some View {
        HStack(spacing: 6) {
            ForEach(item.tags) { tag in
                Circle().fill(tag.color).frame(width: 8, height: 8)
                    .accessibilityLabel("\(tag.name) tag")
            }
            if let position = item.position, position.total > 1 {
                ProgressView(value: position.progress)
                    .tint(Theme.accent)
                    .frame(maxWidth: 80)
                    .accessibilityLabel("\(Int(position.progress * 100)) percent read")
            }
        }
    }
}

/// White card for one document: opens on tap, star on the right, everything else in the long-press menu.
struct ItemCard: View {
    let item: DocItem
    @ObservedObject var actions: ItemActionCenter
    let open: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore

    var body: some View {
        HStack(spacing: 0) {
            Button { open(item.id) } label: {
                ItemRow(item: item)
                    .padding(.vertical, 12)
                    .padding(.leading, 12)
                    .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("itemRow")

            Button { library.toggleFavorite(item.id); Haptics.tap() } label: {
                Image(systemName: item.isFavorite ? "star.fill" : "star")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(item.isFavorite ? Color.orange : Color.secondary.opacity(0.6))
                    .frame(width: 50, height: 50)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isFavorite ? "Remove \(item.title) from favorites" : "Add \(item.title) to favorites")
            .accessibilityIdentifier("favoriteButton")
        }
        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .contextMenu { menu }
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }

    @ViewBuilder private var menu: some View {
        Button { library.toggleFavorite(item.id) } label: {
            Label(item.isFavorite ? "Remove from Favorites" : "Add to Favorites", systemImage: item.isFavorite ? "star.slash" : "star")
        }
        Button { actions.startRename(item) } label: { Label("Rename", systemImage: "pencil") }
        Button { actions.organize(.folder(item.id), isPro: pro.isPro) } label: { Label("Move to Folder", systemImage: "folder") }
        Button { actions.organize(.tags(item.id), isPro: pro.isPro) } label: { Label("Tags", systemImage: "tag") }
        if item.kind != .pdf {
            Button { actions.organize(.convert(item.id), isPro: pro.isPro) } label: {
                Label("Convert to PDF", systemImage: "arrow.down.doc")
            }
        }
        ShareLink(item: library.url(for: item)) { Label("Share", systemImage: "square.and.arrow.up") }
        Divider()
        Button(role: .destructive) { actions.deleting = item } label: { Label("Delete", systemImage: "trash") }
    }
}

/// An `ItemCard` as a List row, which adds the swipe actions.
struct ItemListRow: View {
    let item: DocItem
    @ObservedObject var actions: ItemActionCenter
    let open: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore

    var body: some View {
        ItemCard(item: item, actions: actions, open: open)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { actions.deleting = item } label: { Label("Delete", systemImage: "trash") }
                    .tint(.red)
            }
            .swipeActions(edge: .leading) {
                Button { library.toggleFavorite(item.id); Haptics.tap() } label: {
                    Label(item.isFavorite ? "Unfavorite" : "Favorite", systemImage: item.isFavorite ? "star.slash" : "star")
                }
                .tint(.yellow)
            }
            .kitRow()
    }
}

extension View {
    /// List row without the system background, separator or default insets.
    func kitRow() -> some View {
        self.listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// Kit page colour behind a List or Form.
    func kitListBackground() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
    }
}

enum OrganizeTarget: Identifiable {
    case folder(UUID)
    case tags(UUID)
    case convert(UUID)

    var id: String {
        switch self {
        case .folder(let id): return "folder-\(id.uuidString)"
        case .tags(let id): return "tags-\(id.uuidString)"
        case .convert(let id): return "convert-\(id.uuidString)"
        }
    }
}

/// Shared state for the row actions of one screen (delete confirmation, rename, sheets, toast).
@MainActor
final class ItemActionCenter: ObservableObject {
    @Published var deleting: DocItem?
    @Published var renaming: DocItem?
    @Published var renameText = ""
    @Published var target: OrganizeTarget?
    @Published var showPaywall = false
    @Published var toast: String?

    func startRename(_ item: DocItem) {
        renameText = item.title
        renaming = item
    }

    /// Folders, tags and conversion are Pro.
    func organize(_ target: OrganizeTarget, isPro: Bool) {
        if isPro { self.target = target } else { showPaywall = true }
    }
}

struct ItemActionsModifier: ViewModifier {
    @ObservedObject var actions: ItemActionCenter
    @EnvironmentObject var library: LibraryStore

    func body(content: Content) -> some View {
        content
            .confirmationDialog("Delete this file?",
                                isPresented: Binding(get: { actions.deleting != nil }, set: { if !$0 { actions.deleting = nil } }),
                                titleVisibility: .visible,
                                presenting: actions.deleting) { item in
                Button("Delete “\(item.title)”", role: .destructive) {
                    library.delete(item.id)
                    actions.toast = "File deleted"
                    Haptics.success()
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("It is removed from Doc Reader together with its bookmarks. This can't be undone.")
            }
            .alert("Rename", isPresented: Binding(get: { actions.renaming != nil }, set: { if !$0 { actions.renaming = nil } })) {
                TextField("Name", text: $actions.renameText)
                Button("Save") {
                    if let item = actions.renaming { library.rename(item.id, to: actions.renameText) }
                    actions.renaming = nil
                }
                Button("Cancel", role: .cancel) { actions.renaming = nil }
            }
            .sheet(item: $actions.target) { target in
                switch target {
                case .folder(let id):
                    FolderPickerView(itemID: id)
                case .tags(let id):
                    TagEditorView(itemID: id)
                case .convert(let id):
                    if let item = library.item(id) {
                        ConvertView(sourceURL: library.url(for: item), kind: item.kind, title: item.title)
                    }
                }
            }
            .sheet(isPresented: $actions.showPaywall) { PaywallView() }
            .toast($actions.toast)
    }
}

extension View {
    func itemActions(_ actions: ItemActionCenter) -> some View { modifier(ItemActionsModifier(actions: actions)) }
}

struct FolderPickerView: View {
    let itemID: UUID
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var askName = false
    @State private var name = ""

    private var currentFolder: UUID? { library.item(itemID)?.folderID }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { library.move(itemID, to: nil); dismiss() } label: {
                        row("No Folder", icon: "tray", selected: currentFolder == nil)
                    }
                }
                Section("Folders") {
                    ForEach(library.folders) { folder in
                        Button { library.move(itemID, to: folder.id); Haptics.success(); dismiss() } label: {
                            row(folder.name, icon: "folder.fill", selected: currentFolder == folder.id)
                        }
                        .accessibilityIdentifier("pickFolder")
                    }
                    Button { name = ""; askName = true } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                        .accessibilityIdentifier("pickerNewFolder")
                }
            }
            .kitListBackground()
            .navigationTitle("Move to Folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .alert("New Folder", isPresented: $askName) {
                TextField("Folder name", text: $name)
                Button("Create") {
                    if let folder = library.createFolder(named: name) {
                        library.move(itemID, to: folder.id)
                        dismiss()
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private func row(_ title: String, icon: String, selected: Bool) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(.primary)
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
        }
    }
}

struct TagEditorView: View {
    let itemID: UUID
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(TagColor.allCases) { tag in
                Button { library.toggleTag(tag, on: itemID); Haptics.tap() } label: {
                    HStack(spacing: 12) {
                        Circle().fill(tag.color).frame(width: 16, height: 16)
                        Text(tag.name).foregroundStyle(.primary)
                        Spacer()
                        if library.item(itemID)?.tags.contains(tag) == true {
                            Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                        }
                    }
                }
                .accessibilityIdentifier("tag-\(tag.rawValue)")
            }
            .kitListBackground()
            .navigationTitle("Tags")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("tagsDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
