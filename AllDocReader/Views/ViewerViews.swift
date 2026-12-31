import PDFKit
import SwiftUI
import UIKit

/// One entry point for an opened file: the view model's state picks the viewer.
@MainActor
struct LiveDocView: View {
    @ObservedObject var vm: DocumentViewModel

    var body: some View {
        switch vm.state {
        case .readyContent(let doc, let content):
            DocxViewerView(doc: doc, content: content)
        case .readyWorkbook(let doc, let workbook):
            XlsxViewerView(doc: doc, workbook: workbook)
        case .readySlides(let doc, let slides):
            PptxViewerView(doc: doc, slides: slides.slides)
        case .loading, .error:
            OpeningView(vm: vm)
        case .idle, .ready:
            PdfViewerView(vm: vm)
        }
    }
}

/// While a file is read, and when it cannot be: its own name and colour, not the red bar and the tools of a PDF.
@MainActor
struct OpeningView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: DocumentViewModel

    private var name: String { vm.currentURL?.lastPathComponent ?? "" }

    private var color: Color {
        switch DocFormat.fromName(name) {
        case .pdf: return Pal.pdfRed
        case .xlsx: return Pal.xlsxGreen
        case .pptx: return Pal.pptxOrange
        case .docx, .txt, .unknown: return Pal.docxBlue
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: name, color: color, titleSize: 15, onBack: { app.home() }, actions: { EmptyView() })
            message
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Pal.surfaceGray)
        }
        .background(Pal.surfaceGray)
    }

    @ViewBuilder private var message: some View {
        if case .error(let words) = vm.state {
            Text(words)
                .foregroundStyle(Pal.textSecondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .accessibilityIdentifier("docError")
        } else {
            ProgressView().tint(color).accessibilityIdentifier("docLoading")
        }
    }
}

// MARK: PDF

/// Lets SwiftUI reach the PDF view to jump to a page, and holds which page counts as the current one.
final class PDFProxy {
    weak var view: PDFView?
    /// The page the user chose with the slider or a search hit. While it is set, it is the current page and
    /// the PDF view's own page reports are not used: the view cannot put the top of the last pages at the top
    /// of the screen and then reports the page above, at once or later when it lays its pages out again.
    /// It is cleared when the user moves the pages with a finger; from then on the view's reports count.
    var chosenPage: Int?
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let proxy: PDFProxy
    let onPageChange: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(proxy: proxy, onPageChange: onPageChange) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.pageShadowsEnabled = true
        view.backgroundColor = UIColor(Pal.surfaceGray)
        view.document = document
        proxy.view = view
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.pageChanged(_:)),
                                               name: .PDFViewPageChanged, object: view)
        // Our own recognisers only watch: they run next to the PDF view's and take no touches away.
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.userMoved(_:)))
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.userMoved(_:)))
        pinch.cancelsTouchesInView = false
        pinch.delegate = context.coordinator
        view.addGestureRecognizer(pinch)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPageChange = onPageChange
        if view.document !== document {
            proxy.chosenPage = nil
            view.document = document
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let proxy: PDFProxy
        var onPageChange: (Int) -> Void

        init(proxy: PDFProxy, onPageChange: @escaping (Int) -> Void) {
            self.proxy = proxy
            self.onPageChange = onPageChange
        }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let page = view.currentPage, let document = view.document else { return }
            let index = document.index(for: page)
            // After the current update of the views, not during it.
            Task { @MainActor in
                if self.proxy.chosenPage != nil { return }
                self.onPageChange(index)
            }
        }

        /// The user scrolls or zooms the pages: the chosen page no longer holds.
        @objc func userMoved(_ recognizer: UIGestureRecognizer) {
            if recognizer.state == .began { proxy.chosenPage = nil }
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}

