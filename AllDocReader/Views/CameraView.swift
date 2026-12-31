import AVFoundation
import SwiftUI
import UIKit

/// The camera behind the scan screen: a live preview and one photo per call.
final class CameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    enum Access { case unknown, granted, denied }

    @Published var access: Access = .unknown
    @Published var failure: String?

    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "alldocreader.camera")
    private var configured = false
    private var onPhoto: ((Data) -> Void)?

    /// Reads the permission, asking the first time, and starts the camera when it is allowed.
    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            access = .granted
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    self?.access = granted ? .granted : .denied
                    if granted { self?.run() }
                }
            }
        default:
            access = .denied
        }
    }

    private func run() {
        queue.async { [weak self] in
            guard let self else { return }
            if !self.configured {
                self.configured = true
                self.session.beginConfiguration()
                self.session.sessionPreset = .photo
                if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                   let input = try? AVCaptureDeviceInput(device: device), self.session.canAddInput(input) {
                    self.session.addInput(input)
                }
                if self.session.canAddOutput(self.output) { self.session.addOutput(self.output) }
                self.session.commitConfiguration()
            }
            if !self.session.isRunning { self.session.startRunning() }
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// Takes one photo and hands over its JPEG data on the main thread.
    func capture(_ done: @escaping (Data) -> Void) {
        guard session.isRunning, !session.inputs.isEmpty else {
            failure = "Capture failed: the camera is not ready"
            return
        }
        onPhoto = done
        output.capturePhoto(with: AVCapturePhotoSettings(), delegate: self)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let data = photo.fileDataRepresentation()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if let data {
                self.onPhoto?(data)
            } else {
                self.failure = "Capture failed: \(error?.localizedDescription ?? "no picture")"
            }
            self.onPhoto = nil
        }
    }
}

/// The live camera picture.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.backgroundColor = .black
        if let layer = view.layer as? AVCaptureVideoPreviewLayer {
            layer.session = session
            layer.videoGravity = .resizeAspectFill
        }
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}

/// The system camera for a single photo (Image → PDF "Camera").
struct SystemCameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onImage: onImage) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onImage: (UIImage?) -> Void
        init(onImage: @escaping (UIImage?) -> Void) { self.onImage = onImage }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            onImage(info[.originalImage] as? UIImage)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onImage(nil)
        }
    }
}

/// Camera capture screen of the scanner. One photo per tap; each capture goes on to the crop screen.
@MainActor
struct CameraScanView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: ScannerViewModel
    @StateObject private var camera = CameraController()

    private var pageCount: Int { vm.pages.count }
    private var usable: Bool { LaunchSetup.sampleScan || camera.access == .granted }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            preview
        }
        .overlay(alignment: .top) { topRow }
        .overlay(alignment: .bottom) { if usable { controls } }
        .onAppear { if !LaunchSetup.sampleScan { camera.start() } }
        .onDisappear { camera.stop() }
        .onChange(of: camera.failure) { _, message in
            if let message {
                app.showToast(message)
                camera.failure = nil
            }
        }
    }

    @ViewBuilder private var preview: some View {
        if LaunchSetup.sampleScan {
            // No camera in the simulator: the invented page stands in for the live picture.
            Image(uiImage: ScanEngine.samplePage(pageCount + 1))
                .resizable()
                .scaledToFit()
                .accessibilityIdentifier("cameraSamplePreview")
        } else if camera.access == .granted {
            CameraPreview(session: camera.session).ignoresSafeArea()
        } else if camera.access == .denied {
            VStack(spacing: 12) {
                Text("Camera permission is needed to scan documents.")
                    .foregroundStyle(Color.white)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("cameraDenied")
                FilledButton(title: "Grant camera access", id: "cameraGrant") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
            }
            .padding(24)
        }
    }

    private var topRow: some View {
        HStack {
            BarIcon(symbol: "arrow.backward", label: "Back", id: "backButton") {
                app.screen = vm.pages.isEmpty ? .tools : .scanResult
            }
            Spacer()
            if pageCount > 0 {
                Text("\(pageCount)")
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Pal.docxBlue))
                    .accessibilityIdentifier("cameraPageCount")
            }
        }
        .padding(8)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            Text(pageCount == 0 ? "Tap the shutter to capture a page" : "Tap shutter for more pages, or ✓ to finish")
                .font(.system(size: 12))
                .foregroundStyle(Color.white)
                .accessibilityIdentifier("cameraHint")
            HStack(spacing: 28) {
                Button { capture() } label: {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 78, height: 78)
                        .overlay(Circle().stroke(Pal.docxBlue, lineWidth: 4))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Shutter")
                .accessibilityIdentifier("cameraShutter")
                if pageCount > 0 {
                    Button { app.screen = .scanResult } label: {
                        Circle()
                            .fill(Pal.docxBlue)
                            .frame(width: 56, height: 56)
                            .overlay(Image(systemName: "checkmark").font(.system(size: 20, weight: .medium)).foregroundStyle(Color.white))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Done")
                    .accessibilityIdentifier("cameraDone")
                }
            }
        }
        .padding(28)
    }

    private func capture() {
        if LaunchSetup.sampleScan {
            if let url = ScanEngine.saveJPEG(ScanEngine.samplePage(pageCount + 1), prefix: "cap") { captured(url) }
            return
        }
        camera.capture { data in
            let url = AppPaths.temporaryFile("cap_\(UUID().uuidString).jpg")
            do {
                try data.write(to: url, options: .atomic)
                captured(url)
            } catch {
                app.showToast("Capture failed: \(error.localizedDescription)")
            }
        }
    }

    private func captured(_ url: URL) {
        vm.onCaptured(url)
        app.screen = .cropScan
    }
}
