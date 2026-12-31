import SwiftUI
import UIKit

@MainActor
struct PageEditorView: View {
    let pageId: Int64
    /// Opened from "What next?": the signature is put on the page at once.
    var signFirst = false
    @EnvironmentObject private var repo: DocRepository
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var working = false
    @State private var signing = false
    @State private var signStarted = false
    @State private var sigOffset = CGSize.zero
    @State private var sigBase = CGSize.zero
    @State private var sigScale: CGFloat = 1
    @State private var scaleBase: CGFloat = 1
    @State private var containerSize = CGSize.zero
    /// Size of the page picture in pixels, needed to map the overlay onto the picture.
    @State private var imageDims: CGSize?
    @State private var signature: UIImage?
    /// The filter that was tapped last on this visit (the file itself does not say which one it has).
    @State private var lastFilter: ScanFilter?

    private struct DimsKey: Hashable {
        let path: String
        let stamp: Int64
    }

    private var page: ScanPage? { repo.page(pageId) }

    /// "800 x 1100": the picture's size in pixels, for VoiceOver and the tests.
    private var dimsText: String {
        guard let imageDims else { return "" }
        return "\(Int(imageDims.width)) x \(Int(imageDims.height))"
    }

    var body: some View {
        let current = page
        ZStack {
            VStack(spacing: 0) {
                TopBar(title: "Edit page", onBack: { router.pop() }) {
                    if !signing {
                        IconButton(systemName: "square.and.arrow.up", label: "Share PDF", id: "pageExport") { exportPage() }
                            .disabled(working)
                        Button(action: save) {
                            Text("Save")
                                .font(Typo.metaStrong)
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, 16)
                                .frame(minHeight: 36)
                                .background(working ? Palette.faint : Palette.blue, in: Rectangle())
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(working)
                        .accessibilityLabel("Save")
                        .accessibilityIdentifier("pageSave")
                    }
                }
                GeometryReader { geo in
                    canvas(current, container: geo.size)
                        .onAppear { containerSize = geo.size }
                        .onChange(of: geo.size) { _, size in containerSize = size }
                }
                .padding(16)
                .background(Palette.line, in: RoundedRectangle(cornerRadius: Metrics.corner))
                .padding(.horizontal, Metrics.side)
                .padding(.top, 12)
                Text(counterText(current))
                    .font(Typo.metaStrong)
                    .foregroundStyle(Palette.ink2)
                    .padding(.top, 10)
                    .accessibilityIdentifier("pageCounter")
                if !signing {
                    filterRow
                }
            }
            // Room for the floating bar, measured from the bottom edge of the screen.
            .padding(.bottom, 112)
            .ignoresSafeArea(edges: .bottom)
            BottomDock {
                if signing {
                    signingBar
                } else {
                    toolRow
                }
            }
        }
        .screenFrame()
        // Runs when this screen comes up and again when the signature pad over it has closed.
        .task(id: router.path.last) { startSigning() }
        .task(id: DimsKey(path: current?.filePath ?? "", stamp: current?.updatedAt ?? 0)) {
            await loadDims(current)
        }
    }

    /// "Page 1 of 2".
    private func counterText(_ current: ScanPage?) -> String {
        guard let current else { return "" }
        let total: Int = repo.pagesFor(current.docId).count
        return "Page \(current.position + 1) of \(max(total, current.position + 1))"
    }

    private func loadDims(_ current: ScanPage?) async {
        guard let current else {
            imageDims = nil
            return
        }
        let path = repo.fileURL(current).path
        let size: CGSize? = await Task.detached(priority: .userInitiated) { () -> CGSize? in
            guard let image = UIImage(contentsOfFile: path) else { return nil }
            return ImageFilters.pixelSize(of: image)
        }.value
        imageDims = size
    }

    // MARK: Picture

    private func canvas(_ current: ScanPage?, container: CGSize) -> some View {
        ZStack {
            if let current {
                FileImage(url: repo.fileURL(current), stamp: current.updatedAt, fill: false, maxPixels: 2200, backdrop: Color.clear)
                    .accessibilityElement()
                    .accessibilityLabel("Page image")
                    .accessibilityValue(dimsText)
                    .accessibilityIdentifier("pageImage")
            }
            signatureOverlay(container: container)
            if working {
                ProgressView()
                    .controlSize(.large)
                    .tint(Palette.blue)
                    .accessibilityIdentifier("pageWorking")
            }
        }
        .frame(width: container.width, height: container.height)
    }

