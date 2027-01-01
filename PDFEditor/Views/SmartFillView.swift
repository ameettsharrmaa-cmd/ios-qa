import PDFKit
import SwiftUI

/// Shown in Fill Form for a PDF without fillable fields: the blanks that were found, with the saved details
/// already in them. The user checks and corrects every answer before anything is written on the page.
struct SmartFillView: View {
    let doc: PDFDocument
    let onEdit: DocEdit
    @Environment(\.dismiss) private var dismiss
    @State private var blanks: [FormBlank] = []
    @State private var answers: [Int: String] = [:]
    @State private var loading = true
    @State private var showDetails = false

    private var ready: [(blank: FormBlank, text: String)] {
        blanks.compactMap { blank in
            let text = (answers[blank.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : (blank: blank, text: text)
        }
    }

    var body: some View {
        Group {
            if loading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Reading the form\u{2026}").font(.subheadline).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("smartFillLoading")
            } else if blanks.isEmpty {
                PictureEmpty(picture: QuickAction.fill.picture, title: "No blanks found",
                         message: "This PDF has no fillable fields and no labelled blanks such as \u{201C}Name: ____\u{201D}. Use Text to type anywhere on the page.")
                    .frame(maxHeight: .infinity)
            } else {
                list
            }
        }
        .task { await load() }
        .sheet(isPresented: $showDetails) {
            MyDetailsView { saved in fill(from: saved, overwrite: false) }
        }
    }

    private var list: some View {
        Form {
            Section {
                Button { showDetails = true } label: { Label("Edit My Details", systemImage: "person.text.rectangle") }
                    .accessibilityIdentifier("myDetailsButton")
                    .listRowBackground(Kit.card)
            } footer: {
                Text("\(blanks.count) blank\(blanks.count == 1 ? "" : "s") found. \(ready.count) filled from your details. Check each answer, type the missing ones, then tap Fill. Nothing leaves this iPhone.")
                    .accessibilityIdentifier("smartFillNote")
            }
            Section("Answers") {
                ForEach(blanks) { blank in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(blank.label + (doc.pageCount > 1 ? " \u{00B7} page \(blank.pageIndex + 1)" : ""))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle((answers[blank.id] ?? "").isEmpty ? Kit.blue : Color.secondary)
                        TextField("Type your answer", text: Binding(get: { answers[blank.id] ?? "" }, set: { answers[blank.id] = $0 }))
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("blank-\(blank.id)")
                    }
                    .listRowBackground(Kit.card)
                }
            }
            Section {
                Button("Fill \(ready.count) Blank\(ready.count == 1 ? "" : "s")") { write() }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(ready.isEmpty)
                    .opacity(ready.isEmpty ? 0.5 : 1)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                    .accessibilityIdentifier("smartFillButton")
            }
        }
        .scrollContentBackground(.hidden)
    }

    private func load() async {
        guard loading else { return }
        blanks = await SmartFill.blanks(in: doc)
        fill(from: AutoFill.load(), overwrite: true)
        loading = false
    }

    private func fill(from details: MyDetails, overwrite: Bool) {
        for blank in blanks where overwrite || (answers[blank.id] ?? "").isEmpty {
            answers[blank.id] = AutoFill.value(forField: blank.label, details: details) ?? (overwrite ? "" : answers[blank.id] ?? "")
        }
    }

    private func write() {
        let chosen = ready
        guard !chosen.isEmpty else { return }
        // What was typed here for a detail that is not saved yet is kept for the next form.
        var details = AutoFill.load()
        let before = details
        for answer in chosen { SmartFill.remember(answer.text, as: answer.blank.kind, in: &details) }
        if details != before { AutoFill.save(details) }
        onEdit("Form filled") { target in SmartFill.write(chosen, into: target) }
        Haptics.success()
        dismiss()
    }
}
