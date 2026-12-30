import SwiftUI

/// What was chosen in the file menu.
enum FileAction {
    case open
    case edit
    case rename(String)
    case share
    case convert
    case details
    case delete
    case dismiss
}

/// `FileOptionsBottomSheet.kt`: the menu of one file, with the rename and delete dialogs.
struct FileOptionsSheet: View {
    let document: DocItem
    let canEdit: Bool
    let onAction: (FileAction) -> Void

    @State private var showRename = false
    @State private var showDelete = false
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                Text(document.fileName)
                    .font(Typo.font(16, .bold))
                    .foregroundStyle(Palette.onSurface)
                    .lineLimit(2)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("fileMenuTitle")
                optionRow("Open", "arrow.up.forward.square") { onAction(.open) }
                if canEdit {
                    optionRow("Edit", "pencil") { onAction(.edit) }
                }
                optionRow("Rename", "character.cursor.ibeam") {
                    newName = document.fileName
                    showRename = true
                }
                optionRow("Share", "square.and.arrow.up") { onAction(.share) }
                optionRow("Convert", "arrow.left.arrow.right") { onAction(.convert) }
                optionRow("Details", "info.circle.fill") { onAction(.details) }
                optionRow("Delete", "trash.fill", destructive: true) { showDelete = true }
            }
            .padding(.horizontal, 8)
            .padding(.top, 20)
            .padding(.bottom, 16)
        }
        .background(Palette.surface)
        .alert("Rename file", isPresented: $showRename) {
            TextField("New name", text: $newName)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
            Button("Rename") { confirmRename() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Delete file?", isPresented: $showDelete) {
            Button("Delete", role: .destructive) { onAction(.delete) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\"\(document.fileName)\" will be permanently deleted.")
        }
    }

    /// Renames when the name is not blank and differs; the sheet closes either way.
    private func confirmRename() {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && newName != document.fileName {
            onAction(.rename(trimmed))
        } else {
            onAction(.dismiss)
        }
    }

    private func optionRow(_ label: String, _ symbol: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        let color = destructive ? Palette.error : Palette.onSurface
        return Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .frame(width: 24)
                Text(label).font(Typo.bodyLarge)
                Spacer(minLength: 0)
            }
            .foregroundStyle(color)
            .padding(.horizontal, 16)
            .frame(height: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("fileMenu-\(label)")
    }
}