/// The PDF viewer: pages, page slider, text search, bookmarks, sign and share.
@MainActor
struct PdfViewerView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: DocumentViewModel

    @State private var currentPage = 0
    @State private var searchOpen = false
    @State private var query = ""
    @State private var proxy = PDFProxy()
    /// A page the slider points at and that is not shown yet. It is shown when the finger lifts, or a moment
    /// after the last change when there is no finger (VoiceOver's increment and decrement).
    @State private var sliderValue: Double?
    @State private var sliderJump: Task<Void, Never>?
    @State private var sliderHeld = false

    private var doc: OpenedDoc? {
        if case .ready(let doc) = vm.state { return doc }
        return nil
    }

    private var pageCount: Int { doc?.pageCount ?? 0 }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: doc?.displayName ?? "PDF", color: Pal.pdfRed, titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "magnifyingglass", label: "Search", id: "pdfSearchButton") {
                    searchOpen.toggle()
                    if !searchOpen { vm.clearSearch() }
                }
                BarIcon(symbol: vm.bookmarks.contains(currentPage) ? "bookmark.fill" : "bookmark", label: "Bookmark page",
                        id: "pdfBookmarkButton") { vm.toggleBookmark(currentPage) }
                BarIcon(symbol: "signature", label: "Sign", id: "pdfSignButton") {
                    if let doc { app.signPdf(url: doc.url, page: currentPage) }
                }
                BarIcon(symbol: "square.and.arrow.up", label: "Share", id: "pdfShareButton") {
                    // For an old Office file this is the PDF the app made of it.
                    if let doc { app.openExport(doc.url, name: doc.url.lastPathComponent, format: .pdf) }
                }
            })
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Pal.surfaceGray)
                .overlay(alignment: .top) { if searchOpen { searchPanel } }
            if pageCount > 1 { pageBar }
        }
        .background(Pal.surfaceGray)
    }

    @ViewBuilder private var content: some View {
        switch vm.state {
        case .ready:
            if let document = vm.pdfDocument {
                PDFKitView(document: document, proxy: proxy) { index in pageShown(index) }
                    .accessibilityIdentifier("pdfPages")
                    .overlay(alignment: .topTrailing) { bookmarkMark }
            } else {
                Text("No document open").foregroundStyle(Pal.textHint)
            }
        case .idle, .loading, .error, .readyContent, .readyWorkbook, .readySlides:
            Text("No document open").foregroundStyle(Pal.textHint)
        }
    }

    @ViewBuilder private var bookmarkMark: some View {
        if vm.bookmarks.contains(currentPage) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 22))
                .foregroundStyle(Pal.pdfRed)
                .padding(12)
                .accessibilityLabel("Bookmarked")
                .accessibilityIdentifier("pdfBookmarked")
        }
    }

    private var pageBar: some View {
        HStack(spacing: 8) {
            Text("\(Int(sliderValue ?? Double(currentPage)) + 1) / \(pageCount)")
                .font(.system(size: 12))
                .foregroundStyle(Pal.textSecondary)
                .frame(width: 64, alignment: .leading)
                .accessibilityIdentifier("pdfPageLabel")
            Slider(value: pageBinding, in: 0...Double(max(pageCount - 1, 1)), step: 1) { moving in
                sliderHeld = moving
                if !moving { showSliderPage() }
            }
                .tint(Pal.pdfRed)
                .accessibilityIdentifier("pdfPageSlider")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }

    private var pageBinding: Binding<Double> {
        // While the finger moves the slider only the page number follows; the page is shown when the finger
        // lifts. Jumping on every step kept the screen busy during the drag, and the drag then stopped short.
        Binding(get: { sliderValue ?? Double(currentPage) }, set: { value in
            sliderValue = value
            // Not only when the finger lifts: a change can come with no finger at all, and the end of a
            // drag is not always reported. A short wait keeps a moving finger from jumping on every step.
            // While a finger holds the slider the wait is long: a jump in the middle of a drag makes the
            // big PDF work while the finger is still moving.
            let wait: UInt64 = sliderHeld ? 1_000_000_000 : 150_000_000
            sliderJump?.cancel()
            sliderJump = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: wait) } catch { return }
                sliderHeld = false
                showSliderPage()
            }
        })
    }

    /// Shows the page the slider points at.
    private func showSliderPage() {
        sliderJump?.cancel()
        sliderJump = nil
        if let value = sliderValue { go(to: Int(value)) }
    }

    private func go(to index: Int) {
        guard let document = vm.pdfDocument else { return }
        let clamped: Int = min(max(index, 0), max(document.pageCount - 1, 0))
        if let page = document.page(at: clamped) {
            // The chosen page is the current page until the user scrolls (see PDFProxy.chosenPage).
            // A page the slider still pointed at no longer counts: this jump is the newer wish.
            sliderJump?.cancel()
            sliderJump = nil
            sliderValue = nil
            proxy.chosenPage = clamped
            proxy.view?.go(to: page)
            currentPage = clamped
        }
    }

    /// The PDF view shows another page after the user scrolled.
    private func pageShown(_ index: Int) {
        if proxy.chosenPage != nil { return }
        currentPage = index
    }

    private var searchPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                OutlinedField(placeholder: "Search in PDF", text: $query, symbol: "magnifyingglass", accent: Pal.pdfRed,
                              id: "pdfSearchField") { vm.searchPdf(query) }
                BarIcon(symbol: "arrow.forward", label: "Find", id: "pdfSearchGo", tint: Pal.textPrimary) { vm.searchPdf(query) }
                BarIcon(symbol: "xmark", label: "Close", id: "pdfSearchClose", tint: Pal.textPrimary) {
                    searchOpen = false
                    vm.clearSearch()
                }
            }
            searchStatus.padding(.top, 4).padding(.leading, 4)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(vm.searchResults) { hit in
                        hitRow(hit)
                    }
                }
            }
            .frame(maxHeight: vm.searchResults.isEmpty ? 0 : 240)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Pal.surfaceWhite).shadow(color: Color.black.opacity(0.2), radius: 6, x: 0, y: 2))
        .padding(10)
    }

    @ViewBuilder private var searchStatus: some View {
        if vm.searching {
            HStack(spacing: 8) {
                ProgressView().tint(Pal.pdfRed)
                Text("Searching… (first search builds the text index)").font(.system(size: 11)).foregroundStyle(Pal.textHint)
            }
        } else {
            Text(PdfViewerView.statusText(vm.searchResults))
                .font(.system(size: 11))
                .foregroundStyle(Pal.textHint)
                .accessibilityIdentifier("pdfSearchStatus")
        }
    }

    static func statusText(_ results: [SearchHit]) -> String {
        if results.isEmpty { return "No matches yet — type a word and tap →" }
        var total = 0
        for hit in results { total += hit.count }
        return "\(total) match(es) on \(results.count) page(s)"
    }

    private func hitRow(_ hit: SearchHit) -> some View {
        Button {
            go(to: hit.page)
            searchOpen = false
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Page \(hit.page + 1)").font(.system(size: 12, weight: .medium)).foregroundStyle(Pal.pdfRed)
                Text(hit.snippet).font(.system(size: 12)).foregroundStyle(Pal.textSecondary).lineLimit(2)
                Rectangle().fill(Pal.borderGray).frame(height: 1).padding(.top, 6)
            }
            .padding(.top, 8)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pdfHit-\(hit.page + 1)")
    }
}

