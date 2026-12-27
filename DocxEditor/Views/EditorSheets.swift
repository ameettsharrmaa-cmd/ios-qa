import SwiftUI

struct FindReplaceView: View {
    @ObservedObject var editor: EditorController
    let onReplaceAll: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var replacement = ""
    @State private var matchCase = false
    @State private var notFound = false
    @State private var count = 0

    /// Changing it restarts the count.
    private struct CountKey: Equatable {
        let query: String
        let matchCase: Bool
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    fields
                    HStack {
                        Button { matchCase.toggle() } label: {
                            KitChip(title: "Match Case", selected: matchCase)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(matchCase ? [.isSelected] : [])
                        Spacer()
                        Text(status)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(count > 0 && !query.isEmpty ? Kit.blue : Color.secondary)
                            .accessibilityIdentifier("matchCount")
                    }
                    buttons
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Find & Replace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        // Counting scans the whole document, so wait for a pause in typing.
        .task(id: CountKey(query: query, matchCase: matchCase)) {
            notFound = false
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else { return }
            recount()
        }
    }

    private var fields: some View {
        VStack(spacing: 0) {
            field("Find", text: $query, icon: "magnifyingglass", id: "findField")
            Rectangle().fill(Kit.line).frame(height: 1).padding(.leading, 48)
            field("Replace with", text: $replacement, icon: "arrow.2.squarepath", id: "replaceField")
        }
        .kitCard(padding: 0)
    }

    private func field(_ title: String, text: Binding<String>, icon: String, id: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(Kit.blue).frame(width: 22).accessibilityHidden(true)
            TextField(title, text: text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .frame(minHeight: 50)
                .accessibilityIdentifier(id)
        }
        .padding(.horizontal, 14)
    }

    private var buttons: some View {
        HStack(spacing: 8) {
            Button("Find Next") {
                notFound = !editor.findNext(query, caseSensitive: matchCase)
            }
            .buttonStyle(CompactButtonStyle(filled: false))
            .accessibilityIdentifier("findNextButton")
            Button("Replace") {
                editor.replaceCurrent(query, with: replacement, caseSensitive: matchCase)
                recount()
            }
            .buttonStyle(CompactButtonStyle(filled: false))
            .accessibilityIdentifier("replaceButton")
            Button("Replace All") {
                let n = editor.replaceAll(query, with: replacement, caseSensitive: matchCase)
                onReplaceAll(n)
                dismiss()
            }
            .buttonStyle(CompactButtonStyle(filled: true))
            .accessibilityIdentifier("replaceAllButton")
        }
        .disabled(query.isEmpty)
    }

    private func recount() {
        count = query.isEmpty ? 0 : editor.matchCount(query, caseSensitive: matchCase)
    }

