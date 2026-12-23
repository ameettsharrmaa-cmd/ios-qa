import SwiftUI

struct FoldersView: View {
    @EnvironmentObject var store: RecordingStore
    @State private var adding = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "Folders", subtitle: Format.count(store.folders.count, "folder"), trailing: {
                    Button { adding = true } label: { KitHeroIcon(systemName: "plus") }
                        .buttonStyle(.plain)
                        .accessibilityLabel("New folder")
                        .accessibilityIdentifier("newFolderButton")
                })
                KitSheet {
                    if store.folders.isEmpty {
                        KitEmpty(systemName: "folder", title: "No folders yet", message: "Sort recordings by meeting, class or project.")
                        Button("New folder") { adding = true }.buttonStyle(KitPrimaryButtonStyle())
                    } else {
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(store.folders) { tile($0) }
                        }
                    }
                }
            }
            .padding(.bottom, 16)
        }
        .sheet(isPresented: $adding) { FolderNameSheet(folder: nil) }
    }

    private func tile(_ folder: Folder) -> some View {
        NavigationLink(value: Route.folder(folder.id)) {
            KitTile(systemName: "folder.fill", title: folder.name,
                    subtitle: Format.count(store.items(in: folder.id).count, "recording"))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("folder-\(folder.name)")
    }
}

/// One folder: its recordings, rename and delete.
struct FolderView: View {
    let id: UUID
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var renaming = false
    @State private var deleting = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if store.items(in: id).isEmpty {
                    KitEmpty(systemName: "folder", title: "This folder is empty",
                             message: "Use Move to folder in a recording's menu.")
                } else {
                    RecordingList(recordings: store.items(in: id))
                }
            }
            .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(store.folder(id)?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Rename folder", systemImage: "pencil") { renaming = true }
                    Button("Delete folder", systemImage: "trash", role: .destructive) { deleting = true }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Folder actions")
                .accessibilityIdentifier("folderMenu")
            }
        }
        .sheet(isPresented: $renaming) { FolderNameSheet(folder: store.folder(id)) }
        .confirmationDialog("Delete this folder?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete folder", role: .destructive) {
                dismiss()
                store.deleteFolder(id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Its recordings are kept.") }
    }
}

/// Create (folder == nil) or rename a folder.
struct FolderNameSheet: View {
    let folder: Folder?
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var valid: Bool { store.validName(name, for: folder?.id) != nil }
    private var taken: Bool { !valid && !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var ideas: [String] { ["Meetings", "Lectures", "Ideas", "Interviews"].filter { store.validName($0) != nil } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TextField("Folder name", text: $name)
                        .font(.title3.weight(.semibold))
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { save() }
                        .kitCard()
                        .accessibilityIdentifier("folderNameField")
                    if taken { Text("You already have a folder with this name.").font(.footnote).foregroundStyle(.secondary) }
                    if folder == nil { suggestions }
                    Button("Save") { save() }
                        .buttonStyle(KitPrimaryButtonStyle())
                        .disabled(!valid)
                        .accessibilityIdentifier("saveFolder")
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle(folder == nil ? "New folder" : "Rename folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .onAppear {
            name = folder?.name ?? ""
            focused = true
        }
    }

    private var suggestions: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ideas, id: \.self) { idea in
                    Button { name = idea } label: { KitChip(title: idea, selected: name == idea) }
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 3)
        }
    }

    private func save() {
        guard valid else { return }
        if let folder { store.renameFolder(folder.id, to: name) } else { store.addFolder(name) }
        dismiss()
    }
}

struct MoveSheet: View {
    let recordingID: UUID
    @EnvironmentObject var store: RecordingStore
    @Environment(\.dismiss) private var dismiss
    @State private var newName = ""

    private var current: UUID? { store.recording(recordingID)?.folderID }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) {
                    row("No folder", icon: "tray.fill", id: nil)
                    ForEach(store.folders) { row($0.name, icon: "folder.fill", id: $0.id) }
                    newRow
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Move to folder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ title: String, icon: String, id: UUID?) -> some View {
        Button { move(to: id) } label: {
            HStack(spacing: 12) {
                KitIconBox(systemName: icon, solid: false, size: 38)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                if current == id { Image(systemName: "checkmark").foregroundStyle(Kit.blue) }
            }
            .kitCard(padding: 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(current == id ? [.isSelected] : [])
        .accessibilityIdentifier("moveTo-\(title)")
    }

    private var newRow: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "plus", solid: false, size: 38)
            TextField("New folder", text: $newName)
                .submitLabel(.done)
                .onSubmit { addAndMove() }
                .accessibilityIdentifier("moveNewFolderField")
            Button("Add") { addAndMove() }
                .fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(store.validName(newName) == nil)
        }
        .kitCard(padding: 11)
    }

    private func addAndMove() {
        guard let folder = store.addFolder(newName) else { return }
        move(to: folder.id)
    }

    private func move(to id: UUID?) {
        store.move(recordingID, to: id)
        dismiss()
    }
}
