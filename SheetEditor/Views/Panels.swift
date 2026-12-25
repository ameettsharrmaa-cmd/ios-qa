import SwiftUI
import Charts

// MARK: - Sort

@MainActor
struct SortPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    let range: CellRange
    @State private var column: Int
    @State private var ascending = true
    @State private var hasHeader: Bool

    init(model: EditorModel) {
        self.model = model
        let r = model.workingRange
        range = r
        _column = State(initialValue: min(max(model.active.col, r.left), r.right))
        let headerLooksLikeText = (r.left...r.right).allSatisfy { c in
            if case .text = model.value(at: CellRef(row: r.top, col: c)) { return true }
            return model.input(at: CellRef(row: r.top, col: c)).isEmpty
        }
        _hasHeader = State(initialValue: r.rowCount > 1 && headerLooksLikeText)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Range", value: range.name)
                    Picker("Sort by", selection: $column) {
                        ForEach(range.left...range.right, id: \.self) { c in
                            Text(title(for: c)).tag(c)
                        }
                    }
                    Picker("Order", selection: $ascending) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("sortOrder")
                    Toggle("First row is a header", isOn: $hasHeader)
                        .accessibilityIdentifier("sortHeaderToggle")
                } footer: {
                    Text("Select a range first to sort only part of the sheet. Formulas keep pointing at their own row.")
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { sortButton }
            .navigationTitle("Sort")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var sortButton: some View {
        let rows = range.rowCount - (hasHeader ? 1 : 0)
        return Button {
            model.sort(by: column, ascending: ascending, hasHeader: hasHeader, range: range)
            Haptics.success()
            dismiss()
        } label: {
            Label("Sort \(rows) Rows", systemImage: "arrow.up.arrow.down")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(rows < 2)
        .accessibilityIdentifier("sortApply")
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Kit.page)
    }

    private func title(for c: Int) -> String {
        let letter = CellRef.columnName(c)
        let head = model.display(at: CellRef(row: range.top, col: c))
        return hasHeader && !head.isEmpty ? "\(letter): \(head)" : "Column \(letter)"
    }
}

// MARK: - Find

