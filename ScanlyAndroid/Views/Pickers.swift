import SwiftUI
import PhotosUI
import VisionKit
import UIKit
import UniformTypeIdentifiers

/// Apple's document camera: edge detection, perspective correction, many pages.
struct DocumentScanner: UIViewControllerRepresentable {
    /// Pages as JPEG bytes. Empty when the user cancelled.
    let onFinish: ([Data]) -> Void
    let onFail: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish, onFail: onFail) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let controller = VNDocumentCameraViewController()
        controller.delegate = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let onFinish: ([Data]) -> Void
        let onFail: () -> Void

        init(onFinish: @escaping ([Data]) -> Void, onFail: @escaping () -> Void) {
            self.onFinish = onFinish
            self.onFail = onFail
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            // Each page is encoded and released before the next one is fetched.
            var pages: [Data] = []
            for index in 0..<scan.pageCount {
                autoreleasepool {
                    if let data = scan.imageOfPage(at: index).jpegData(compressionQuality: ImageFilters.jpegQuality) {
                        pages.append(data)
                    }
                }
            }
            onFinish(pages)
        }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { onFinish([]) }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { onFail() }
    }
}

/// What a button asks for: one source straight away, or the sheet that lets the user choose.
enum PageRequest: String, Identifiable {
    case camera
    case photos
    case files
    /// The sheet with camera, photos and files.
    case choose
    /// The sheet with photos and files, for "Import".
    case chooseImport

    var id: String { rawValue }

    var choices: [PageRequest] {
        self == .chooseImport ? [.photos, .files] : [.camera, .photos, .files]
    }
}

/// Pages that came in, with their source and, for one picked file, its name.
struct PageDelivery {
    let images: [Data]
    let source: String
    var name: String?
}

/// The three ways to get pages: the document camera, the photo library (pictures, up to 50) and the phone's
/// Files folders (PDFs and pictures). Set `request` to start one; the pages arrive in `onPages`.
@MainActor
struct PageSources: ViewModifier {
    @Binding var request: PageRequest?
    let onPages: (PageDelivery) -> Void

    @EnvironmentObject private var overlays: Overlays
    @State private var sheet: PageRequest?
    /// The row that was tapped. It starts when the sheet has gone: two screens cannot open at once.
    @State private var chosen: PageRequest?
    @State private var showScanner = false
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var reading = false
    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, wanted in
                guard let wanted else { return }
                request = nil
                start(wanted)
            }
            .sheet(item: $sheet, onDismiss: startChosen) { kind in
                SourceSheet(kind: kind) { choice in
                    chosen = choice
                    sheet = nil
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner(onFinish: { pages in
                    showScanner = false
                    if !pages.isEmpty { deliver(PageDelivery(images: pages, source: "camera")) }
                }, onFail: {
                    showScanner = false
                    overlays.showToast("Document scanner unavailable on this device")
                })
                .ignoresSafeArea()
                .onAppear { StatusBarInk.cameraIsOpen = true }
                .onDisappear { StatusBarInk.cameraIsOpen = false }
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 50, matching: .images)
            .onChange(of: photoItems) { _, items in
                loadPhotos(items)
            }
            .fileImporter(isPresented: $showFiles, allowedContentTypes: [UTType.pdf, UTType.image],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    loadFiles(urls)
                case .failure:
                    overlays.showToast("The file could not be opened")
                }
            }
            .overlay {
                if reading { readingCard }
            }
    }

    /// Shown while a long PDF is turned into pages; the screen under it cannot be tapped meanwhile.
    private var readingCard: some View {
        ZStack {
            Color.black.opacity(0.2)
                .ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView()
                Text("Opening files…")
                    .font(Typo.metaStrong)
                    .foregroundStyle(Palette.ink)
            }
            .padding(24)
            .background(Color.white, in: RoundedRectangle(cornerRadius: Metrics.corner))
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("readingFiles")
    }

    private func startChosen() {
        guard let next = chosen else { return }
        chosen = nil
        start(next)
    }

    private func start(_ wanted: PageRequest) {
        switch wanted {
        case .choose, .chooseImport:
            sheet = wanted
        case .camera:
            startScan()
        case .photos:
            if LaunchSetup.sampleScan {
                onPages(PageDelivery(images: SampleContent.importPages(), source: "gallery"))
            } else {
                showPhotos = true
            }
        case .files:
            if !LaunchSetup.sampleScan {
                showFiles = true
            } else if let sample = SampleContent.pdfFile() {
                // An invented PDF stands in for the Files picker and goes the same way as a picked one.
                loadFiles([sample])
            }
        }
    }

    private func startScan() {
        if LaunchSetup.sampleScan {
            onPages(PageDelivery(images: SampleContent.scanPages(), source: "camera"))
        } else if VNDocumentCameraViewController.isSupported {
            showScanner = true
        } else {
            overlays.showToast("Document scanner unavailable on this device")
        }
    }

    /// The camera or the picker may still be closing: hand the pages over on the next turn.
    private func deliver(_ delivery: PageDelivery) {
        DispatchQueue.main.async {
            onPages(delivery)
        }
    }

    private func loadPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        Task { @MainActor in
            var images: [Data] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                // HEIC, PNG and the like become JPEG here, off the main thread.
                let jpeg: Data? = await Task.detached(priority: .userInitiated) { () -> Data? in
                    PictureImport.prepared(data)
                }.value
                if let jpeg { images.append(jpeg) }
            }
            photoItems = []
            if !images.isEmpty { deliver(PageDelivery(images: images, source: "gallery")) }
        }
    }

    private func loadFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        reading = true
        Task { @MainActor in
            let found: FileImport.Result = await Task.detached(priority: .userInitiated) { () -> FileImport.Result in
                FileImport.read(urls)
            }.value
            reading = false
            if let problem = found.problem {
                overlays.showToast(problem, long: true)
            } else if found.pages.isEmpty {
                overlays.showToast("This file has no pages", long: true)
            }
            if !found.pages.isEmpty {
                deliver(PageDelivery(images: found.pages, source: "files", name: found.name))
            }
        }
    }
}

