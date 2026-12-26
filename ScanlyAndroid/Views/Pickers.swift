import SwiftUI
import PhotosUI
import VisionKit
import UIKit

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

/// The two ways to get pages: the document camera and the photo picker (pictures only, up to 50).
/// Set `scan` or `pick` to true to start one; the pictures arrive in `onImages` with their source name.
@MainActor
struct PageSources: ViewModifier {
    @Binding var scan: Bool
    @Binding var pick: Bool
    let onImages: (_ images: [Data], _ source: String) -> Void

    @EnvironmentObject private var overlays: Overlays
    @State private var showScanner = false
    @State private var showPhotos = false
    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .onChange(of: scan) { _, wanted in
                if wanted {
                    scan = false
                    startScan()
                }
            }
            .onChange(of: pick) { _, wanted in
                if wanted {
                    pick = false
                    startPick()
                }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScanner(onFinish: { pages in
                    showScanner = false
                    if !pages.isEmpty { deliver(pages, "camera") }
                }, onFail: {
                    showScanner = false
                    overlays.showToast("Document scanner unavailable on this device")
                })
                .ignoresSafeArea()
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItems, maxSelectionCount: 50, matching: .images)
            .onChange(of: photoItems) { _, items in
                loadPhotos(items)
            }
    }

    private func startScan() {
        if LaunchSetup.sampleScan {
            onImages(SampleContent.scanPages(), "camera")
        } else if VNDocumentCameraViewController.isSupported {
            showScanner = true
        } else {
            overlays.showToast("Document scanner unavailable on this device")
        }
    }

    private func startPick() {
        if LaunchSetup.sampleScan {
            onImages(SampleContent.importPages(), "gallery")
        } else {
            showPhotos = true
        }
    }

    /// The camera or the picker may still be closing: hand the pictures over on the next turn.
    private func deliver(_ images: [Data], _ source: String) {
        DispatchQueue.main.async {
            onImages(images, source)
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
            if !images.isEmpty { deliver(images, "gallery") }
        }
    }
}

extension View {
    func pageSources(scan: Binding<Bool>, pick: Binding<Bool>,
                     onImages: @escaping (_ images: [Data], _ source: String) -> Void) -> some View {
        modifier(PageSources(scan: scan, pick: pick, onImages: onImages))
    }
}
