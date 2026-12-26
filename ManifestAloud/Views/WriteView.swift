import SwiftUI

/// Compose or edit a text entry: a title and a large body.
/// Written: an affirmation with a live word count. Dump: a blank page, no word count,
/// optional title (today's date when left blank). Editing keeps the entry's own type.
@MainActor
struct WriteView: View {
    let kind: EntryType
    let existing: Entry?
    let initialText: String?
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var title: String
    @State private var text: String
    @State private var saving = false
    @FocusState private var bodyFocused: Bool

    init(kind: EntryType, existing: Entry?, initialText: String?) {
        self.kind = existing?.type ?? kind
        self.existing = existing
        self.initialText = initialText
        _title = State(initialValue: existing?.name ?? "")
        _text = State(initialValue: existing?.text ?? initialText ?? "")
    }

    private var isDump: Bool { kind == .dump }
    private var isEditing: Bool { existing != nil }
    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSave: Bool { !trimmedText.isEmpty && !saving }

    var body: some View {
        VStack(spacing: 0) {
            AppBar(title: isEditing ? "Edit" : (isDump ? "Dump" : "Write"), back: { router.pop() }, trailing: {
                Button("Save", action: save)
                    .buttonStyle(FlatStyle())
                    .disabled(!canSave)
                    .padding(.trailing, 8)
                    .accessibilityIdentifier("writeSave")
            })
            VStack(alignment: .leading, spacing: 0) {
                TextField("", text: $title, prompt: Text(isDump ? "Title (optional)" : "Title").foregroundColor(Palette.onSurfaceVariant))
                    .font(Typo.titleLarge)
                    .foregroundStyle(Palette.onSurface)
                    .frame(height: 56)
                    .accessibilityIdentifier("writeTitle")
                Rectangle()
                    .fill(Palette.outlineVariant)
                    .frame(height: 1)
                ZStack(alignment: .topLeading) {
                    if text.isEmpty {
                        Text(isDump ? "Empty your mind. Write whatever's on it…" : "Write your affirmation…")
                            .font(Typo.bodyLarge)
                            .foregroundStyle(Palette.onSurfaceVariant)
                            .padding(.top, 20)
                            .accessibilityHidden(true)
                    }
                    TextEditor(text: $text)
                        .font(Typo.bodyLarge)
                        .lineSpacing(5)
                        .foregroundStyle(Palette.onSurface)
                        .scrollContentBackground(.hidden)
                        .focused($bodyFocused)
                        .padding(.horizontal, -5)
                        .padding(.top, 12)
                        .accessibilityIdentifier("writeBody")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Dumps stay neutral and private: no word count.
                if !isDump {
                    Text(Entry.wordsLabel(Entry.wordCount(of: text)))
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .padding(.vertical, 12)
                        .accessibilityIdentifier("wordCount")
                } else {
                    Color.clear.frame(height: 12)
                }
            }
            .padding(.horizontal, 24)
        }
        .screenFrame()
        .onAppear {
            // A new entry starts with the keyboard up on the body.
            if !isEditing { bodyFocused = true }
        }
    }

    private func save() {
        guard canSave else { return }
        saving = true
        let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name: String
        if !rawTitle.isEmpty {
            name = rawTitle
        } else if isDump {
            name = Format.date(Format.nowMillis())
        } else {
            name = "Affirmation"
        }
        let saved: Bool
        if let existing {
            // Editing is not a new save: no events.
            saved = store.updateContent(existing, name: name, text: trimmedText)
        } else if isDump {
            saved = store.saveDump(name: name, text: trimmedText)
            if saved { Analytics.shared.logDumpSaved() }
        } else {
            saved = store.saveWritten(name: name, text: trimmedText)
            if saved { Analytics.shared.logWrittenSaved() }
        }
        guard saved else {
            saving = false
            overlays.showSnack("Could not save. Please try again.")
            return
        }
        if existing == nil {
            Analytics.shared.logFirstEntrySaved()
            router.finishSaved()
        } else {
            router.pop()
        }
    }
}

/// Read view of a written affirmation or dump, with Edit and Delete.
@MainActor
struct WrittenDetailView: View {
    let entryID: String
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        let entry = store.entry(id: entryID)
        return VStack(spacing: 0) {
            AppBar(title: "", back: { router.pop() }, trailing: {
                if let entry {
                    IconButton(symbol: "pencil", label: "Edit", id: "detailEdit") {
                        router.push(.write(kind: entry.type, existingID: entry.id, initialText: nil))
                    }
                    IconButton(symbol: "trash", label: "Delete", id: "detailDelete") {
                        askDelete(entry)
                    }
                }
            })
            if let entry {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(entry.name)
                            .font(Typo.headline)
                            .foregroundStyle(Palette.onSurface)
                            .accessibilityIdentifier("detailName")
                        Text(entry.isDump ? Format.date(entry.createdAt) : entry.subtitle)
                            .font(Typo.bodySmall)
                            .foregroundStyle(Palette.onSurfaceVariant)
                            .padding(.top, 6)
                            .accessibilityIdentifier("detailMeta")
                        Text(entry.text ?? "")
                            .font(Typo.bodyLarge)
                            .lineHeight(1.6, size: 16)
                            .foregroundStyle(Palette.onSurface)
                            .textSelection(.enabled)
                            .padding(.top, 24)
                            .accessibilityIdentifier("detailText")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
            } else {
                Spacer()
            }
        }
        .screenFrame()
    }

    private func askDelete(_ entry: Entry) {
        overlays.confirmDelete(entry) {
            if store.delete(entry) {
                router.pop()
                overlays.showSnack("Deleted \"\(entry.name)\"")
            } else {
                overlays.showSnack("Could not delete \"\(entry.name)\"")
            }
        }
    }
}