/// The bottom sheet of "Start scan" and "Import": where should the document come from?
struct SourceSheet: View {
    let kind: PageRequest
    let pick: (PageRequest) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(kind == .chooseImport ? "Import a document" : "Add a document")
                    .font(Typo.sheetTitle)
                    .foregroundStyle(Palette.ink)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("sourceTitle")
                    .padding(.bottom, 4)
                ForEach(kind.choices) { choice in
                    row(choice)
                }
            }
            .padding(.horizontal, Metrics.side)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.height(kind == .chooseImport ? 270 : 356), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(Metrics.corner)
        .presentationBackground(Color.white)
    }

    private func row(_ choice: PageRequest) -> some View {
        let look = SourceSheet.look(choice)
        return Button {
            pick(choice)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: look.icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 48, height: 48)
                    .background(look.color.gradient, in: RoundedRectangle(cornerRadius: Metrics.corner))
                VStack(alignment: .leading, spacing: 2) {
                    Text(look.title)
                        .font(Typo.rowTitle)
                        .foregroundStyle(Palette.ink)
                    Text(look.detail)
                        .font(Typo.meta)
                        .foregroundStyle(Palette.ink2)
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Palette.ink2)
            }
            .padding(12)
            .frame(maxWidth: .infinity)
            .background(look.color.card, in: RoundedRectangle(cornerRadius: Metrics.corner))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(look.title), \(look.detail)")
        .accessibilityIdentifier("source-\(choice.rawValue)")
    }

    private struct Look {
        let title: String
        let detail: String
        let icon: String
        let color: ToolColor
    }

    private static func look(_ choice: PageRequest) -> Look {
        switch choice {
        case .photos:
            return Look(title: "Photos", detail: "Pictures from your library", icon: "photo.fill", color: ToolColor.green)
        case .files:
            return Look(title: "Files", detail: "PDFs and pictures from your folders", icon: "folder.fill", color: ToolColor.orange)
        default:
            return Look(title: "Camera", detail: "Scan paper with your iPhone", icon: "camera.fill", color: ToolColor.blue)
        }
    }
}

extension View {
    func pageSources(_ request: Binding<PageRequest?>, onPages: @escaping (PageDelivery) -> Void) -> some View {
        modifier(PageSources(request: request, onPages: onPages))
    }
}
