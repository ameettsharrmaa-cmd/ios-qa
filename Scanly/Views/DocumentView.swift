import SwiftUI
import PDFKit

struct DocumentView: View {
    let url: URL
    @EnvironmentObject var store: DocumentStore
    @EnvironmentObject var pro: ProStore

    @State private var doc: PDFDocument?
    @State private var loaded = false
    @State private var currentPage = 0
    @State private var jump: PageJump?
    @State private var version = 0
    @State private var sheet: Sheet?
    @State private var showPaywall = false
    @State private var textToAdd = ""
    @State private var askText = false
    @State private var exportFile: ExportFile?
    @State private var toast: String?
    /// The last text or signature added, for Undo.
    @State private var lastAdded: PDFAnnotation?
    /// Set when saving failed: runs the same save again.
    @State private var retry: (() -> Void)?

    enum Sheet: String, Identifiable { case pages, sign, ocr, compress; var id: String { rawValue } }

    var body: some View {
        // The stack is always there, so onAppear runs before the document has loaded.
        ZStack { content }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle(url.deletingPathExtension().lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if lastAdded != nil {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { undoLast() } label: { Image(systemName: "arrow.uturn.backward") }
                            .accessibilityLabel("Undo")
                            .accessibilityIdentifier("undoButton")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { share() } label: { Image(systemName: "square.and.arrow.up") }
                        .disabled(doc == nil)
                        .accessibilityLabel("Share")
                        .accessibilityIdentifier("shareButton")
                }
            }
            .overlay(alignment: .top) { toastView }
            .onAppear {
                // A locked file opens as well, but with blank pages: show the message instead.
                if doc == nil, let opened = PDFDocument(url: url), !opened.isLocked { doc = opened }
                loaded = true
            }
            .sheet(item: $sheet) { s in sheetContent(s) }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(item: $exportFile) { f in ShareSheet(items: [f.url]) }
            .alert("Add text", isPresented: $askText) {
                TextField("Text", text: $textToAdd)
                Button("Add") { addText() }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Placed in the middle of the current page.") }
            .alert("Couldn't save", isPresented: Binding(get: { retry != nil }, set: { if !$0 { retry = nil } })) {
                Button("Try Again") {
                    let run = retry
                    // Let this alert close first, or the next one wouldn't show.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { run?() }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Your iPhone may be out of space. Free some up, then try again.") }
    }

    @ViewBuilder private var content: some View {
        if let doc {
            VStack(spacing: 0) {
                PDFKitView(document: doc, currentPage: $currentPage, version: version, jump: jump)
                    .accessibilityIdentifier("pdfView")
                    .overlay(alignment: .bottom) { pageIndicator(doc.pageCount) }
                tray(doc)
            }
        } else if loaded {
            KitEmpty(systemName: "exclamationmark.triangle", title: "Can't open this PDF",
                     message: "The file may be damaged or locked with a password.")
        }
    }

    @ViewBuilder private func sheetContent(_ s: Sheet) -> some View {
        if let doc {
            switch s {
            case .pages: PagesView(doc: doc) { write("Pages updated") }
            case .sign: SignaturePad { strokes, canvas in placeSignature(strokes, canvas) }
            case .ocr: OCRView(doc: doc)
            case .compress: CompressView(doc: doc, originalBytes: fileSize) { data in saveCompressed(data) }
            }
        }
    }

    private func pageIndicator(_ count: Int) -> some View {
        Text("Page \(currentPage + 1) of \(count)")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color.black.opacity(0.55), in: Capsule())
            .padding(.bottom, 10)
            .allowsHitTesting(false)
            .accessibilityIdentifier("pageIndicator")
    }

    @ViewBuilder private var toastView: some View {
        if let toast {
            Text(toast)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 11)
                .background(Kit.blue, in: Capsule())
                .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                .padding(.top, 10)
                .transition(.move(edge: .top).combined(with: .opacity))
                .accessibilityIdentifier("toast")
        }
    }

    // MARK: Tray

    /// Rounded tray under the page: page strip (when there is more than one page) and the tools.
    private func tray(_ doc: PDFDocument) -> some View {
        VStack(spacing: 12) {
            if doc.pageCount > 1 {
                PageStrip(doc: doc, current: currentPage, version: version) { i in
                    currentPage = i
                    jump = PageJump(page: i)
                }
            }
            tools
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.08), radius: 10, y: -3)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private var tools: some View {
        HStack(alignment: .top, spacing: 4) {
            tool("Pages", "square.grid.2x2", id: "pagesTool") { sheet = .pages }
            tool("Text", "textformat", id: "textTool") { textToAdd = ""; askText = true }
            tool("Sign", "signature", id: "signTool", pro: true) { sheet = .sign }
            tool("OCR", "text.viewfinder", id: "ocrTool", pro: true) { sheet = .ocr }
            tool("Compress", "arrow.down.right.and.arrow.up.left", id: "compressTool", pro: true) { sheet = .compress }
        }
        .padding(.horizontal, 10)
    }

    private func tool(_ title: String, _ icon: String, id: String, pro needsPro: Bool = false, _ run: @escaping () -> Void) -> some View {
        let locked = needsPro && !pro.isPro
        return Button {
            if locked { showPaywall = true } else { run() }
        } label: {
            VStack(spacing: 6) {
                KitIconBox(systemName: icon, solid: false, size: 48)
                    .overlay(alignment: .topTrailing) { if locked { lockBadge } }
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(locked ? "Pro" : "")
        .accessibilityIdentifier(id)
    }

    private var lockBadge: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(Color.white)
            .frame(width: 19, height: 19)
            .background(Kit.blue, in: Circle())
            .overlay(Circle().stroke(Kit.card, lineWidth: 2))
            .offset(x: 5, y: -5)
    }

    // MARK: Actions

    private var fileSize: Int64 {
        Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
    }

    /// Shows the edit and writes it to the file; false when it couldn't be written.
    private func write(_ message: String) -> Bool {
        guard let doc else { return false }
        version += 1
        currentPage = min(currentPage, max(doc.pageCount - 1, 0)) // the last page may have been deleted
        if let page = lastAdded?.page, doc.index(for: page) == NSNotFound { lastAdded = nil }
        guard let data = doc.dataRepresentation(), store.overwrite(url, with: data) else { return false }
        flash(message)
        return true
    }

    private func save(_ message: String) {
        if !write(message) { saveFailed { save(message) } }
    }

    private func saveCompressed(_ data: Data) {
        if store.save(data, name: url.deletingPathExtension().lastPathComponent + " (compressed)") != nil {
            flash("Compressed copy saved")
        } else {
            saveFailed { saveCompressed(data) }
        }
    }

    private func saveFailed(_ again: @escaping () -> Void) {
        // The sheet or alert that started the save may still be closing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { retry = again }
    }

    private func flash(_ message: String) {
        withAnimation { toast = message }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { withAnimation { toast = nil } }
    }

    private func addText() {
        guard let doc, let page = doc.page(at: currentPage), !textToAdd.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        lastAdded = PDFTools.addText(textToAdd, to: page, at: PDFTools.textRect(for: textToAdd, in: PDFTools.shownBox(of: page)))
        save("Text added")
    }

    private func placeSignature(_ strokes: [[CGPoint]], _ canvas: CGSize) {
        guard let doc, let page = doc.page(at: currentPage) else { return }
        let b = PDFTools.shownBox(of: page)
        let rect = CGRect(x: b.maxX - b.width * 0.42 - 24, y: b.minY + 40, width: b.width * 0.42, height: b.width * 0.16)
        lastAdded = PDFTools.addSignature(strokes: strokes, canvas: canvas, to: page, in: rect)
        save("Signature added")
    }

    private func undoLast() {
        guard let added = lastAdded else { return }
        lastAdded = nil
        added.page?.removeAnnotation(added)
        save("Removed")
    }

    private func share() {
        guard let doc else { return }
        let out = pro.isPro ? doc : PDFTools.watermarked(doc)
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(url.lastPathComponent)
        guard let data = out.dataRepresentation(), (try? data.write(to: tmp)) != nil else {
            saveFailed { share() }
            return
        }
        exportFile = ExportFile(url: tmp)
    }
}

/// A request to scroll the viewer to a page. Every tap makes a new one.
struct PageJump {
    let page: Int
    let id = UUID()
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    @Binding var currentPage: Int
    var version: Int
    var jump: PageJump?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> PDFView {
        let v = PDFView()
        v.document = document
        v.autoScales = true
        v.displayMode = .singlePageContinuous
        v.displayDirection = .vertical
        v.backgroundColor = UIColor(Kit.page)
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: v)
        return v
    }

    func updateUIView(_ v: PDFView, context: Context) {
        context.coordinator.parent = self
        if context.coordinator.lastVersion != version {
            context.coordinator.lastVersion = version
            let page = v.currentPage
            v.document = nil
            v.document = document
            if let page, document.index(for: page) != NSNotFound { v.go(to: page) }
        }
        if let jump, context.coordinator.lastJump != jump.id {
            context.coordinator.lastJump = jump.id
            if let page = document.page(at: jump.page) { v.go(to: page) }
        }
    }

    final class Coordinator: NSObject {
        var parent: PDFKitView
        var lastVersion = 0
        var lastJump: UUID?
        init(_ parent: PDFKitView) { self.parent = parent }
        @objc func pageChanged(_ n: Notification) {
            guard let v = n.object as? PDFView, let page = v.currentPage, let doc = v.document else { return }
            let i = doc.index(for: page)
            guard i != NSNotFound else { return } // the page was just deleted
            DispatchQueue.main.async { self.parent.currentPage = i }
        }
    }
}

/// Film strip of page thumbnails; tapping one scrolls the viewer to it.
struct PageStrip: View {
    let doc: PDFDocument
    let current: Int
    let version: Int
    let select: (Int) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 6) {
                    ForEach(0..<doc.pageCount, id: \.self) { i in
                        Button { select(i) } label: { StripThumb(doc: doc, index: i, version: version, selected: i == current) }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Go to page \(i + 1)")
                            .accessibilityAddTraits(i == current ? [.isSelected] : [])
                            .accessibilityIdentifier("strip-\(i + 1)")
                    }
                }
                .padding(.horizontal, 16)
            }
            .frame(height: 64)
            .onChange(of: current) { _, i in
                withAnimation { proxy.scrollTo(i, anchor: .center) }
            }
        }
    }
}

private struct StripThumb: View {
    let doc: PDFDocument
    let index: Int
    let version: Int
    let selected: Bool
    @State private var image: UIImage?

    private let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        Kit.tint
            .overlay {
                if let image { Image(uiImage: image).resizable().scaledToFit() }
            }
            .frame(width: 44, height: 57)
            .clipShape(shape)
            .overlay(shape.stroke(selected ? Kit.blue : Kit.line, lineWidth: selected ? 3 : 1))
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .task(id: version) {
                image = doc.page(at: index)?.thumbnail(of: CGSize(width: 120, height: 156), for: .mediaBox)
            }
    }
}