// MARK: Word and text

/// Shows a Word or text file as reflowing native text: headings, paragraphs, list items and tables.
@MainActor
struct DocxViewerView: View {
    @EnvironmentObject private var app: AppModel
    let doc: OpenedDoc
    let content: DocumentContent

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: doc.displayName, titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "square.and.arrow.up", label: "Share", id: "docxShareButton") {
                    app.openExport(doc.url, name: doc.displayName, format: doc.format)
                }
                if doc.format == .docx {
                    BarIcon(symbol: "pencil", label: "Edit", id: "docxEditButton") { app.editDocx(doc.url) }
                }
            })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(content.blocks.enumerated()), id: \.offset) { index, block in
                        DocBlockView(block: block, index: index)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .screenBackground()
            .accessibilityIdentifier("docxContent")
        }
        .background(Pal.surfaceWhite)
    }
}

@MainActor
struct DocBlockView: View {
    let block: DocBlock
    let index: Int

    var body: some View {
        switch block {
        case .paragraph(let text, let level, let bold, let italic):
            paragraph(text, level: level, bold: bold, italic: italic)
        case .listItem(let text, _):
            HStack(alignment: .top, spacing: 0) {
                Text("•  ").font(.system(size: 15)).foregroundStyle(Pal.textPrimary)
                Text(text).font(.system(size: 15)).foregroundStyle(Pal.textPrimary).lineSpacing(3)
            }
        case .table(let rows):
            table(rows)
        case .picture(let picture):
            DocxPictureView(picture: picture, id: "docxPicture-\(index)")
        }
    }

    private func paragraph(_ text: String, level: Int, bold: Bool, italic: Bool) -> some View {
        let heading = level >= 1 && level <= 4
        let size: CGFloat = level == 1 ? 24 : (level == 2 ? 20 : (level == 3 ? 17 : 15))
        var font = Font.system(size: size, weight: heading || bold ? .bold : .regular)
        if italic { font = font.italic() }
        return Text(text)
            .font(font)
            .foregroundStyle(heading ? Pal.docxBlue : Pal.textPrimary)
            .lineSpacing(size * 0.25)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }

    private func table(_ rows: [[String]]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                        Text(cell)
                            .font(.system(size: 13, weight: index == 0 ? .medium : .regular))
                            .foregroundStyle(Pal.textPrimary)
                            .padding(8)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .border(Pal.borderGray, width: 0.5)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .background(index == 0 ? Pal.fillBlue : Pal.surfaceWhite)
            }
        }
        .border(Pal.borderGray, width: 0.5)
    }
}
