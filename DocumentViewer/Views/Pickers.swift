import SwiftUI
import UIKit
import PhotosUI
import UniformTypeIdentifiers

/// Which system picker the list should open.
enum ImportRequest: Equatable {
    case single
    case multiple
    case gallery
    case camera
}

/// The kinds the Android file picker accepts (`SUPPORTED_MIME_TYPES`).
enum FilePickerTypes {
    static let all: [UTType] = {
        var types: [UTType] = [.pdf, .plainText, .commaSeparatedText, .html, .jpeg, .png, .heic]
        let names = [
            "com.microsoft.word.doc",
            "org.openxmlformats.wordprocessingml.document",
            "com.microsoft.excel.xls",
            "org.openxmlformats.spreadsheetml.sheet",
            "com.microsoft.powerpoint.ppt",
            "org.openxmlformats.presentationml.presentation",
        ]
        for name in names {
            if let type = UTType(name) { types.append(type) }
        }
        return types
    }()
}

/// Opens the Files picker, the photo picker or the camera for the list, and hands the result to the model.
@MainActor
struct ImportHandlers: ViewModifier {
    @ObservedObject var files: FileListModel
    @Binding var request: ImportRequest?

    @State private var showImporter = false
    @State private var allowsMultiple = false
    @State private var showPhotos = false
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false

    func body(content: Content) -> some View {
        content
            .onChange(of: request) { _, wanted in start(wanted) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: FilePickerTypes.all,
                          allowsMultipleSelection: allowsMultiple) { result in
                picked(result)
            }
            .photosPicker(isPresented: $showPhotos, selection: $photoItem, matching: .images)
            .onChange(of: photoItem) { _, item in loadPhoto(item) }
            .fullScreenCover(isPresented: $showCamera) {
                CameraPicker { image in
                    showCamera = false
                    if let image {
                        Task { await files.addScan(image) }
                    }
                }
                .ignoresSafeArea()
            }
    }

    private func start(_ wanted: ImportRequest?) {
        guard let wanted else { return }
        request = nil
        // The import sheet has to close before another screen can open.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            switch wanted {
            case .single:
                allowsMultiple = false
                showImporter = true
            case .multiple:
                allowsMultiple = true
                showImporter = true
            case .gallery:
                showPhotos = true
            case .camera:
                startCamera()
            }
        }
    }

    private func startCamera() {
        if LaunchSetup.sampleScan {
            Task { await files.addScan(SampleOfficeFiles.scanImage()) }
        } else if CameraPicker.isAvailable {
            showCamera = true
        } else {
            files.show("Camera is not available on this device")
        }
    }

    private func picked(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            let many = allowsMultiple
            Task {
                if many {
                    await files.importMultipleFiles(urls)
                } else if let first = urls.first {
                    await files.importFile(first)
                }
            }
        case .failure(let error):
            files.show("Import failed: \(error.localizedDescription)")
        }
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        photoItem = nil
        Task {
            guard let data = try? await item.loadTransferable(type: Data.self) else {
                files.show("Import failed: Cannot open URI")
                return
            }
            let ending = item.supportedContentTypes.first?.preferredFilenameExtension ?? "jpg"
            await files.importImageData(data, ending: ending)
        }
    }
}

/// The camera, for "Scan Document". The photo comes back as an image.
struct CameraPicker: UIViewControllerRepresentable {
    let onFinish: (UIImage?) -> Void

    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onFinish: (UIImage?) -> Void
        init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onFinish(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
    }
}
