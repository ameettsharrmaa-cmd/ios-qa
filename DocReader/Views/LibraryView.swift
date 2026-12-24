import SwiftUI
import UniformTypeIdentifiers

enum LibraryRoute: Hashable {
    case item(UUID)
    /// Opens the document and starts the Listen player.
    case listen(UUID)
    /// Opens the document at a bookmark.
    case bookmark(UUID, ReadingPosition)
    case folder(UUID)
    case allFiles(searching: Bool)
    case storage
}

enum AppTab: Hashable {
    case library, folders, bookmarks, settings
}

struct TransientFile: Identifiable {
    let url: URL
    /// The free library is full. False when the file just couldn't be copied into it.
    let libraryFull: Bool
    var id: URL { url }
}

/// The app's root: four tabs with a bottom bar, and one navigation stack for everything they open.
struct LibraryView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var pro: ProStore
    @StateObject private var actions = ItemActionCenter()
    @State private var path: [LibraryRoute] = []
    @State private var tab: AppTab = .library
    @State private var showImporter = false
    @State private var transient: TransientFile?

    private let tabs = [
        KitTab(AppTab.library, "Library", "house"),
        KitTab(AppTab.folders, "Folders", "folder"),
        KitTab(AppTab.bookmarks, "Bookmarks", "bookmark"),
        KitTab(AppTab.settings, "Settings", "gearshape"),
    ]

    var body: some View {
        NavigationStack(path: $path) {
            tabContent
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    KitTabBar(tabs: tabs, selection: $tab, actionIcon: "plus", actionLabel: "Import",
                              actionID: "importButton", action: startImport)
                }
                .navigationTitle("Library")
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: LibraryRoute.self) { route in destination(route) }
                .fileImporter(isPresented: $showImporter, allowedContentTypes: DocKind.importTypes, allowsMultipleSelection: true) { result in
                    importFiles(result)
                }
                .sheet(item: $transient) { file in
                    TransientViewer(url: file.url, libraryFull: file.libraryFull) { transient = nil }
                }
                .itemActions(actions)
        }
        .onOpenURL { url in Task { await pro.settle(); handleOpen(url) } }
    }

    // MARK: - Content

    @ViewBuilder private var tabContent: some View {
        switch tab {
        case .library:
            HomeView(actions: actions, go: { route in path.append(route) }, onImport: startImport)
        case .folders:
            FoldersTab(actions: actions) { id in path.append(.folder(id)) }
        case .bookmarks:
            BookmarksTab { entry in path.append(.bookmark(entry.item.id, entry.mark.position)) }
        case .settings:
            SettingsTab(actions: actions) { path.append(.storage) }
        }
    }

    @ViewBuilder private func destination(_ route: LibraryRoute) -> some View {
        switch route {
        case .item(let id): DocumentViewerView(source: .library(id)).id(id)
        case .listen(let id): DocumentViewerView(source: .library(id), autoListen: true).id(id)
        case .bookmark(let id, let position): DocumentViewerView(source: .library(id), startAt: position)
        case .folder(let id): FolderView(folderID: id, open: openItem)
        case .allFiles(let searching): AllFilesView(startSearching: searching, open: openItem)
        case .storage: StorageView()
        }
    }

    private func openItem(_ id: UUID) { path.append(.item(id)) }

    // MARK: - Importing

    private func startImport() {
        if LibraryLogic.canAdd(currentCount: library.items.count, isPro: pro.isPro) {
            showImporter = true
        } else {
            actions.showPaywall = true
        }
    }

    private func importFiles(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result else { return }
        var added = 0
        var unsupported = 0
        var failed: [String] = []
        var overLimit = false
        for url in urls {
            guard LibraryLogic.canAdd(currentCount: library.items.count, isPro: pro.isPro) else { overLimit = true; break }
            if DocKind.detect(url: url) == .unknown { unsupported += 1; continue }
            if library.importFile(at: url) != nil { added += 1 } else { failed.append(url.lastPathComponent) }
        }
        let done = added == 1 ? "Added 1 file" : "Added \(added) files"
        if added > 0 { Haptics.success() }
        if let name = failed.first {
            let problem = failed.count == 1 ? "“\(name)” couldn't be added" : "\(failed.count) files couldn't be added"
            actions.toast = added > 0 ? "\(done). \(problem)" : problem
        } else if added > 0 {
            actions.toast = unsupported > 0 ? "\(done). \(unsupported) not supported" : done
        } else if unsupported > 0 {
            actions.toast = "That file type isn't supported"
        }
        if overLimit { actions.showPaywall = true }
    }

    /// "Open in Doc Reader" from another app.
    private func handleOpen(_ url: URL) {
        guard url.isFileURL else { return }
        guard DocKind.detect(url: url) != .unknown else {
            actions.toast = "That file type isn't supported"
            return
        }
        let hasRoom = LibraryLogic.canAdd(currentCount: library.items.count, isPro: pro.isPro)
        if hasRoom, let item = library.importFile(at: url) {
            removeInboxCopy(url)
            transient = nil
            path = [.item(item.id)]
            Haptics.success()
            return
        }
        // Library is full on the free plan, or the copy failed: still open it, just don't keep it.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = dir.appendingPathComponent(LibraryStore.safeFileName(url.lastPathComponent))
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: copy)
            removeInboxCopy(url)
            transient = TransientFile(url: copy, libraryFull: !hasRoom)
        } catch {
            actions.toast = "The file couldn't be opened"
        }
    }

    private func removeInboxCopy(_ url: URL) {
        if url.path.contains("/Inbox/") { try? FileManager.default.removeItem(at: url) }
    }
}

struct TagFilterBar: View {
    let tags: [TagColor]
    @Binding var selection: TagColor?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(tags) { tag in
                    Button {
                        selection = selection == tag ? nil : tag
                        Haptics.tap()
                    } label: {
                        HStack(spacing: 6) {
                            Circle().fill(tag.color).frame(width: 10, height: 10)
                            Text(tag.name).font(.caption.weight(.medium))
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 38)
                        .background(Capsule().fill(selection == tag ? tag.color.opacity(0.25) : Kit.card))
                        .overlay(Capsule().stroke(selection == tag ? tag.color : Color.clear, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("tagFilter-\(tag.rawValue)")
                    .accessibilityAddTraits(selection == tag ? .isSelected : [])
                }
            }
        }
    }
}

/// A document opened from another app that isn't kept, mostly because the free library is full: viewable, not saved.
struct TransientViewer: View {
    let url: URL
    let libraryFull: Bool
    let onClose: () -> Void
    @State private var showPaywall = false

    var body: some View {
        NavigationStack {
            DocumentViewerView(source: .file(url))
                .safeAreaInset(edge: .top) {
                    Button { if libraryFull { showPaywall = true } } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "info.circle")
                            Text(libraryFull ? "Your free library is full, so this file isn't saved. Go Pro to keep unlimited files."
                                 : "This file couldn't be saved in your library. Your iPhone may be out of space.")
                                .multilineTextAlignment(.leading)
                        }
                        .font(.footnote)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.accentSoft)
                    }
                    .buttonStyle(.plain)
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close", action: onClose) }
                }
        }
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }
}
