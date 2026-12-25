import SwiftUI

struct FolderView: View {
    let folderID: UUID
    let open: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    @StateObject private var actions = ItemActionCenter()
    @AppStorage("library.sort") private var sortRaw = SortOrder.recent.rawValue
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var newName = ""

    private var folder: Folder? { library.folders.first { $0.id == folderID } }

    private var items: [DocItem] {
        LibraryLogic.apply(LibraryQuery(folderID: folderID, sort: SortOrder(rawValue: sortRaw) ?? .recent), to: library.items)
    }

    var body: some View {
        List {
            if items.isEmpty {
                KitEmpty(systemName: "folder", title: "This folder is empty",
                         message: "Long-press a file in your library and choose Move to Folder.")
                    .kitRow()
            } else {
                ForEach(items) { item in ItemListRow(item: item, actions: actions, open: open) }
                Text("\(items.count) file\(items.count == 1 ? "" : "s") · \(Bytes.string(items.reduce(0) { $0 + $1.size }))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .kitRow()
            }
        }
        .listStyle(.plain)
        .kitListBackground()
        .accessibilityIdentifier("folderView")
        .navigationTitle(folder?.name ?? "Folder")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button { newName = folder?.name ?? ""; renaming = true } label: { Label("Rename Folder", systemImage: "pencil") }
                    Button(role: .destructive) { confirmDelete = true } label: { Label("Delete Folder", systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("Folder options")
                .accessibilityIdentifier("folderMenu")
            }
        }
        .confirmationDialog("Delete this folder?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Folder", role: .destructive) {
                library.deleteFolder(folderID)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files inside move back to your library. They are not deleted.")
        }
        .alert("Rename Folder", isPresented: $renaming) {
            TextField("Folder name", text: $newName)
            Button("Save") { library.renameFolder(folderID, to: newName) }
            Button("Cancel", role: .cancel) {}
        }
        .itemActions(actions)
    }
}

struct StorageView: View {
    @EnvironmentObject var library: LibraryStore

    private var usage: [KindUsage] { LibraryLogic.breakdown(library.items) }
    private var largest: [DocItem] { Array(library.items.sorted { $0.size > $1.size }.prefix(5)) }

    private var deviceFree: String {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        guard let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let free = values.volumeAvailableCapacityForImportantUsage else { return "Unknown" }
        return Bytes.string(free)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                totalCard
                if !usage.isEmpty {
                    KitSectionTitle("By type")
                    typesCard
                    KitSectionTitle("Largest files")
                    largestCard
                }
                freeCard
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .background(Kit.page.ignoresSafeArea())
        .accessibilityIdentifier("storageView")
        .navigationTitle("Storage")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(Bytes.string(library.totalBytes))
                .font(.largeTitle.bold())
                .accessibilityIdentifier("storageTotal")
            Text("\(library.items.count) file\(library.items.count == 1 ? "" : "s"), stored only on this iPhone")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            UsageBar(usage: usage, total: library.totalBytes).frame(height: 16)
        }
        .kitCard(padding: 18)
    }

    private var typesCard: some View {
        VStack(spacing: 14) {
            ForEach(usage) { entry in
                HStack(spacing: 12) {
                    KindBadge(kind: entry.kind, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.kind.label).font(.subheadline.weight(.semibold))
                        Text("\(entry.count) file\(entry.count == 1 ? "" : "s")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(Bytes.string(entry.bytes)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .kitCard()
    }

    private var largestCard: some View {
        VStack(spacing: 14) {
            ForEach(largest) { item in
                HStack(spacing: 12) {
                    KindBadge(kind: item.kind, ext: item.fileExtension, size: 38)
                    Text(item.title).font(.subheadline).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(Bytes.string(item.size)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .kitCard()
    }

    private var freeCard: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "iphone", solid: false, size: 38)
            Text("Available on iPhone").font(.subheadline.weight(.semibold))
            Spacer(minLength: 8)
            Text(deviceFree).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .kitCard()
    }
}

/// A stacked bar with one coloured segment per document type.
struct UsageBar: View {
    let usage: [KindUsage]
    let total: Int64

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 2) {
                if total <= 0 {
                    Capsule().fill(Color.secondary.opacity(0.15))
                } else {
                    ForEach(usage) { entry in
                        Rectangle()
                            .fill(entry.kind.tint)
                            .frame(width: max(3, geo.size.width * CGFloat(Double(entry.bytes) / Double(total)) - 2))
                    }
                    Spacer(minLength: 0)
                }
            }
            .clipShape(Capsule())
        }
        .accessibilityHidden(true)
    }
}
