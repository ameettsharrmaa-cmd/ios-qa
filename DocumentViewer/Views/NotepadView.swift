import SwiftUI

enum NotepadTab {
    case notes
    case journal
}

/// The notepad: quick notes and a journal with one page per day. Every page is a Word file of the document list
/// and opens in the app's editor, which saves notepad pages by itself.
@MainActor
struct NotepadView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var tab: NotepadTab = .notes
    @State private var query = ""
    @State private var now: Date = NotepadClock.now()
    /// The text of every notepad page, by document id: for the preview lines and the search.
    @State private var texts: [String: String] = [:]
    @State private var showNewNote = false
    @State private var newTitle = ""
    @State private var errorMessage: String?

    private var notepad: NotepadStore {
        NotepadStore(documents: store, now: now)
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Notepad", onBack: { router.pop() }) { EmptyView() }
            tabBar
            if let errorMessage {
                Text(errorMessage)
                    .font(Typo.bodySmall)
                    .foregroundStyle(Palette.error)
                    .padding(.top, 12)
                    .accessibilityIdentifier("notepadError")
            }
            switch tab {
            case .notes: notesPage
            case .journal: journalPage
            }
        }
        .overlay { newNoteDialog }
        .screenFrame()
        .onAppear { now = NotepadClock.now() }
        .onChange(of: scenePhase) { _, phase in
            // The app may come back on another day.
            if phase == .active { now = NotepadClock.now() }
        }
        .task(id: store.documents) { await loadTexts() }
    }

    // MARK: Tabs

    private var tabBar: some View {
        HStack(spacing: 0) {
            tabButton("Notes", id: "notepadTabNotes", value: .notes)
            tabButton("Daily journal", id: "notepadTabJournal", value: .journal)
        }
        .background(Palette.surface)
    }

    private func tabButton(_ title: String, id: String, value: NotepadTab) -> some View {
        let active: Bool = tab == value
        return Button {
            tab = value
        } label: {
            VStack(spacing: 0) {
                Text(title)
                    .font(Typo.titleSmall)
                    .foregroundStyle(active ? Palette.primary : Palette.onSurfaceVariant)
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
                Rectangle()
                    .fill(active ? Palette.primary : Palette.cardBorder)
                    .frame(height: 2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(active ? "on" : "off")
        .accessibilityIdentifier(id)
    }

    // MARK: Notes

    private var notesPage: some View {
        let found: [DocItem] = notepad.notes(matching: query, texts: texts)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                searchField
                Button("+ New") {
                    newTitle = ""
                    errorMessage = nil
                    showNewNote = true
                }
                .buttonStyle(FilledButtonStyle(height: 44))
                .accessibilityLabel("New note")
                .accessibilityIdentifier("noteNew")
            }
            .padding(16)
            if found.isEmpty {
                emptyNotes
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(found) { item in noteRow(item) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
            }
        }
    }

    private var emptyNotes: some View {
        let searching: Bool = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(spacing: 8) {
            Text(searching ? "No note found" : "No notes yet")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("notesEmpty")
            Text(searching ? "Try another word" : "Tap + New to write one")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14))
                .foregroundStyle(Palette.onSurfaceVariant)
                .accessibilityHidden(true)
            TextField("Search notes...", text: $query)
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurface)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .accessibilityIdentifier("noteSearch")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Text("✕")
                        .font(Typo.bodySmall)
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(-10)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("noteSearchClear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(Palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 8))
    }

    private func noteRow(_ item: DocItem) -> some View {
        let title: String = NotepadNames.noteTitle(fromFileName: item.fileName) ?? item.fileName
        return Button {
            router.push(.editor(item.id))
        } label: {
            NotepadRow(title: title, detail: DocFormat.listDate(item.lastModified), preview: preview(of: item))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("noteRow-\(title)")
    }

    // MARK: Daily journal

    private var journalPage: some View {
        let entries: [JournalEntry] = notepad.journalEntries()
        let today: String = notepad.today
        return ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(entries) { entry in journalRow(entry, isToday: entry.day == today) }
            }
            .padding(16)
        }
    }

    private func journalRow(_ entry: JournalEntry, isToday: Bool) -> some View {
        let date: String = NotepadNames.longDate(day: entry.day)
        return Button {
            openDay(entry.day)
        } label: {
            NotepadRow(title: isToday ? "Today" : date, detail: isToday ? date : "", preview: preview(of: entry.item),
                       highlighted: isToday)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("journalRow-\(entry.day)")
    }

    private func openDay(_ day: String) {
        errorMessage = nil
        do {
            let item = try notepad.openJournal(day: day)
            router.push(.editor(item.id))
        } catch {
            errorMessage = "Could not open the page: \(error.localizedDescription)"
        }
    }

    // MARK: Texts

    /// The first written line of a page.
    private func preview(of item: DocItem?) -> String {
        guard let item, let text = texts[item.id] else { return "Nothing written yet" }
        let lines: [String] = text.components(separatedBy: "\n")
        let first: String? = lines.first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        return first ?? "Nothing written yet"
    }

    /// Reads the notepad pages off the main thread, when the screen opens and after every change of the list.
    private func loadTexts() async {
        var urls: [String: URL] = [:]
        for item in store.documents where NotepadNames.isNotepadFile(item.fileName) {
            urls[item.id] = store.url(for: item)
        }
        let pages: [String: URL] = urls
        let read = await Task.detached(priority: .userInitiated) { () -> [String: String] in
            var out: [String: String] = [:]
            for (id, url) in pages {
                out[id] = DocumentTextLoader.editorText(url: url, type: .docx)
            }
            return out
        }.value
        if Task.isCancelled { return }
        texts = read
    }

    // MARK: New note

    @ViewBuilder
    private var newNoteDialog: some View {
        if showNewNote {
            ZStack {
                Color.black.opacity(0.32)
                    .ignoresSafeArea()
                    .onTapGesture { showNewNote = false }
                    .accessibilityHidden(true)
                newNoteCard
                    .padding(.horizontal, 32)
            }
        }
    }

    private var newNoteCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New note")
                .font(Typo.font(24, .bold))
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("noteDialogTitle")
            OutlinedField(label: "Title", text: $newTitle, id: "noteTitle")
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button("Cancel") { showNewNote = false }
                    .buttonStyle(OutlinedButtonStyle(height: 44))
                    .accessibilityIdentifier("noteCancel")
                Button("Create") { createNote() }
                    .buttonStyle(FilledButtonStyle(height: 44))
                    .accessibilityIdentifier("noteCreate")
            }
        }
        .padding(24)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 28))
    }

    private func createNote() {
        showNewNote = false
        do {
            let item = try notepad.createNote(title: newTitle)
            query = ""
            router.push(.editor(item.id))
        } catch {
            errorMessage = "Could not create the note: \(error.localizedDescription)"
        }
    }
}

/// One row of the notepad: title, a date, the first line of the text.
struct NotepadRow: View {
    let title: String
    let detail: String
    let preview: String
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(title)
                    .font(Typo.titleSmall)
                    .foregroundStyle(Palette.onSurface)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(detail)
                    .font(Typo.labelSmall)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .lineLimit(1)
            }
            Text(preview)
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.onSurfaceVariant)
                .lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(highlighted ? Palette.primaryContainer : Palette.surfaceVariant, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}
