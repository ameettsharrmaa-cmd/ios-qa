import SwiftUI
import PDFKit

// Sheets opened from the tools under a document: pages, signature, text recognition, compression.

struct PagesView: View {
    let doc: PDFDocument
    /// Saves the document; false when that failed.
    let onChange: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var tick = 0
    @State private var deleting: Int?
    @State private var saveFailed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                    ForEach(0..<doc.pageCount, id: \.self) { i in card(i) }
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Pages (\(doc.pageCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .accessibilityIdentifier("pagesView")
            .confirmationDialog("Delete this page?",
                                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                                titleVisibility: .visible,
                                presenting: deleting) { i in
                Button("Delete Page", role: .destructive) { change { PDFTools.delete(doc, page: i) } }
                Button("Cancel", role: .cancel) {}
            } message: { i in
                Text("Page \(i + 1) will be removed from this document.")
            }
            .alert("Couldn't save", isPresented: $saveFailed) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("Your iPhone may be out of space. Free some up, then change a page again to save.")
            }
        }
    }

    private func change(_ edit: () -> Void) {
        edit()
        tick += 1
        if !onChange() { saveFailed = true }
    }

    private func card(_ i: Int) -> some View {
        VStack(spacing: 4) {
            if let page = doc.page(at: i) {
                Image(uiImage: page.thumbnail(of: CGSize(width: 240, height: 320), for: .mediaBox))
                    .resizable().scaledToFit().frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Kit.line))
                    .id("\(i)-\(tick)")
                    .accessibilityLabel("Page \(i + 1)")
                    .padding(.bottom, 4)
            }
            HStack(spacing: 0) {
                iconButton("chevron.left", "Move page \(i + 1) earlier", disabled: i == 0) { change { PDFTools.move(doc, from: i, to: i - 1) } }
                Text("\(i + 1)").font(.headline).monospacedDigit().frame(maxWidth: .infinity).accessibilityHidden(true)
                iconButton("chevron.right", "Move page \(i + 1) later", disabled: i == doc.pageCount - 1) { change { PDFTools.move(doc, from: i, to: i + 1) } }
            }
            HStack(spacing: 8) {
                iconButton("rotate.right", "Rotate page \(i + 1)", filled: true) { change { PDFTools.rotate(doc, page: i) } }
                iconButton("trash", "Delete page \(i + 1)", disabled: doc.pageCount < 2, filled: true, tint: .red) { deleting = i }
            }
        }
        .frame(maxWidth: .infinity)
        .kitCard(padding: 10)
    }

    private func iconButton(_ icon: String, _ label: String, disabled: Bool = false, filled: Bool = false,
                            tint: Color = Kit.blue, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(minWidth: 44, maxWidth: filled ? .infinity : 44, minHeight: 44)
                .background(filled ? tint.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .opacity(disabled ? 0.3 : 1)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

struct SignaturePad: View {
    let onDone: ([[CGPoint]], CGSize) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var strokes: [[CGPoint]] = []
    @State private var current: [CGPoint] = []
    @State private var canvasSize: CGSize = .zero

    private let shape = RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous)

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                HStack {
                    Text("Sign with your finger").font(.headline)
                    Spacer(minLength: 8)
                    clearButton
                }
                pad
                Spacer(minLength: 0)
                Button { onDone(strokes, canvasSize); dismiss() } label: { Label("Place", systemImage: "signature") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .disabled(strokes.isEmpty)
                    .accessibilityIdentifier("placeSignatureButton")
            }
            .padding(16)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Signature")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }

    private var clearButton: some View {
        Button { strokes = [] } label: { KitCircleIcon(systemName: "arrow.counterclockwise") }
            .buttonStyle(.plain)
            .disabled(strokes.isEmpty)
            .opacity(strokes.isEmpty ? 0.4 : 1)
            .accessibilityLabel("Clear")
    }

    /// Stays white in Dark Mode: it stands for the paper, and the ink is dark.
    private var pad: some View {
        GeometryReader { geo in
            Canvas { ctx, _ in
                let ink = GraphicsContext.Shading.color(Color(red: 0.05, green: 0.1, blue: 0.35))
                for stroke in strokes + [current] {
                    if stroke.count == 1, let dot = stroke.first {
                        ctx.fill(Path(ellipseIn: CGRect(x: dot.x - 2, y: dot.y - 2, width: 4, height: 4)), with: ink)
                        continue
                    }
                    var p = Path()
                    p.addLines(stroke)
                    ctx.stroke(p, with: ink, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            .background(Color.white)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Kit.blue.opacity(0.35)).frame(height: 1.5).padding(.horizontal, 24).padding(.bottom, 44)
            }
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { current.append($0.location) }
                .onEnded { _ in strokes.append(current); current = [] })
            .onAppear { canvasSize = geo.size }
            .onChange(of: geo.size) { _, s in canvasSize = s }
            .accessibilityIdentifier("signatureCanvas")
        }
        .frame(height: 220)
        .clipShape(shape)
        .overlay(shape.stroke(Kit.blue.opacity(0.25), lineWidth: 1.5))
    }
}

struct OCRView: View {
    let doc: PDFDocument
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var done = false
    @State private var found = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Kit.page.ignoresSafeArea())
                .navigationTitle("Extracted Text")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                }
                .task {
                    text = await PDFTools.recognizeText(doc)
                    found = !text.isEmpty
                    done = true
                }
        }
    }

    @ViewBuilder private var content: some View {
        if !done {
            reading
        } else if !found {
            KitEmpty(systemName: "text.magnifyingglass", title: "No text found", message: "Try a sharper or brighter scan.")
        } else {
            result
        }
    }

    private var reading: some View {
        VStack(spacing: 22) {
            Image(systemName: "text.alignleft")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .frame(width: 130, height: 130)
                .overlay(ScanCorners().stroke(Kit.blue, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round)))
                .accessibilityHidden(true)
            ProgressView("Reading text…").tint(Kit.blue)
        }
    }

    private var result: some View {
        VStack(spacing: 14) {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier("ocrText")
                .padding(10)
                .background(Kit.card, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
                .shadow(color: .black.opacity(0.05), radius: 8, y: 3)
            Button { copy() } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .disabled(text.isEmpty)
            .accessibilityIdentifier("copyTextButton")
        }
        .padding(16)
    }

    private func copy() {
        UIPasteboard.general.string = text
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copied = false }
    }
}