    @ViewBuilder
    private func signatureOverlay(container: CGSize) -> some View {
        if signing, let signature, let fitted = SignaturePlacement.fittedImageRect(container: container, image: imageDims) {
            let sigSize = ImageFilters.pixelSize(of: signature)
            let baseWidth: CGFloat = fitted.width * 0.4
            let baseHeight: CGFloat = sigSize.width > 0 ? baseWidth * sigSize.height / sigSize.width : 0
            Image(uiImage: signature)
                .resizable()
                .frame(width: baseWidth, height: baseHeight)
                .border(Palette.blue, width: 1)
                .scaleEffect(sigScale)
                .offset(sigOffset)
                .accessibilityLabel("Signature preview")
                .accessibilityValue(sigOffset == .zero ? "centre" : "moved")
                .accessibilityIdentifier("signaturePreview")
            // Drag and pinch anywhere over the page move and resize the signature.
            Color.clear
                .contentShape(Rectangle())
                .gesture(placeGesture)
                .accessibilityHidden(true)
        }
    }

    private var placeGesture: some Gesture {
        let drag = DragGesture()
            .onChanged { value in
                sigOffset = CGSize(width: sigBase.width + value.translation.width,
                                   height: sigBase.height + value.translation.height)
            }
            .onEnded { _ in sigBase = sigOffset }
        let pinch = MagnificationGesture()
            .onChanged { value in
                sigScale = min(max(scaleBase * value, 0.3), 3)
            }
            .onEnded { _ in scaleBase = sigScale }
        return drag.simultaneously(with: pinch)
    }

    // MARK: Controls

    private var signingBar: some View {
        HStack(spacing: 10) {
            Button("Cancel") { signing = false }
                .buttonStyle(SecondaryButtonStyle())
                .frame(width: 96)
                .accessibilityIdentifier("signCancel")
            Button("New") {
                signing = false
                router.push(.signaturePad)
            }
            .buttonStyle(SecondaryButtonStyle())
            .frame(width: 76)
            .accessibilityLabel("New signature: draw or import")
            .accessibilityIdentifier("signNew")
            Button("Apply signature") { applySignature() }
                .buttonStyle(PrimaryButtonStyle(height: 54, font: Typo.font(16, .bold)))
                .disabled(working)
                .accessibilityIdentifier("signApply")
        }
        .padding(.horizontal, Metrics.side)
    }

    /// The five filters as small page pictures; the one that was applied last has the blue ring.
    private var filterRow: some View {
        HStack(alignment: .top, spacing: 6) {
            ForEach(ScanFilter.allCases) { filter in
                filterButton(filter)
            }
        }
        .padding(.horizontal, Metrics.side)
        .padding(.top, 12)
    }

