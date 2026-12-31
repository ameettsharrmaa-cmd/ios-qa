import SwiftUI

@MainActor
struct DocDetailView: View {
    let docId: Int64
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var exporting = false
    @State private var request: PageRequest?
    @State private var showNext = false
    /// The row that was tapped. It starts when the sheet has gone: two screens cannot open at once.
    @State private var chosenNext: NextStep?
    @State private var showPrinterHelp = false
    /// What was tapped in the printer help. It starts when the sheet has gone.
    @State private var afterHelp: PdfGoal?

    private let columns = [
        GridItem(.flexible(), spacing: 14, alignment: .top),
        GridItem(.flexible(), spacing: 14, alignment: .top),
    ]

    private var doc: ScanDoc? { repo.doc(docId) }
    private var pages: [ScanPage] { repo.pagesFor(docId) }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            BottomDock { bottomBar }
        }
        .screenFrame()
        .task { await offerNext() }
        .sheet(isPresented: $showNext, onDismiss: startNext) {
            WhatNextSheet(name: doc?.name ?? "", pageCount: pages.count) { step in
                chosenNext = step
                showNext = false
            }
        }
        .sheet(isPresented: $showPrinterHelp, onDismiss: startAfterHelp) {
            PrinterHelpSheet(onPrint: { closeHelp(.printer) }, onShare: { closeHelp(.share) })
        }
        .pageSources($request) { delivery in
            repo.addPages(docId: docId, images: delivery.images)
            Analytics.log("scan_complete", ["pages": "\(delivery.images.count)", "source": "doc_detail"])
        }
    }

    // MARK: What next?

    private func offerNext() async {
        guard router.newDocument == docId else { return }
        let ready: Bool = await ScreenReady.wait()
        guard router.newDocument == docId else { return }
        // The screen went out of sight for a moment: it asks again when it is back.
        if Task.isCancelled && router.path.contains(.doc(docId)) { return }
        router.newDocument = nil
        // Something else was opened meanwhile: the list would be in the way.
        guard ready, router.path.last == .doc(docId), overlays.dialog == nil, !exporting, !pages.isEmpty else { return }
        showNext = true
    }

    /// Every step works on this document; nothing has to be chosen again.
    private func startNext() {
        guard let step = chosenNext else { return }
        chosenNext = nil
        guard let first = pages.first, let last = pages.last else { return }
        switch step {
        case .edit:
            router.push(.page(first.id))
        case .sign:
            // Papers are signed at the end, so the last page opens.
            if repo.store.hasSignature {
                router.push(.signPage(last.id))
            } else {
                // First the signature is made; the page with it is right behind.
                router.path.append(contentsOf: [.signPage(last.id), .signaturePad])
            }
        case .text:
            router.push(.ocrDoc(docId))
        case .protect:
            router.push(.protectDoc(docId))
        case .compress:
            router.push(.compressDoc(docId))
        case .print:
            printDoc()
        case .savePdf, .saveOrShare:
            exportPdf(watermark: nil, password: nil, goal: .files)
        case .sharePdf:
            exportPdf(watermark: nil, password: nil)
        case .shareJpg:
            shareJpg()
        }
    }

    /// Before the first print the steps to connect a printer are shown, once.
    private func printDoc() {
        if prefs.printHelpSeen {
            exportPdf(watermark: nil, password: nil, goal: .printer)
        } else {
            showPrinterHelp = true
        }
    }

    private func closeHelp(_ goal: PdfGoal) {
        prefs.setPrintHelpSeen()
        afterHelp = goal
        showPrinterHelp = false
    }

    private func startAfterHelp() {
        guard let goal = afterHelp else { return }
        afterHelp = nil
        exportPdf(watermark: nil, password: nil, goal: goal)
    }

    private func shareJpg() {
        let files = pages.map { repo.fileURL($0) }
        if files.isEmpty {
            overlays.showToast("This document has no pages yet")
        } else {
            overlays.share = ShareUtils.imagesRequest(files)
        }
    }

    private var topBar: some View {
        let favorite: Bool = doc?.favorite == true
        return TopBar(title: doc?.name ?? "", onBack: { router.pop() }) {
            IconButton(systemName: favorite ? "star.fill" : "star",
                       label: favorite ? "Remove from favorites" : "Add to favorites",
                       tint: favorite ? Palette.blueDark : Palette.ink, id: "docFavorite") {
                repo.setFavorite(docId: docId, favorite: !favorite)
            }
            .accessibilityValue(favorite ? "on" : "off")
            Menu {
                Button("Rename") { askRename() }
                    .accessibilityIdentifier("docRename")
                Button("Delete", role: .destructive) { askDelete() }
                    .accessibilityIdentifier("docDelete")
            } label: {
                // A Label, not a bare Image: the menu button takes its VoiceOver name from the title.
                Label("More options", systemImage: "ellipsis")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("More options")
            }
            .accessibilityLabel("More options")
            .accessibilityIdentifier("docMore")
            // The share screen would close an open menu.
            .disabled(exporting)
        }
    }

    @ViewBuilder
    private var content: some View {
        let list = pages
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(ScanFormat.rowMeta(pageCount: list.count, createdAt: doc?.createdAt ?? 0))
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                        .accessibilityIdentifier("docDetailMeta")
                    if list.isEmpty {
                        Text("No pages yet. Scan or import images to add pages.")
                            .font(Typo.body)
                            .foregroundStyle(Palette.ink2)
                            .padding(.top, 16)
                            .accessibilityIdentifier("noPagesText")
                    }
                    if !list.isEmpty {
                        saveRow
                    }
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(list) { page in
                            PageCard(page: page, url: repo.fileURL(page),
                                     onOpen: { router.push(.page(page.id)) },
                                     onDelete: { askDeletePage(page) })
                        }
                        addPageTile
                    }
                    .padding(.top, 16)
                }
                .padding(.horizontal, Metrics.side)
                .padding(.bottom, Metrics.barClearance + 8)
            }
            if exporting {
                ProgressView()
                    .controlSize(.large)
                    .tint(Palette.blue)
                    .accessibilityIdentifier("exportProgress")
            }
        }
    }

    /// What most people came for: keep the scan on the phone, or print it. Under it, how to change a page.
    private var saveRow: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                saveButton
                printButton
            }
            HStack(spacing: 6) {
                Image(systemName: "pencil")
                    .font(.system(size: 13, weight: .semibold))
                Text("Tap a page to edit it: filters, rotate, sign.")
                    .font(Typo.meta)
            }
            .foregroundStyle(Palette.ink2)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("editHint")
        }
        .padding(.top, 14)
    }

    private var saveButton: some View {
        Button(action: { exportPdf(watermark: nil, password: nil, goal: .files) }) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 17, weight: .semibold))
                Text("Save PDF to iPhone")
                    .font(Typo.metaStrong)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(Palette.blue, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(exporting)
        .accessibilityLabel("Save PDF to iPhone")
        .accessibilityIdentifier("docSave")
    }

    /// Opens the iPhone's own print screen, which finds the printers on the Wi-Fi network (AirPrint).
    private var printButton: some View {
        Button(action: printDoc) {
            HStack(spacing: 7) {
                Image(systemName: "printer.fill")
                    .font(.system(size: 16, weight: .semibold))
                Text("Print")
                    .font(Typo.metaStrong)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(Palette.blueDark)
            .padding(.horizontal, 18)
            .frame(minHeight: 50)
            .background(Palette.blueLight, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(exporting)
        .accessibilityLabel("Print")
        .accessibilityIdentifier("docPrint")
    }

    /// The dashed tile after the pages: more pages from the camera, the photo library or the phone's folders.
    private var addPageTile: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.corner)
        return Menu {
            Button("Scan pages") { request = .camera }
            Button("Import images") { request = .photos }
            Button("Import from Files") { request = .files }
        } label: {
            // A Label, so the menu button takes its VoiceOver name from the title.
            Label("Add page", systemImage: "plus")
                .labelStyle(AddPageLabelStyle())
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .aspectRatio(0.75, contentMode: .fit)
                .overlay(shape.strokeBorder(Palette.muted, style: StrokeStyle(lineWidth: 2, dash: [7, 6])))
                .contentShape(shape)
                .accessibilityLabel("Add page")
        }
        .accessibilityLabel("Add page")
        .accessibilityIdentifier("addPage")
    }

    private var bottomBar: some View {
        HStack(spacing: 4) {
            bottomAction("viewfinder", "Scan", id: "actionScan") { request = .camera }
            bottomAction("photo", "Import", id: "actionImport") { request = .chooseImport }
            bottomAction("square.and.arrow.up", "Share PDF", id: "actionSharePdf", filled: true) {
                if pages.isEmpty {
                    overlays.showToast("This document has no pages yet")
                } else {
                    askExport()
                }
            }
            bottomAction("square.and.arrow.up", "Share JPG", id: "actionShareJpg") { shareJpg() }
        }
        .disabled(exporting)
        .padding(.horizontal, 8)
        .floatingBar(height: 76)
    }

    private func bottomAction(_ icon: String, _ label: String, id: String, filled: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(label)
                    .font(Typo.barLabel)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .foregroundStyle(filled ? Color.white : Palette.ink)
            .padding(.horizontal, 2)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(filled ? Palette.blue : Color.clear, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: Dialogs

    private func askRename() {
        overlays.dialog = .rename(initialName: doc?.name ?? "", onConfirm: { name in
            repo.rename(docId: docId, name: name)
        })
    }

    private func askDelete() {
        overlays.dialog = .confirm(title: "Delete document?",
                                   text: "This document and all its pages will be permanently deleted.",
                                   confirmLabel: "Delete", onConfirm: {
            repo.deleteDoc(docId)
            router.pop()
        })
    }

    private func askDeletePage(_ page: ScanPage) {
        let pageId = page.id
        overlays.dialog = .confirm(title: "Delete page?",
                                   text: "This page will be permanently deleted.",
                                   confirmLabel: "Delete", onConfirm: {
            repo.deletePage(pageId)
        })
    }

    private func askExport() {
        let fileName: String = PdfService.safeName(doc?.name ?? "document") + ".pdf"
        overlays.dialog = .exportPdf(fileName: fileName, pageCount: pages.count,
                                     onConfirm: { watermark, password in
            exportPdf(watermark: watermark, password: password)
        })
    }

    // MARK: Export

    /// Where the finished PDF goes.
    private enum PdfGoal {
        case share
        case files
        case printer
    }

    private func exportPdf(watermark: String?, password: String?, goal: PdfGoal = .share) {
        let files: [URL] = pages.map { repo.fileURL($0) }
        let baseName: String = doc?.name ?? "document"
        let service = PdfService(store: repo.store)
        let place = router.path
        exporting = true
        Task { @MainActor in
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                do {
                    let url = try service.exportDoc(imageFiles: files, baseName: baseName,
                                                    watermarkText: watermark, password: password)
                    return .success(url)
                } catch {
                    return .failure(error)
                }
            }.value
            exporting = false
            // Left this screen meanwhile: nothing may open over the next one.
            guard router.path == place else { return }
            switch result {
            case .success(let url):
                let marked: Bool = !(watermark ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let protected: Bool = !(password ?? "").isEmpty
                Analytics.log("pdf_created", ["pages": "\(files.count)", "watermark": "\(marked)", "protected": "\(protected)"])
                switch goal {
                case .files: overlays.saveToFiles(url)
                case .printer: overlays.printPdf(url)
                case .share: overlays.share = ShareUtils.pdfRequest(url)
                }
            case .failure(let error):
                overlays.showToast(error.localizedDescription, long: true)
            }
        }
    }
}

/// The look of the "Add page" tile: the plus on a light blue square, the words under it.
struct AddPageLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 10) {
            configuration.icon
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(Palette.blueDark)
                .frame(width: 48, height: 48)
                .background(Palette.blueLight, in: RoundedRectangle(cornerRadius: Metrics.corner))
            configuration.title
                .font(Typo.tileLabel)
                .foregroundStyle(Palette.blueDark)
        }
    }
}

