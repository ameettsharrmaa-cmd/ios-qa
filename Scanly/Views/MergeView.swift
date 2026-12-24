import SwiftUI
import PDFKit

/// Pick scans in the order they should be joined.
struct MergeView: View {
    /// Called with the merged file.
    let onMerged: (URL) -> Void
    @EnvironmentObject var store: DocumentStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selection: [URL] = []
    @State private var problem: String?

    var body: some View {
        ScrollView {
            if store.docs.count < 2 {
                KitEmpty(systemName: "doc.on.doc", title: "Two scans needed", message: "Scan or import another PDF, then merge.")
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Tap files in the order to merge").font(.subheadline).foregroundStyle(.secondary)
                    LazyVGrid(columns: ScanGrid.columns(large: typeSize.isAccessibilitySize), spacing: 20) {
                        ForEach(store.docs) { doc in tile(doc) }
                    }
                }
                .padding(16)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Merge PDFs")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { mergeBar }
        .alert("Couldn't merge", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func tile(_ doc: DocItem) -> some View {
        let place = selection.firstIndex(of: doc.url).map { $0 + 1 }
        return Button { toggle(doc.url) } label: { ScanTile(doc: doc, order: place) }
            .buttonStyle(.plain)
            .accessibilityLabel(doc.spokenSummary)
            .accessibilityValue(place.map { "Number \($0) in the merge" } ?? "")
            .accessibilityAddTraits(place == nil ? [] : [.isSelected])
            .accessibilityIdentifier("docRow")
    }

    private var mergeBar: some View {
        Button { merge() } label: {
            Label(selection.count < 2 ? "Merge" : "Merge \(selection.count) PDFs", systemImage: "doc.on.doc.fill")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(selection.count < 2)
        .accessibilityIdentifier("confirmMergeButton")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Kit.page)
    }

    private func toggle(_ url: URL) {
        if let i = selection.firstIndex(of: url) { selection.remove(at: i) } else { selection.append(url) }
    }

    private func merge() {
        // A file that can't be read must be named, not left out without a word.
        var docs: [PDFDocument] = []
        for url in selection {
            let doc = PDFDocument(url: url)
            if let text = PDFTools.problem(with: doc, name: url.deletingPathExtension().lastPathComponent) {
                problem = text
                return
            }
            if let doc { docs.append(doc) }
        }
        guard let data = PDFTools.merge(docs).dataRepresentation(),
              let url = store.save(data, name: "Merged \(DocumentStore.defaultScanName().dropFirst(5))") else {
            problem = "The new PDF couldn't be saved. Your iPhone may be out of space."
            return
        }
        onMerged(url)
    }
}