    private func filterButton(_ filter: ScanFilter) -> some View {
        let selected: Bool = lastFilter == filter
        let look = FilterLook.of(filter)
        let shape = RoundedRectangle(cornerRadius: Metrics.corner)
        return Button {
            applyFilter(filter)
        } label: {
            VStack(spacing: 7) {
                VStack(alignment: .leading, spacing: 5) {
                    Rectangle().fill(look.head).frame(width: 26, height: 5)
                    Rectangle().fill(look.line).frame(width: 38, height: 3)
                    Rectangle().fill(look.line).frame(width: 30, height: 3)
                    Rectangle().fill(look.line).frame(width: 38, height: 3)
                    Rectangle().fill(look.line).frame(width: 21, height: 3)
                }
                .frame(width: 54, height: 66)
                .background(look.paper, in: shape)
                .overlay(shape.stroke(selected ? Palette.blue : Palette.soft, lineWidth: selected ? 3 : 1))
                Text(filter.label)
                    .font(Typo.tabLabel)
                    .foregroundStyle(selected ? Palette.blueDark : Palette.ink2)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 3)
            .frame(maxWidth: .infinity, minHeight: 100, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel(filter.label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("filter-\(filter.rawValue)")
    }

    private var toolRow: some View {
        HStack(spacing: 0) {
            toolButton("rotate.right", "Rotate", id: "rotateButton") { rotate() }
            toolButton("signature", "Sign", id: "signButton") { sign() }
            toolButton("trash", "Delete", id: "pageEditorDelete", color: Palette.danger) { askDelete() }
        }
        .floatingBar(height: 76)
    }

    private func toolButton(_ icon: String, _ label: String, id: String, color: Color = Palette.ink,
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
            .foregroundStyle(working ? Palette.faint : color)
            .frame(maxWidth: .infinity, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(working)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    // MARK: Actions

    private func applyFilter(_ filter: ScanFilter) {
        guard let current = page else { return }
        let url = repo.fileURL(current)
        working = true
        lastFilter = filter
        Task { @MainActor in
            let done: Bool = await Task.detached(priority: .userInitiated) { () -> Bool in
                ImageFilters.editFilter(url, filter: filter)
            }.value
            repo.touchPage(current.id)
            working = false
            overlays.showToast(done ? "\(filter.label) applied" : "This page could not be changed")
        }
    }

    private func rotate() {
        guard let current = page else { return }
        let url = repo.fileURL(current)
        working = true
        Task { @MainActor in
            await Task.detached(priority: .userInitiated) {
                ImageFilters.editRotate(url, degrees: 90)
            }.value
            repo.touchPage(current.id)
            working = false
        }
    }

    /// Every edit is already written to the page; Save puts the document's PDF where the user chooses
    /// (the iPhone's "choose where to save" screen).
    private func save() { makePdf(toFiles: true) }

    /// The document's PDF, with this page as it looks now, in the share sheet (WhatsApp, Mail, Print, …).
    private func exportPage() { makePdf(toFiles: false) }

    private func makePdf(toFiles: Bool) {
        guard let current = page else { return }
        let files: [URL] = repo.pagesFor(current.docId).map { repo.fileURL($0) }
        let baseName: String = repo.doc(current.docId)?.name ?? "document"
        let service = PdfService(store: repo.store)
        let place = router.path
        working = true
        Task { @MainActor in
            let result: Result<URL, Error> = await Task.detached(priority: .userInitiated) { () -> Result<URL, Error> in
                do {
                    return .success(try service.exportDoc(imageFiles: files, baseName: baseName))
                } catch {
                    return .failure(error)
                }
            }.value
            working = false
            // Left this screen meanwhile: nothing may open over the next one.
            guard router.path == place else { return }
            switch result {
            case .success(let url):
                Analytics.log("pdf_created", ["pages": "\(files.count)", "watermark": "false", "protected": "false"])
                if toFiles {
                    overlays.saveToFiles(url)
                } else {
                    overlays.share = ShareUtils.pdfRequest(url)
                }
            case .failure(let error):
                overlays.showToast(error.localizedDescription, long: true)
            }
        }
    }

    /// Asks first, then deletes this page and goes back to the document.
    private func askDelete() {
        let id = pageId
        overlays.dialog = .confirm(title: "Delete page?",
                                   text: "This page will be permanently deleted.",
                                   confirmLabel: "Delete", onConfirm: {
            router.pop()
            repo.deletePage(id)
        })
    }

    /// The signature pad may lie over this screen first: the signature is placed once this screen is on top.
    private func startSigning() {
        guard signFirst, !signStarted, repo.store.hasSignature, router.path.last == .signPage(pageId) else { return }
        signStarted = true
        sign()
    }

    private func sign() {
        if !repo.store.hasSignature {
            router.push(.signaturePad)
        } else {
            signature = UIImage(contentsOfFile: repo.store.signatureFile().path)
            sigOffset = .zero
            sigBase = .zero
            sigScale = 1
            scaleBase = 1
            signing = signature != nil
        }
    }

    /// Bakes the saved signature into the page picture at the place and size shown.
    private func applySignature() {
        guard let current = page,
              let fitted = SignaturePlacement.fittedImageRect(container: containerSize, image: imageDims) else {
            signing = false
            return
        }
        let spot = SignaturePlacement.normalized(container: containerSize, fitted: fitted, offset: sigOffset, scale: sigScale)
        let pageURL = repo.fileURL(current)
        let signatureURL = repo.store.signatureFile()
        working = true
        Task { @MainActor in
            _ = await Task.detached(priority: .userInitiated) { () -> Bool in
                // The unfiltered picture gets the signature too, so a later filter keeps it.
                ImageFilters.ensureBase(pageURL)
                _ = SignatureRenderer.applyToFile(page: ImageFilters.baseURL(for: pageURL), signature: signatureURL,
                                                  centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                                  widthFraction: spot.widthFraction)
                return SignatureRenderer.applyToFile(page: pageURL, signature: signatureURL,
                                                     centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                                     widthFraction: spot.widthFraction)
            }.value
            repo.touchPage(current.id)
            working = false
            signing = false
        }
    }
}

/// The colours of a filter's small page picture in the filter row.
struct FilterLook {
    let paper: Color
    let head: Color
    let line: Color

    static func of(_ filter: ScanFilter) -> FilterLook {
        switch filter {
        case .original:
            return FilterLook(paper: Color(hex: 0xEFE7D6), head: Color(hex: 0x57534E), line: Color(hex: 0xA8A29E))
        case .grayscale:
            return FilterLook(paper: Color(hex: 0xE5E7EB), head: Color(hex: 0x4B5563), line: Color(hex: 0x9CA3AF))
        case .magicColor:
            return FilterLook(paper: Color.white, head: Palette.blueDark, line: Palette.muted)
        case .bwSharp:
            return FilterLook(paper: Color.white, head: Color.black, line: Color(hex: 0x111827))
        case .bwClean:
            return FilterLook(paper: Color.white, head: Color(hex: 0x374151), line: Palette.soft)
        }
    }
}
