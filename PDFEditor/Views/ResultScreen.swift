import QuickLook
import SwiftUI

/// What a converter made.
struct ConvertResult: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    /// A new PDF in the app, which can be opened.
    var saved: URL?
    /// Files to save or share (Word, text, pictures).
    var files: [URL] = []
    /// The picture on the result screen.
    var kind = FileKind.pdf
}

/// The same screen after everything the app makes: open and edit it, save it, share it.
struct ResultScreen: View {
    let result: ConvertResult
    let screenTitle: String
    let onOpen: (URL) -> Void
    let onDone: () -> Void
    /// Nil = there is nothing to do again.
    var onAnother: (() -> Void)?
    var anotherTitle = "Convert another file"

    @State private var savingFiles: ExportFiles?
    @State private var sharingFiles: ExportFiles?
    @State private var writing: ExportFile?
    @State private var looking: URL?
    @State private var toast: String?

    private var files: [URL] { result.saved.map { [$0] } ?? result.files }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 8) {
                        ReadyPicture(kind: result.kind)
                        Text(result.title).font(.title2.weight(.bold)).accessibilityIdentifier("toolResultTitle")
                        Text(result.detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .kitCard(padding: 18)
                    .padding(.bottom, 8)
                    open
                    if !files.isEmpty {
                        HStack(spacing: 10) {
                            Button { savingFiles = ExportFiles(urls: files) } label: { Label("Save", systemImage: "folder") }
                                .accessibilityLabel("Save to Files")
                                .accessibilityIdentifier("toolSave")
                            Button { sharingFiles = ExportFiles(urls: files) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                                .accessibilityIdentifier("toolShare")
                        }
                        .buttonStyle(KitSecondaryButtonStyle())
                    }
                    if let onAnother {
                        Button(action: onAnother) { Label(anotherTitle, systemImage: "arrow.clockwise") }
                            .font(.callout.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("toolAnother")
                    }
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle(screenTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDone).accessibilityIdentifier("toolDone") }
            }
            .toast($toast)
        }
        .sheet(item: $savingFiles) { f in
            SaveToPicker(files: f.urls) { _ in
                savingFiles = nil
                Haptics.success()
                toast = "Saved"
            }
            .ignoresSafeArea()
        }
        .sheet(item: $sharingFiles) { f in ShareSheet(items: f.urls) }
        .sheet(item: $writing) { f in TextFileEditor(url: f.url) { toast = "Changes saved" } }
        .quickLookPreview($looking, in: result.files)
    }

    @ViewBuilder private var open: some View {
        if let saved = result.saved {
            Button { onOpen(saved) } label: { Label("Open & Edit", systemImage: "pencil") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("toolOpen")
        } else if result.kind == .text, let file = result.files.first {
            Button { writing = ExportFile(url: file) } label: { Label("Open & Edit", systemImage: "pencil") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("toolEditText")
        } else if result.kind == .word || result.kind == .jpg, let file = result.files.first {
            Button { looking = file } label: { Label("Open", systemImage: "eye") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("toolLook")
        }
    }
}

/// Changes the words of a text file right after it was made.
struct TextFileEditor: View {
    let url: URL
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var before = ""
    @State private var askDiscard = false
    @State private var problem = false

    var body: some View {
        NavigationStack {
            TextEditor(text: $text)
                .font(.body)
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .padding(12)
                .background(Kit.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .padding(16)
                .background(Kit.page.ignoresSafeArea())
                .accessibilityIdentifier("textFileEditor")
                .navigationTitle(url.deletingPathExtension().lastPathComponent)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { if text == before { dismiss() } else { askDiscard = true } }
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).accessibilityIdentifier("textFileSave") }
                }
                .confirmationDialog("Close without saving?", isPresented: $askDiscard, titleVisibility: .visible) {
                    Button("Discard Changes", role: .destructive) { dismiss() }
                    Button("Keep Editing", role: .cancel) {}
                }
                .alert("The changes could not be saved", isPresented: $problem) { Button("OK", role: .cancel) {} }
        }
        .interactiveDismissDisabled(text != before)
        .onAppear {
            before = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            text = before
        }
    }

    private func save() {
        guard (try? Data(text.utf8).write(to: url, options: .atomic)) != nil else { problem = true; return }
        Haptics.success()
        let changed = text != before
        dismiss()
        if changed { onSaved() }
    }
}
