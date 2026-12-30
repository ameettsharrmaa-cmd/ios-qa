import SwiftUI

/// `CreateDocumentScreen.kt`: name and kind of a new blank document.
@MainActor
struct CreateDocumentView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore
    @EnvironmentObject private var files: FileListModel

    @State private var name = ""
    @State private var type: DocFileType = .docx
    @State private var errorMessage: String?
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "New document", onBack: { router.pop() }) { EmptyView() }
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Create a blank document")
                        .font(Typo.font(16, .bold))
                        .foregroundStyle(Palette.onSurface)
                    OutlinedField(label: "Document name", text: $name, id: "createName")
                    typeMenu
                    if let errorMessage {
                        Text(errorMessage)
                            .font(Typo.bodySmall)
                            .foregroundStyle(Palette.error)
                            .accessibilityIdentifier("createError")
                    }
                    Spacer().frame(height: 8)
                    Button {
                        create()
                    } label: {
                        if saving {
                            Spinner(color: Palette.onPrimary)
                        } else {
                            Text("Create")
                        }
                    }
                    .buttonStyle(FilledButtonStyle(height: 52, fullWidth: true))
                    .disabled(saving)
                    .accessibilityIdentifier("createButton")
                }
                .padding(24)
            }
        }
        .screenFrame()
    }

    private var typeMenu: some View {
        Menu {
            ForEach([DocFileType.docx, DocFileType.txt], id: \.self) { option in
                Button(option.name) { type = option }
            }
        } label: {
            NamedMenuLabel(name: "Type, \(type.name)") {
                DropdownField(label: "Type", value: type.name)
            }
        }
        .accessibilityLabel("Type, \(type.name)")
        .accessibilityIdentifier("createTypeMenu")
    }

    private func create() {
        errorMessage = nil
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            errorMessage = "Please enter a document name"
            return
        }
        saving = true
        defer { saving = false }
        do {
            let item = try store.createDocument(name: trimmed, type: type)
            files.loadFiles()
            router.replaceTop(with: .editor(item.id))
        } catch DocStoreError.nameTaken {
            errorMessage = "A document with that name already exists"
        } catch {
            errorMessage = "Create failed: \(error.localizedDescription)"
        }
    }
}