/// A page of a document: its picture, its number in a dark square, and a small delete button.
@MainActor
struct PageCard: View {
    let page: ScanPage
    let url: URL
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let number: Int = page.position + 1
        let shape = RoundedRectangle(cornerRadius: Metrics.corner)
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                FileImage(url: url, stamp: page.updatedAt)
                    .aspectRatio(0.75, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) {
                        Text("\(number)")
                            .font(Typo.font(13, .bold))
                            .foregroundStyle(Color.white)
                            .frame(minWidth: 28, minHeight: 28)
                            .background(Palette.ink, in: Rectangle())
                            .padding(12)
                    }
                    .overlay(alignment: .bottomTrailing) {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil")
                                .font(.system(size: 11, weight: .bold))
                            Text("Edit")
                                .font(Typo.font(12, .bold))
                        }
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        .background(Palette.blue, in: Rectangle())
                        .padding(12)
                    }
                    .clipShape(shape)
                    .overlay(shape.stroke(Palette.line, lineWidth: 1))
                    .contentShape(shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Page \(number)")
            .accessibilityIdentifier("pageCard")
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.danger)
                    .frame(width: 32, height: 32)
                    .background(Palette.page, in: Rectangle())
                    .overlay(Rectangle().stroke(Palette.line, lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete page \(number)")
            .accessibilityIdentifier("pageDelete")
        }
    }
}