    private var status: String {
        if query.isEmpty { return "" }
        if notFound || count == 0 { return "No matches" }
        return count == 1 ? "1 match" : "\(count) matches"
    }
}

/// A shorter version of the kit buttons, for three in a row.
private struct CompactButtonStyle: ButtonStyle {
    let filled: Bool
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(filled ? Color.white : Kit.blue)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(filled ? Kit.blue : Kit.tint, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
            .contentShape(Rectangle())
    }
}

struct InsertTableView: View {
    let onInsert: ([[String]]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var rows = 3
    @State private var columns = 3
    @State private var cells: [[String]] = Array(repeating: Array(repeating: "", count: 6), count: 10)

    var body: some View {
        NavigationStack {
            Form {
                Section("Size") {
                    Stepper("Rows: \(rows)", value: $rows, in: 1...10)
                    Stepper("Columns: \(columns)", value: $columns, in: 1...6)
                }
                Section {
                    ScrollView(.horizontal) {
                        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(0..<rows, id: \.self) { r in
                                GridRow {
                                    ForEach(0..<columns, id: \.self) { c in
                                        TextField(r == 0 ? "Header \(c + 1)" : "Cell", text: $cells[r][c])
                                            .textFieldStyle(.roundedBorder)
                                            .font(r == 0 ? .body.weight(.semibold) : .body)
                                            .frame(width: 120)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Contents")
                } footer: {
                    Text("The first row is styled as the header. Cells can be left empty.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page)
            .navigationTitle("Insert Table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Insert") {
                        let table = cells.prefix(rows).map { Array($0.prefix(columns)) }
                        onInsert(table)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("insertTableConfirm")
                }
            }
        }
    }
}

/// Changes the words in the cells of a table that is already in the document.
struct EditTableView: View {
    /// Called when the app leaves the screen with cells still being typed, and again with the first
    /// table if the user then cancels. iOS may close the app in the background: without this the typed
    /// cells were lost.
    var onKeep: (DocxTable) -> Void = { _ in }
    let onSave: (DocxTable) -> Void
    private let original: DocxTable
    @State private var kept = false
    @Environment(\.dismiss) private var dismiss
    @State private var table: DocxTable
    /// What is typed so far, applied to the table when saving.
    @State private var texts: [[String]]

    init(table: DocxTable, onKeep: @escaping (DocxTable) -> Void = { _ in }, onSave: @escaping (DocxTable) -> Void) {
        self.onKeep = onKeep
        self.onSave = onSave
        original = table
        _table = State(initialValue: table)
        _texts = State(initialValue: table.cells.map { $0.map(\.editText) })
    }

    var body: some View {
        NavigationStack {
            GeometryReader { area in
                ScrollView([.horizontal, .vertical]) {
                    // Directly in the scroll view, so a long table builds only the rows on screen.
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(texts.indices, id: \.self) { r in
                            HStack(alignment: .top, spacing: 8) {
                                ForEach(texts[r].indices, id: \.self) { c in field(r, c) }
                            }
                        }
                        Button {
                            table.addRow()
                            texts.append(Array(repeating: "", count: table.cells.last?.count ?? 0))
                        } label: {
                            Label("Add Row", systemImage: "plus.circle.fill").font(.body.weight(.semibold))
                        }
                        .padding(.vertical, 8)
                        .accessibilityIdentifier("addTableRow")
                    }
                    .padding(16)
                    // A two-way scroll view would centre a short table.
                    .frame(minWidth: area.size.width, minHeight: area.size.height, alignment: .topLeading)
                }
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Edit Table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if kept { onKeep(original) }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        save()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .accessibilityIdentifier("saveTable")
                }
            }
        }
        .interactiveDismissDisabled()
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            let now = edited
            guard kept || now != original else { return }
            kept = true
            onKeep(now)
        }
    }

    private func field(_ r: Int, _ c: Int) -> some View {
        let cell = table.cells[r][c]
        return TextField("Cell", text: $texts[r][c], axis: .vertical)
            .font(r == 0 ? .body.weight(.semibold) : .body)
            .padding(10)
            .frame(width: CGFloat(cell.span) * 148 - 8, alignment: .topLeading)
            .background(Kit.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            // The lower cells of a merged column hold no text of their own.
            .disabled(cell.merge != nil && cell.merge != "restart")
            .opacity(cell.merge != nil && cell.merge != "restart" ? 0.4 : 1)
            .accessibilityIdentifier("cell-\(r)-\(c)")
    }

    /// The table with everything typed so far.
    private var edited: DocxTable {
        var edited = table
        for r in texts.indices {
            for c in texts[r].indices {
                edited.setText(texts[r][c], row: r, cell: c)
            }
        }
        return edited
    }

    private func save() { onSave(edited) }
}

struct WordCountView: View {
    let stats: TextTools.Stats
    @Environment(\.dismiss) private var dismiss

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    tile("Words", "\(stats.words)", icon: "textformat")
                    tile("Reading time", stats.readingMinutes == 0 ? "—" : "\(stats.readingMinutes) min", icon: "clock")
                    tile("Characters", "\(stats.characters)", icon: "character")
                    tile("Without spaces", "\(stats.charactersWithoutSpaces)", icon: "arrow.left.and.right")
                    tile("Paragraphs", "\(stats.paragraphs)", icon: "paragraphsign")
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Word Count")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .accessibilityIdentifier("wordCountSheet")
    }

    private func tile(_ title: String, _ value: String, icon: String) -> some View {
        HStack(spacing: 10) {
            KitIconBox(systemName: icon, solid: false, size: 38)
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.title3.bold())
                Text(title).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        }
        .kitCard(padding: 12)
    }
}
