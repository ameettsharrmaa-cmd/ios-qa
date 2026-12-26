import SwiftUI

@MainActor
struct DocDetailView: View {
    let docId: Int64
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var prefs: UserPrefs
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var exporting = false
    @State private var wantScan = false
    @State private var wantPick = false

    private let columns = [GridItem(.adaptive(minimum: 120), spacing: 12, alignment: .top)]

    private var doc: ScanDoc? { repo.doc(docId) }
    private var pages: [ScanPage] { repo.pagesFor(docId) }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            bottomBar
        }
        .screenFrame()
        .pageSources(scan: $wantScan, pick: $wantPick) { images, _ in
            repo.addPages(docId: docId, images: images)
            Analytics.log("scan_complete", ["pages": "\(images.count)", "source": "doc_detail"])
        }
    }

    private var topBar: some View {
        let favorite: Bool = doc?.favorite == true
        return TopBar(title: doc?.name ?? "", onBack: { router.pop() }) {
            IconButton(systemName: "star.fill", label: "Toggle favorite",
                       tint: favorite ? Palette.brandBlue : Palette.onSurfaceVariant, id: "docFavorite") {
                repo.setFavorite(docId: docId, favorite: !favorite)
            }
            .accessibilityValue(favorite ? "on" : "off")
            IconButton(systemName: "pencil", label: "Rename", id: "docRename") { askRename() }
            IconButton(systemName: "trash.fill", label: "Delete document", id: "docDelete") { askDelete() }
        }
    }

    @ViewBuilder
    private var content: some View {
        let list = pages
        ZStack {
            if list.isEmpty {
                Text("No pages yet. Scan or import images to add pages.")
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .padding(24)
                    .accessibilityIdentifier("noPagesText")
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(list) { page in
                            PageCard(page: page, url: repo.fileURL(page),
                                     onOpen: { router.push(.page(page.id)) },
                                     onDelete: { askDeletePage(page) })
                        }
                    }
                    .padding(12)
                }
            }
            if exporting {
                ProgressView()
                    .controlSize(.large)
                    .tint(Palette.brandBlue)
                    .accessibilityIdentifier("exportProgress")
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 0) {
            bottomAction("plus", "Scan", id: "actionScan") { wantScan = true }
            bottomAction("plus", "Import", id: "actionImport") { wantPick = true }
            bottomAction("square.and.arrow.up", "Share PDF", id: "actionSharePdf") {
                if pages.isEmpty {
                    overlays.showToast("This document has no pages yet")
                } else {
                    askExport()
                }
            }
            bottomAction("list.bullet", "Share JPG", id: "actionShareJpg") {
                let files = pages.map { repo.fileURL($0) }
                if files.isEmpty {
                    overlays.showToast("This document has no pages yet")
                } else {
                    overlays.share = ShareUtils.imagesRequest(files)
                }
            }
        }
        .frame(height: 80)
        .background(Palette.surfaceContainer.ignoresSafeArea(edges: .bottom))
    }

    private func bottomAction(_ icon: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 20))
                    .foregroundStyle(Palette.brandBlue)
                    .frame(width: 48, height: 48)
                Text(label)
                    .font(Typo.labelSmall)
                    .foregroundStyle(Palette.onSurface)
            }
            .frame(maxWidth: .infinity)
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
        overlays.dialog = .exportPdf(onGoPremium: { router.push(.paywall) },
                                     onConfirm: { watermark, password in
            exportPdf(watermark: watermark, password: password)
        })
    }

    // MARK: Export

    private func exportPdf(watermark: String?, password: String?) {
        let files: [URL] = pages.map { repo.fileURL($0) }
        let baseName: String = doc?.name ?? "document"
        let service = PdfService(store: repo.store)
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
            switch result {
            case .success(let url):
                let marked: Bool = !(watermark ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let protected: Bool = !(password ?? "").isEmpty
                Analytics.log("pdf_created", ["pages": "\(files.count)", "watermark": "\(marked)", "protected": "\(protected)"])
                overlays.share = ShareUtils.pdfRequest(url)
            case .failure(let error):
                overlays.showToast(error.localizedDescription, long: true)
            }
        }
    }
}

@MainActor
struct PageCard: View {
    let page: ScanPage
    let url: URL
    let onOpen: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let number: Int = page.position + 1
        ZStack(alignment: .topTrailing) {
            Button(action: onOpen) {
                FileImage(url: url, stamp: page.updatedAt)
                    .aspectRatio(0.75, contentMode: .fit)
                    .overlay(alignment: .bottomLeading) {
                        Text("\(number)")
                            .font(Typo.labelMedium)
                            .foregroundStyle(Palette.onSurface)
                            .padding(8)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Page \(number)")
            .accessibilityIdentifier("pageCard")
            IconButton(systemName: "trash.fill", label: "Delete page", tint: Palette.error, id: "pageDelete", action: onDelete)
        }
        .cardSurface()
    }
}
