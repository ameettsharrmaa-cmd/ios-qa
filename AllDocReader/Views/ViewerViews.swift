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
        case .idle, .loading, .ready, .error:
            PdfViewerView(vm: vm)
        }
    }
}

// MARK: PDF

/// Lets SwiftUI reach the PDF view to jump to a page.
final class PDFProxy {
    weak var view: PDFView?
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let proxy: PDFProxy
    let onPageChange: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPageChange: onPageChange) }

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
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        context.coordinator.onPageChange = onPageChange
        if view.document !== document { view.document = document }
    }

    final class Coordinator: NSObject {
        var onPageChange: (Int) -> Void
        init(onPageChange: @escaping (Int) -> Void) { self.onPageChange = onPageChange }

        @objc func pageChanged(_ note: Notification) {
            guard let view = note.object as? PDFView, let page = view.currentPage, let document = view.document else { return }
            let index = document.index(for: page)
            DispatchQueue.main.async { self.onPageChange(index) }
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
                    if let doc { app.share(doc.url) }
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
        case .loading:
            ProgressView().tint(Pal.pdfRed).accessibilityIdentifier("docLoading")
        case .error(let message):
            Text(message)
                .foregroundStyle(Pal.textSecondary)
                .multilineTextAlignment(.center)
                .padding(24)
                .accessibilityIdentifier("docError")
        case .ready:
            if let document = vm.pdfDocument {
                PDFKitView(document: document, proxy: proxy) { index in currentPage = index }
                    .overlay(alignment: .topTrailing) { bookmarkMark }
                    .accessibilityIdentifier("pdfPages")
            } else {
                Text("No document open").foregroundStyle(Pal.textHint)
            }
        case .idle, .readyContent, .readyWorkbook, .readySlides:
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
            Text("\(currentPage + 1) / \(pageCount)")
                .font(.system(size: 12))
                .foregroundStyle(Pal.textSecondary)
                .frame(width: 64, alignment: .leading)
                .accessibilityIdentifier("pdfPageLabel")
            Slider(value: pageBinding, in: 0...Double(max(pageCount - 1, 1)), step: 1)
                .tint(Pal.pdfRed)
                .accessibilityIdentifier("pdfPageSlider")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }

    private var pageBinding: Binding<Double> {
        Binding(get: { Double(currentPage) }, set: { value in go(to: Int(value)) })
    }

    private func go(to index: Int) {
        guard let document = vm.pdfDocument else { return }
        let clamped: Int = min(max(index, 0), max(document.pageCount - 1, 0))
        if let page = document.page(at: clamped) {
            proxy.view?.go(to: page)
            currentPage = clamped
        }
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
        .accessibilityIdentifier("pdfSearchPanel")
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
                if doc.format == .docx {
                    BarIcon(symbol: "pencil", label: "Edit", id: "docxEditButton") { app.editDocx(doc.url) }
                }
            })
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(content.blocks.enumerated()), id: \.offset) { _, block in
                        DocBlockView(block: block)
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
