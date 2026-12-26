import SwiftUI
import PDFKit
import Combine

/// Gives the screen access to the PDF view for zoom and page jumps.
final class PDFViewProxy {
    weak var view: PDFView?
}

/// `PDFViewerScreen.kt`: the pages of a PDF, with zoom buttons above and page buttons below.
@MainActor
struct PDFViewerView: View {
    let documentId: String

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore

    @State private var document: DocItem?
    @State private var pdf: PDFDocument?
    @State private var isLoading = true
    @State private var pageIndex = 0
    @State private var totalPages = 1
    @State private var proxy = PDFViewProxy()
    @State private var isLocked = false

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content
            bottomBar
        }
        .screenFrame()
        .task { load() }
        .onReceive(NotificationCenter.default.publisher(for: .PDFDocumentDidUnlock)) { _ in unlocked() }
    }

    private var topBar: some View {
        TopBar(title: document?.fileName ?? "PDF Viewer", onBack: { router.pop() }) {
            BarIconButton(symbol: "plus.magnifyingglass", label: "Zoom In", id: "pdfZoomIn") { zoom(by: 0.25) }
            BarIconButton(symbol: "minus.magnifyingglass", label: "Zoom Out", id: "pdfZoomOut") { zoom(by: -0.25) }
        }
    }

    @ViewBuilder
    private var content: some View {
        if isLoading {
            Spinner().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let pdf {
            VStack(spacing: 0) {
                if isLocked {
                    Text("This PDF is password protected")
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Palette.onErrorContainer)
                        .frame(maxWidth: .infinity)
                        .padding(12)
                        .background(Palette.errorContainer)
                        .accessibilityIdentifier("pdfLocked")
                }
                PDFKitView(document: pdf, proxy: proxy) { index in
                    pageIndex = index
                }
                .accessibilityIdentifier("pdfView")
            }
        } else {
            Color.white.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var bottomBar: some View {
        HStack {
            BarIconButton(symbol: "chevron.left", label: "Previous", id: "pdfPrevPage") {
                if pageIndex > 0 { go(to: pageIndex - 1) }
            }
            Spacer()
            Text("Page \(pageIndex + 1) of \(totalPages)")
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("pdfPageLabel")
            Spacer()
            BarIconButton(symbol: "chevron.right", label: "Next", id: "pdfNextPage") {
                if pageIndex < totalPages - 1 { go(to: pageIndex + 1) }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 64)
        .background(Palette.surfaceVariant)
    }

    private func load() {
        guard document == nil else { return }
        if let opened = store.openDocument(documentId) {
            document = opened
            let url = store.url(for: opened)
            if FileManager.default.fileExists(atPath: url.path), let loaded = PDFDocument(url: url) {
                pdf = loaded
                // A locked file reports no pages until its password is typed into the PDF view.
                isLocked = loaded.isLocked
                if loaded.pageCount > 0 { totalPages = loaded.pageCount }
            }
        }
        isLoading = false
    }

    /// The password was typed into the PDF view: the pages are there now.
    private func unlocked() {
        guard let pdf, !pdf.isLocked else { return }
        isLocked = false
        if pdf.pageCount > 0 { totalPages = pdf.pageCount }
    }

    private func go(to index: Int) {
        guard let pdf, let page = pdf.page(at: index) else { return }
        pageIndex = index
        proxy.view?.go(to: page)
    }

    /// One step is a quarter of the size that fits the width; never smaller than half of it.
    private func zoom(by step: CGFloat) {
        guard let view = proxy.view else { return }
        let fit: CGFloat = view.scaleFactorForSizeToFit > 0 ? view.scaleFactorForSizeToFit : 1
        let wanted: CGFloat = view.scaleFactor + step * fit
        view.autoScales = false
        view.scaleFactor = min(max(wanted, fit * 0.5), fit * 8)
    }
}

struct PDFKitView: UIViewRepresentable {
    let document: PDFDocument
    let proxy: PDFViewProxy
    let onPageChange: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPageChange: onPageChange) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.displayDirection = .vertical
        view.backgroundColor = UIColor(white: 0.93, alpha: 1)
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
