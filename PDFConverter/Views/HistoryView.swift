import SwiftUI

/// "Recent conversions": open, share, rename and delete past results.
@MainActor
struct HistoryView: View {
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var router: Router
    @State private var search = ""
    @State private var renaming: Conversion?
    @State private var newName = ""
    @State private var pendingDelete: Conversion?
    @State private var sharing: [URL] = []

    private var filtered: [Conversion] {
        guard !search.isEmpty else { return history.items }
        return history.items.filter {
            $0.title.localizedCaseInsensitiveContains(search) || $0.kind.title.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        List {
            ForEach(filtered) { c in
                NavigationLink(value: Route.result(c.id)) {
                    ConversionRow(conversion: c, bytes: history.bytes(for: c))
                }
                .accessibilityIdentifier("historyRow")
                .cardRow()
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button { pendingDelete = c } label: { Label("Delete", systemImage: "trash") }
                        .tint(.red)
                    Button { newName = c.title; renaming = c } label: { Label("Rename", systemImage: "pencil") }
                        .tint(Kit.sky)
                }
                .swipeActions(edge: .leading) {
                    Button { sharing = history.urls(for: c) } label: { Label("Share", systemImage: "square.and.arrow.up") }
                        .tint(Kit.blue)
                }
                .contextMenu {
                    ShareLink(items: history.urls(for: c)) { Label("Share", systemImage: "square.and.arrow.up") }
                    Button { newName = c.title; renaming = c } label: { Label("Rename", systemImage: "pencil") }
                    Button(role: .destructive) { pendingDelete = c } label: { Label("Delete", systemImage: "trash") }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Kit.page.ignoresSafeArea())
        .overlay {
            if history.items.isEmpty {
                KitEmpty(systemName: "clock.arrow.circlepath", title: "No conversions yet",
                         message: "Converted files show up here, ready to share.")
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("historyEmpty")
            } else if filtered.isEmpty {
                KitEmpty(systemName: "magnifyingglass", title: "No results", message: "Nothing matches “\(search)”.")
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search conversions")
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle("Recent")
        .sheet(isPresented: Binding(get: { !sharing.isEmpty }, set: { if !$0 { sharing = [] } })) {
            ShareSheet(items: sharing).presentationDetents([.medium, .large])
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Save") {
                if let r = renaming { history.rename(r, to: newName); router.flash("Renamed") }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .confirmationDialog(
            "Delete “\(pendingDelete?.title ?? "")”?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let c = pendingDelete {
                    withAnimation { history.delete(c) }
                    Haptics.success()
                }
                pendingDelete = nil
            }
            .accessibilityIdentifier("confirmDeleteButton")
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The converted files will be removed from this iPhone. This can't be undone.")
        }
    }
}

@MainActor
struct ConversionRow: View {
    let conversion: Conversion
    let bytes: Int64

    private var ext: String { conversion.files.first.map { ($0 as NSString).pathExtension } ?? "" }

    var body: some View {
        HStack(spacing: 13) {
            FormatSheet(ext: ext, width: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(conversion.title).font(.body.weight(.semibold)).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private var detail: String {
        let files = conversion.files.count
        let type = ext.uppercased()
        let what = files > 1 ? "\(files) \(type) files" : type
        return "\(what) · \(Bytes.string(bytes)) · \(conversion.date.formatted(.relative(presentation: .named)))"
    }
}
