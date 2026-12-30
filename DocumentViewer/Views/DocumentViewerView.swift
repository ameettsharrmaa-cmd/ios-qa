import SwiftUI

/// What this app itself read from an Office file.
enum RichDocumentContent {
    case word(DocxContent)
    case sheets([SheetGrid])
    case slides(PptxContent)
}

/// `DocumentViewerScreen.kt`, with page and zoom controls. Word and PowerPoint files are shown as they were made,
/// Excel files as a grid, photos as pictures, and everything else as text on a white card.
@MainActor
struct DocumentViewerView: View {
    let documentId: String

    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var store: DocumentStore

    @State private var document: DocItem?
    @State private var loaded: String?
    @State private var rich: RichDocumentContent?
    /// The Word or PowerPoint page, drawn by iOS.
    @State private var office: OfficePage?
    @State private var picture: UIImage?
    @State private var zoom = 100
    @State private var currentPage = 1
    @State private var totalPages = 1
    @State private var shareFile: ShareFile?

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content
            bottomBar
        }
        .screenFrame(background: Color.white)
        .task { await load() }
        .sheet(item: $shareFile) { file in
            ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
        }
    }

    private var topBar: some View {
        TopBar(title: document?.fileName ?? "Document", titleFont: Typo.font(16, .medium),
               background: Color.white, foreground: Palette.ink, onBack: { router.pop() }) {
            if let document {
                if DocumentTextLoader.canEdit(url: store.url(for: document), type: document.fileType) {
                    BarIconButton(symbol: "pencil", label: "Edit", id: "viewerEdit", color: Palette.ink) {
                        router.push(.editor(documentId))
                    }
                }
                BarIconButton(symbol: "square.and.arrow.up", label: "Share", id: "viewerShare", color: Palette.ink) {
                    share(document)
                }
                BarIconButton(symbol: "doc.richtext", label: "Convert", id: "viewerConvert", color: Palette.ink) {
                    router.push(.conversion(documentId))
                }
            }
        }
    }

    private var content: some View {
        ZStack {
            Palette.viewerBackdrop
            contentBody.padding(16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var contentBody: some View {
        if let picture {
            PictureView(image: picture, name: document?.fileName ?? "", zoom: $zoom)
        } else if let office {
            OfficePageView(office: office) { standIn }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .onReceive(office.$page) { currentPage = $0 }
                .onReceive(office.$pages) { totalPages = $0 }
                .onReceive(office.$zoom) { zoom = $0 }
        } else {
            standIn
        }
    }

    /// What this app draws itself.
    @ViewBuilder
    private var standIn: some View {
        if let rich {
            richView(rich)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        } else if let loaded {
            if loaded.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No content to display")
                    .font(Typo.bodyMedium)
                    .foregroundStyle(Palette.mutedText)
                    .accessibilityIdentifier("viewerEmpty")
            } else {
                PageCard(text: DocumentTextLoader.displayText(loaded), zoom: zoom)
            }
        } else {
            Spinner()
        }
    }

    @ViewBuilder
    private func richView(_ content: RichDocumentContent) -> some View {
        switch content {
        case .word(let word):
            DocxViewerView(content: word, scale: CGFloat(zoom) / 100)
        case .sheets(let sheets):
            XlsxViewerView(sheets: sheets, sheet: $currentPage, zoom: $zoom)
        case .slides(let slides):
            PptxViewerView(content: slides, scale: CGFloat(zoom) / 100)
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            BarIconButton(symbol: "chevron.left", label: "Previous page", id: "viewerPrevPage", color: Palette.ink) {
                goToPage(currentPage - 1)
            }
            .disabled(currentPage <= 1)
            Text("\(currentPage) / \(totalPages)")
                .font(Typo.font(13))
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("viewerPageLabel")
            BarIconButton(symbol: "chevron.right", label: "Next page", id: "viewerNextPage", color: Palette.ink) {
                goToPage(currentPage + 1)
            }
            .disabled(currentPage >= totalPages)
            Spacer()
            BarIconButton(symbol: "minus.magnifyingglass", label: "Zoom out", id: "viewerZoomOut", color: Palette.ink) {
                setZoom(max(50, zoom - 25))
            }
            .disabled(zoom <= 50)
            Text("\(zoom)%")
                .font(Typo.font(13))
                .foregroundStyle(Palette.ink)
                .accessibilityIdentifier("viewerZoomLabel")
            BarIconButton(symbol: "plus.magnifyingglass", label: "Zoom in", id: "viewerZoomIn", color: Palette.ink) {
                setZoom(min(zoom + 25, 300))
            }
            .disabled(zoom >= 300)
        }
        .padding(.horizontal, 8)
        .frame(height: 64)
        .background(Color.white)
        .overlay(alignment: .top) {
            Rectangle().fill(Palette.cardBorder).frame(height: 1)
        }
    }

    private func goToPage(_ page: Int) {
        guard page >= 1 && page <= totalPages else { return }
        if let office, office.state != .failed { office.go(to: page) } else { currentPage = page }
    }

    private func setZoom(_ percent: Int) {
        if let office, office.state != .failed { office.setZoom(percent) } else { zoom = percent }
    }

    private func share(_ document: DocItem) {
        let url = store.url(for: document)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        shareFile = ShareFile(url: url)
    }

    /// Marks the document as opened and reads its text off the main thread.
    /// Runs every time the screen comes to the front, as on Android: after an edit the new text is shown,
    /// and page and zoom start again.
    private func load() async {
        loaded = nil
        rich = nil
        office = nil
        picture = nil
        zoom = 100
        currentPage = 1
        guard let opened = store.openDocument(documentId) else {
            loaded = ""
            return
        }
        document = opened
        let url = store.url(for: opened)
        let type = opened.fileType
        if type == .unknown && !DocumentTextLoader.canEdit(url: url, type: type) {
            // Not text: a photo is shown as a photo, other files have nothing to show.
            let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in PictureLoader.load(url) }.value
            if Task.isCancelled { return }
            picture = image
            loaded = ""
            totalPages = 1
            return
        }
        let result = await Task.detached(priority: .userInitiated) { () -> (String, RichDocumentContent?) in
            var richContent: RichDocumentContent?
            switch type {
            case .docx:
                let word = DocxParser.parse(url: url)
                let hasText: Bool = word.paragraphs.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                if hasText || !word.tables.isEmpty { richContent = .word(word) }
            case .xlsx, .xls:
                let sheets = SheetGridReader.read(url: url)
                if !sheets.isEmpty { richContent = .sheets(sheets) }
            case .pptx:
                let slides = PptxParser.parse(url: url)
                if !slides.slides.isEmpty { richContent = .slides(slides) }
            default:
                break
            }
            return (DocumentTextLoader.viewerText(url: url, type: type), richContent)
        }.value
        // The screen was left while the file was read.
        if Task.isCancelled { return }
        rich = result.1
        loaded = result.0
        if case .sheets(let sheets) = result.1 {
            totalPages = sheets.count
            return
        }
        totalPages = DocumentTextLoader.pageCount(result.0)
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        switch type {
        case .docx, .doc, .pptx, .ppt, .xls, .xlsx:
            var slideCount = 0
            var expectsText = false
            switch result.1 {
            case .slides(let content):
                slideCount = content.slides.count
                expectsText = content.slides.contains { !$0.title.isEmpty || !$0.content.isEmpty }
            case .word:
                expectsText = true
            default:
                break
            }
            office = OfficePage(url: url, isPresentation: type == .pptx || type == .ppt, slideCount: slideCount,
                                expectsText: expectsText)
        case .txt, .pdf, .unknown:
            break
        }
    }
}

/// The white card with the text of the document; the zoom changes the letter size.
struct PageCard: View {
    let text: String
    let zoom: Int

    var body: some View {
        let size: CGFloat = 14 * CGFloat(zoom) / 100
        ScrollView {
            Text(text)
                .font(.system(size: size))
                .lineSpacing(size * 0.3)
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .accessibilityIdentifier("viewerText")
        }
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.cardBorder, lineWidth: 1))
    }
}
