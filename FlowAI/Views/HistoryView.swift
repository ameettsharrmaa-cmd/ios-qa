import SwiftUI

@MainActor
struct HistoryView: View {
    @Binding var path: [HomeRoute]
    @EnvironmentObject var history: FlowHistoryStore
    @State private var search = ""
    @State private var pendingDelete: DictationEntry?
    @State private var confirmClear = false

    private var filtered: [DictationEntry] {
        guard !search.isEmpty else { return history.entries }
        return history.entries.filter {
            $0.polished.localizedCaseInsensitiveContains(search) || $0.raw.localizedCaseInsensitiveContains(search)
        }
    }

    private var exportText: String {
        history.entries.map { e in
            "\(e.created.formatted(date: .abbreviated, time: .shortened)) · \(e.label)\n\(e.polished)"
        }
        .joined(separator: "\n\n---\n\n")
    }

    var body: some View {
        List {
            if history.entries.isEmpty {
                KitEmpty(systemName: "waveform", title: "No dictations yet",
                         message: "Your polished dictations appear here and in the SayNeat Keyboard.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } else if filtered.isEmpty {
                KitEmpty(systemName: "magnifyingglass", title: "No matches", message: "Try another word.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(filtered) { entry in
                NavigationLink(value: HomeRoute.entry(entry.id)) {
                    HistoryRow(entry: entry)
                }
                .accessibilityIdentifier("historyRow")
                .listRowInsets(EdgeInsets(top: 18, leading: 30, bottom: 18, trailing: 30))
                .listRowSeparator(.hidden)
                .listRowBackground(CardRowBackground())
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = entry }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Kit.page.ignoresSafeArea())
        .searchable(text: $search, prompt: "Search dictations")
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !history.entries.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: exportText) { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Export History")
                        .accessibilityIdentifier("exportHistoryButton")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear", role: .destructive) { confirmClear = true }
                        .accessibilityIdentifier("clearHistoryButton")
                }
            }
        }
        .confirmationDialog("Delete this dictation?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Dictation", role: .destructive) {
                if let e = pendingDelete { history.delete(e.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear All History", role: .destructive) { history.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes every dictation from SayNeat and the keyboard. It can't be undone.")
        }
    }
}

/// White rounded card behind a list row, so swipe actions keep working.
struct CardRowBackground: View {
    var body: some View {
        RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)
            .fill(Kit.card)
            .padding(.horizontal, 16)
            .padding(.vertical, 5)
    }
}

/// Style picture, the messy words on one line and the neat text under them.
struct HistoryRow: View {
    let entry: DictationEntry

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            KitIconBox(systemName: entry.style.icon, solid: false, size: 42)
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.polished)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if entry.raw != entry.polished {
                    MessyText(words: MessyMarkup.compare(raw: entry.raw, polished: entry.polished))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Text("\(entry.label) · \(entry.created.formatted(.relative(presentation: .named)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

@MainActor
struct EntryDetailView: View {
    let id: UUID
    @EnvironmentObject var history: FlowHistoryStore
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var editing = false
    @State private var toast: String?

    var body: some View {
        Group {
            if let entry = history.entry(id) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        KitSectionTitle("You said")
                        MessyBlock(words: MessyMarkup.compare(raw: entry.raw, polished: entry.polished))
                            .textSelection(.enabled)
                        NeatArrow()
                        neatCard(entry)
                    }
                    .padding(16)
                }
                .background(Kit.page.ignoresSafeArea())
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Edit") { editing = true }
                            .accessibilityIdentifier("entryEditButton")
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                            .accessibilityLabel("Delete")
                            .accessibilityIdentifier("deleteEntryButton")
                    }
                }
                .sheet(isPresented: $editing) {
                    EditTextSheet(title: "Edit Text", text: entry.polished) { newText in
                        var e = entry
                        e.polished = newText
                        e.words = WordAllowance.countWords(newText)
                        history.update(e)
                    }
                }
            } else {
                KitEmpty(systemName: "trash", title: "Dictation deleted", message: "")
                    .frame(maxHeight: .infinity)
                    .background(Kit.page.ignoresSafeArea())
            }
        }
        .navigationTitle("Dictation")
        .navigationBarTitleDisplayMode(.inline)
        .toast($toast)
        .confirmationDialog("Delete this dictation?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Dictation", role: .destructive) {
                history.delete(id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func neatCard(_ entry: DictationEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(entry.label, systemImage: entry.isRaw ? "waveform" : entry.style.icon)
                    .fontWeight(.semibold)
                    .foregroundStyle(Kit.blue)
                Spacer(minLength: 8)
                Text(entry.created.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            }
            .font(.caption)
            Text(entry.polished)
                .font(.title3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("entryText")
            detailActions(entry)
        }
        .kitCard(padding: 18)
    }

    private func detailActions(_ entry: DictationEntry) -> some View {
        HStack(spacing: 8) {
            Button {
                Clipboard.copy(entry.polished)
                toast = "Copied to clipboard"
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("entryCopyButton")
            ShareLink(item: entry.polished) { SquareIcon(systemName: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("entryShareButton")
        }
    }
}
