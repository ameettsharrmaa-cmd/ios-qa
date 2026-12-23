import SwiftUI

/// Pro: custom words and names that are always spelled right.
@MainActor
struct DictionaryView: View {
    @EnvironmentObject var dictionary: DictionaryStore
    @State private var showAdd = false
    @State private var pendingDelete: DictionaryTerm?

    var body: some View {
        List {
            if dictionary.terms.isEmpty {
                KitEmpty(systemName: "character.book.closed", title: "No words yet",
                         message: "Add names, brands and jargon. SayNeat hints them to speech recognition and fixes them after cleanup.")
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
            ForEach(dictionary.terms) { term in
                TermRow(term: term)
                    .listRowInsets(EdgeInsets(top: 18, leading: 30, bottom: 18, trailing: 30))
                    .listRowSeparator(.hidden)
                    .listRowBackground(CardRowBackground())
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = term }
                    }
            }
            if !dictionary.terms.isEmpty {
                Text("Swipe left on a word to delete it.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Personal Dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add Word")
                    .accessibilityIdentifier("addTermButton")
            }
        }
        .sheet(isPresented: $showAdd) { AddTermSheet() }
        .confirmationDialog("Delete this word?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Word", role: .destructive) {
                if let t = pendingDelete { dictionary.delete(t.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }
}

/// The right spelling, with its first letter as a picture and what it is often heard as.
private struct TermRow: View {
    let term: DictionaryTerm

    var body: some View {
        HStack(spacing: 12) {
            Text(String(term.term.prefix(1)).uppercased())
                .font(.headline)
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(term.term).font(.body.weight(.semibold))
                if !term.soundsLike.isEmpty {
                    Text("Sounds like: \(term.soundsLike.joined(separator: ", "))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("termRow")
            Spacer(minLength: 0)
        }
    }
}

@MainActor
struct AddTermSheet: View {
    @EnvironmentObject var dictionary: DictionaryStore
    @Environment(\.dismiss) private var dismiss
    @State private var term = ""
    @State private var soundsLike = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Word or name, e.g. Anaya", text: $term)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("termField")
                } header: {
                    Text("Spelling")
                }
                Section {
                    TextField("Optional, comma separated", text: $soundsLike)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("soundsLikeField")
                } header: {
                    Text("Often heard as")
                } footer: {
                    Text("How speech recognition tends to mishear it, for example \"a naya, ananya\".")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Add Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        dictionary.add(term: term, soundsLike: soundsLike)
                        dismiss()
                    }
                    .disabled(term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("saveTermButton")
                }
            }
        }
    }
}