@MainActor
struct FindPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let results = model.find(query)
        NavigationStack {
            List {
                if !query.isEmpty {
                    Section(results.count == 1 ? "1 match" : "\(results.count) matches") {
                        ForEach(results) { r in
                            Button {
                                model.show(r)
                                dismiss()
                            } label: {
                                resultRow(r)
                            }
                            .listRowBackground(Kit.card)
                            .accessibilityIdentifier("findResult")
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Kit.page.ignoresSafeArea())
            .overlay {
                if query.isEmpty {
                    KitEmpty(systemName: "magnifyingglass", title: "Find anything",
                             message: "Values and formulas on every sheet.")
                } else if results.isEmpty {
                    KitEmpty(systemName: "magnifyingglass", title: "No matches", message: "Nothing contains “\(query)”.")
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Find")
            .navigationTitle("Find")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    /// Cell address in a blue tile, then what the cell shows.
    private func resultRow(_ r: EditorModel.FindResult) -> some View {
        HStack(spacing: 12) {
            Text(r.ref.name)
                .font(.footnote.weight(.bold).monospacedDigit())
                .foregroundStyle(Kit.blue)
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(minWidth: 52, minHeight: 34)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(r.text.isEmpty ? " " : r.text).foregroundStyle(Color.primary)
                Text(r.sheetName).font(.caption).foregroundStyle(Color.secondary)
            }
            .lineLimit(1)
        }
        .frame(minHeight: 44)
    }
}

// MARK: - Chart (Pro)

enum ChartKind: String, CaseIterable, Identifiable {
    case bar, line, pie
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

@MainActor
struct ChartPanel: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss
    @State private var kind: ChartKind = .bar
    @State private var image: UIImage?
    private let range: CellRange
    private let data: ChartData?

    private static let paletteHex: [String] = ["2563EB", "EA580C", "0D9488", "7C3AED", "CA8A04", "DB2777", "16A34A", "6B7280"]
    static let palette: [Color] = paletteHex.compactMap { (hex: String) -> Color? in Color(hex: hex) }

    init(model: EditorModel) {
        self.model = model
        let r = model.workingRange
        range = r
        data = ChartData.make(range: r, value: { model.value(at: $0) }, text: { model.display(at: $0) })
    }

    var body: some View {
        NavigationStack {
            Group {
                if let data {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Picker("Chart type", selection: $kind) {
                                ForEach(ChartKind.allCases) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .accessibilityIdentifier("chartTypePicker")

                            VStack(alignment: .leading, spacing: 16) {
                                ChartCanvas(data: data, kind: kind)
                                    .frame(height: 300)
                                    .accessibilityIdentifier("chartView")
                                legend(data)
                            }
                            .kitCard(padding: 16)

                            Label(range.name, systemImage: "tablecells")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Kit.blue)
                                .padding(.horizontal, 12)
                                .frame(minHeight: 32)
                                .background(Kit.tint, in: Capsule())
                                .accessibilityLabel("Range \(range.name)")
                        }
                        .padding()
                    }
                } else {
                    KitEmpty(systemName: "chart.bar.xaxis", title: "Select numbers to chart",
                             message: "Close this, long-press a cell and drag over labels and numbers, such as A1:C6.")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Chart")
            .blueNavigationBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text("Close").foregroundStyle(Color.white) }
                }
                if let image {
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: Image(uiImage: image), preview: SharePreview("Chart", image: Image(uiImage: image))) {
                            Image(systemName: "square.and.arrow.up").foregroundStyle(Color.white)
                        }
                        .accessibilityLabel("Share Chart")
                        .accessibilityIdentifier("shareChart")
                    }
                }
            }
            .task(id: kind) { renderImage() }
        }
    }

    @ViewBuilder
    private func legend(_ data: ChartData) -> some View {
        let names = kind == .pie ? data.pieSlices.map(\.category) : data.seriesNames
        let indices = kind == .pie ? data.pieSlices.map(\.categoryIndex) : Array(data.seriesNames.indices)
        if names.count > 1 || kind == .pie {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(Array(zip(names, indices).enumerated()), id: \.offset) { _, pair in
                    HStack(spacing: 6) {
                        Circle().fill(ChartPanel.color(pair.1)).frame(width: 10, height: 10)
                        Text(pair.0).font(.caption).lineLimit(1)
                    }
                }
            }
        }
    }

    static func color(_ index: Int) -> Color {
        palette.isEmpty ? Kit.blue : palette[index % palette.count]
    }

    private func renderImage() {
        guard let data else { return }
        let content = ChartCanvas(data: data, kind: kind)
            .frame(width: 640, height: 400)
            .padding(24)
            .background(Color.white)
            .environment(\.colorScheme, .light)
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        image = renderer.uiImage
    }
}

/// The Swift Charts drawing, shared by the panel and the exported image.
@MainActor
struct ChartCanvas: View {
    let data: ChartData
    let kind: ChartKind

    var body: some View {
        switch kind {
        case .bar:
            Chart(data.points) { p in
                BarMark(x: .value("Category", p.category), y: .value("Value", p.value))
                    .foregroundStyle(ChartPanel.color(p.seriesIndex))
                    .position(by: .value("Series", p.series))
            }
        case .line:
            Chart(data.points) { p in
                LineMark(x: .value("Category", p.category), y: .value("Value", p.value), series: .value("Series", p.series))
                    .foregroundStyle(ChartPanel.color(p.seriesIndex))
                    .lineStyle(StrokeStyle(lineWidth: 3))
                PointMark(x: .value("Category", p.category), y: .value("Value", p.value))
                    .foregroundStyle(ChartPanel.color(p.seriesIndex))
            }
        case .pie:
            Chart(data.pieSlices) { p in
                SectorMark(angle: .value("Value", p.value), innerRadius: .ratio(0.5), angularInset: 1.5)
                    .foregroundStyle(ChartPanel.color(p.categoryIndex))
                    .cornerRadius(4)
            }
        }
    }
}