struct CompressView: View {
    let doc: PDFDocument
    let originalBytes: Int64
    let onSave: (Data) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var quality: PDFTools.Quality = .medium
    @State private var result: Data?
    @State private var working = false

    private var resultBytes: Int64? { result.map { Int64($0.count) } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    sizes
                    KitSectionTitle("Quality").padding(.top, 6)
                    HStack(spacing: 10) {
                        ForEach(PDFTools.Quality.allCases) { q in qualityButton(q) }
                    }
                    Text("Pages are re-saved as images. Best for scans; text in the copy can't be selected.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(16)
            }
            .background(Kit.page.ignoresSafeArea())
            .safeAreaInset(edge: .bottom, spacing: 0) { actionBar }
            .overlay { if working { ProgressView() } }
            .navigationTitle("Compress PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }

    /// Two bars drawn to scale: the file now, and the compressed copy once it exists.
    private var sizes: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 7) {
                sizeRow("Original", Bytes.string(originalBytes))
                SizeBar(fraction: 1, style: AnyShapeStyle(Kit.blue.opacity(0.25)))
            }
            if let bytes = resultBytes {
                VStack(alignment: .leading, spacing: 7) {
                    sizeRow("Compressed", Bytes.string(bytes)).accessibilityIdentifier("compressedSize")
                    SizeBar(fraction: SizeSaving.fraction(original: originalBytes, compressed: bytes), style: AnyShapeStyle(Kit.gradient))
                }
                if let percent = SizeSaving.percent(original: originalBytes, compressed: bytes) {
                    Text("\(percent)% smaller").font(.title3.bold()).foregroundStyle(Kit.blue)
                }
            }
        }
        .kitCard(padding: 18)
    }

    private func sizeRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).fontWeight(.semibold).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private func qualityButton(_ q: PDFTools.Quality) -> some View {
        let selected = quality == q
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { quality = q } label: {
            VStack(spacing: 8) {
                Image(systemName: icon(q)).font(.system(size: 20, weight: .semibold)).foregroundStyle(Kit.blue)
                Text(q.rawValue).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(selected ? Kit.tint : Kit.card, in: shape)
            .overlay(shape.stroke(selected ? Kit.blue : Kit.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel(q.rawValue)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("quality-\(q.rawValue)")
    }

    private func icon(_ q: PDFTools.Quality) -> String {
        switch q {
        case .high: return "sparkles"
        case .medium: return "circle.lefthalf.filled"
        case .small: return "arrow.down.right.and.arrow.up.left"
        }
    }

    private var actionBar: some View {
        Button(result == nil ? "Compress" : "Save compressed copy") {
            if let result { onSave(result); dismiss() } else { run() }
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(working)
        .accessibilityIdentifier("compressAction")
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Kit.page)
        .onChange(of: quality) { _, _ in result = nil }
    }

    private func run() {
        working = true
        let q = quality
        // Works on its own copy, away from the screen's one, so the app stays usable meanwhile.
        let copy = doc.dataRepresentation().flatMap { PDFDocument(data: $0) } ?? doc
        Task {
            let data = await Task.detached(priority: .userInitiated) { PDFTools.compressed(copy, quality: q) }.value
            result = data
            working = false
        }
    }
}

private struct SizeBar: View {
    let fraction: Double
    let style: AnyShapeStyle

    var body: some View {
        GeometryReader { geo in
            Capsule().fill(style).frame(width: max(12, geo.size.width * CGFloat(fraction)))
        }
        .frame(height: 12)
        .accessibilityHidden(true)
    }
}

/// Numbers for the compress screen. Pure, tested.
enum SizeSaving {
    /// Compressed size relative to the original, 0...1.
    static func fraction(original: Int64, compressed: Int64) -> Double {
        guard original > 0 else { return 1 }
        return min(max(Double(compressed) / Double(original), 0), 1)
    }

    /// Whole percent saved, or nil when the copy isn't smaller.
    static func percent(original: Int64, compressed: Int64) -> Int? {
        guard original > 0, compressed < original else { return nil }
        let saved = Int((1 - fraction(original: original, compressed: compressed)) * 100)
        return saved > 0 ? saved : nil
    }
}
