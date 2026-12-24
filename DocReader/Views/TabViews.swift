import SwiftUI

/// Folders tab: a grid of folders that shows what is inside each one.
struct FoldersTab: View {
    @ObservedObject var actions: ItemActionCenter
    let open: (UUID) -> Void
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @State private var askFolderName = false
    @State private var folderName = ""

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    private var countText: String {
        let n = library.folders.count
        return "\(n) folder\(n == 1 ? "" : "s")"
    }

    var body: some View {
        HeroPage {
            KitHero(title: "Folders", subtitle: countText) { EmptyView() }
        } content: {
            if library.folders.isEmpty {
                KitEmpty(systemName: "folder", title: "No folders yet", message: "Group files that belong together.")
            }
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(library.folders) { folder in
                    Button { open(folder.id) } label: {
                        FolderTile(name: folder.name, items: library.items.filter { $0.folderID == folder.id })
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("folderRow")
                }
                newFolderTile
            }
        }
        .alert("New Folder", isPresented: $askFolderName) {
            TextField("Folder name", text: $folderName)
            Button("Create") {
                if library.createFolder(named: folderName) != nil {
                    actions.toast = "Folder created"
                    Haptics.success()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var newFolderTile: some View {
        Button {
            if pro.isPro { folderName = ""; askFolderName = true } else { actions.showPaywall = true }
        } label: {
            VStack(spacing: 10) {
                Image(systemName: "folder.badge.plus").font(.system(size: 28, weight: .semibold)).accessibilityHidden(true)
                HStack(spacing: 5) {
                    Text("New Folder").font(.subheadline.weight(.semibold))
                    if !pro.isPro {
                        Image(systemName: "lock.fill").font(.caption).accessibilityLabel("Pro")
                    }
                }
            }
            .foregroundStyle(Kit.blue)
            .frame(maxWidth: .infinity, minHeight: 132)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("newFolderButton")
    }
}

private struct FolderTile: View {
    let name: String
    let items: [DocItem]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: -10) {
                if items.isEmpty {
                    KitIconBox(systemName: "folder.fill", solid: false, size: 40)
                } else {
                    ForEach(items.prefix(3)) { item in
                        KindBadge(kind: item.kind, ext: item.fileExtension, size: 40)
                            .background(Kit.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }
            Spacer(minLength: 8)
            Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(2)
                .multilineTextAlignment(.leading)
            Text("\(items.count) file\(items.count == 1 ? "" : "s")").font(.caption).foregroundStyle(Color.secondary)
        }
        .frame(minHeight: 104, alignment: .topLeading)
        .kitCard()
        .contentShape(Rectangle())
    }
}

/// Bookmarks tab: every bookmark in the library, newest first.
struct BookmarksTab: View {
    let open: (BookmarkEntry) -> Void
    @EnvironmentObject var library: LibraryStore
    @State private var removing: BookmarkEntry?

    private var entries: [BookmarkEntry] { LibraryLogic.allBookmarks(library.items) }

    private var countText: String {
        let n = entries.count
        return "\(n) saved spot\(n == 1 ? "" : "s")"
    }

    var body: some View {
        HeroPage {
            KitHero(title: "Bookmarks", subtitle: countText) { EmptyView() }
        } content: {
            if entries.isEmpty {
                KitEmpty(systemName: "bookmark", title: "No bookmarks yet",
                         message: "Open a document and tap the bookmark icon to save a spot.")
            } else {
                LazyVStack(spacing: 12) {
                    ForEach(entries) { entry in card(entry) }
                }
            }
        }
        .confirmationDialog("Remove this bookmark?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible,
                            presenting: removing) { entry in
            Button("Remove Bookmark", role: .destructive) {
                library.removeBookmarks(entry.item.id, ids: [entry.mark.id])
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("“\(entry.mark.label)” in \(entry.item.title). The document stays in your library.")
        }
    }

    private func card(_ entry: BookmarkEntry) -> some View {
        HStack(spacing: 0) {
            Button { open(entry) } label: { BookmarkSummary(entry: entry, url: library.url(for: entry.item)) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("bookmarkEntry")
            Menu {
                Button(role: .destructive) { removing = entry } label: { Label("Remove Bookmark", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(Color.secondary)
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(entry.mark.label)")
            .accessibilityIdentifier("bookmarkMenu")
        }
        .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
    }
}

private struct BookmarkSummary: View {
    let entry: BookmarkEntry
    let url: URL

    private var place: String {
        let unit = entry.item.kind.viewer == .pdf ? "Page" : "Paragraph"
        return "\(unit) \(entry.mark.position.index + 1) of \(entry.mark.position.total)"
    }

    var body: some View {
        HStack(spacing: 13) {
            DocCover(kind: entry.item.kind, ext: entry.item.fileExtension, url: url, cornerRadius: 9)
                .frame(width: 46, height: 60)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Kit.line))
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.mark.label).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(2)
                Text(entry.item.title).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                Label(place, systemImage: "bookmark.fill").font(.caption.weight(.semibold)).foregroundStyle(Kit.blue)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(12)
        .contentShape(Rectangle())
    }
}

private enum SettingsSheet: String, Identifiable {
    case reading, voice
    var id: String { rawValue }
}

/// Settings tab: plan, storage, reading and voice options, legal links.
struct SettingsTab: View {
    @ObservedObject var actions: ItemActionCenter
    let openStorage: () -> Void
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @State private var sheet: SettingsSheet?
    @State private var restoring = false

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        HeroPage {
            KitHero(title: "Settings") { EmptyView() } extra: { plan }
        } content: {
            storage
            KitSectionTitle("Reading")
            VStack(spacing: 0) {
                Button { sheet = .reading } label: { SettingsRow(icon: "textformat.size", title: "Text and themes") }
                    .accessibilityIdentifier("settingsReading")
                Divider().padding(.leading, 60)
                Button { if pro.isPro { sheet = .voice } else { actions.showPaywall = true } } label: {
                    SettingsRow(icon: "waveform", title: "Reading voice", trailingIcon: pro.isPro ? "chevron.right" : "lock.fill")
                }
                .accessibilityIdentifier("settingsVoice")
            }
            .buttonStyle(.plain)
            .kitCard(padding: 4)

            KitSectionTitle("About")
            VStack(spacing: 0) {
                Button { restore() } label: { SettingsRow(icon: "arrow.clockwise", title: "Restore Purchases") }
                    .disabled(restoring)
                    .accessibilityIdentifier("settingsRestore")
                Divider().padding(.leading, 60)
                Link(destination: AppLinks.privacy) { SettingsRow(icon: "hand.raised", title: "Privacy Policy") }
                Divider().padding(.leading, 60)
                Link(destination: AppLinks.terms) { SettingsRow(icon: "doc.text", title: "Terms of Use") }
            }
            .buttonStyle(.plain)
            .kitCard(padding: 4)

            Text("Version \(version)")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
        }
        .sheet(item: $sheet) { which in
            switch which {
            case .reading: ReaderSettingsView()
            case .voice: VoicePickerView()
            }
        }
    }

    private var plan: some View {
        Button { actions.showPaywall = true } label: {
            HStack(spacing: 13) {
                Image(systemName: "crown.fill").font(.system(size: 24, weight: .semibold)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(pro.isPro ? "Doc Reader Pro is active" : "Upgrade to Pro").font(.headline)
                    if !pro.isPro {
                        ProgressView(value: Double(min(library.items.count, LibraryLogic.freeLimit)), total: Double(LibraryLogic.freeLimit))
                            .tint(.white)
                            .accessibilityHidden(true)
                        Text("\(library.items.count) of \(LibraryLogic.freeLimit) free files").font(.caption)
                    }
                }
                Spacer(minLength: 0)
                if !pro.isPro {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).accessibilityHidden(true)
                }
            }
            .foregroundStyle(.white)
            .kitGlass()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(pro.isPro)
        .accessibilityIdentifier("storageUpgrade")
    }

    private var storage: some View {
        Button(action: openStorage) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    KitIconBox(systemName: "internaldrive", size: 40)
                    Text("Storage").font(.headline)
                    Spacer(minLength: 0)
                    Text(Bytes.string(library.totalBytes)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                UsageBar(usage: LibraryLogic.breakdown(library.items), total: library.totalBytes).frame(height: 10)
            }
            .foregroundStyle(Color.primary)
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("storageButton")
    }

    private func restore() {
        restoring = true
        Task {
            await pro.restore()
            restoring = false
            actions.toast = pro.isPro ? "Purchases restored" : "No purchases to restore"
        }
    }
}

private struct SettingsRow: View {
    let icon: String
    let title: String
    var trailingIcon = "chevron.right"

    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 36)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary)
            Spacer(minLength: 0)
            Image(systemName: trailingIcon).font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary.opacity(0.6))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 56)
        .contentShape(Rectangle())
    }
}
