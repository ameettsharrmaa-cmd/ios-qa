import AVFoundation
import SwiftUI
import Vision

/// The camera of the scanner. It shows where it sees the paper and takes one photo per tap.
final class ScanCamera: NSObject, ObservableObject {
    enum State { case starting, ready, denied, failed }
    @Published private(set) var state = State.starting
    /// Corners of the paper in the camera's own coordinates; empty = none seen.
    @Published private(set) var outline: [CGPoint] = []
    @Published private(set) var shooting = false
    @Published var flash = false

    let session = AVCaptureSession()
    private let photos = AVCapturePhotoOutput()
    private let frames = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "scan.camera")
    private let looking = DispatchQueue(label: "scan.paper")
    private var built = false
    private var lastLook = Date.distantPast
    private var onPhoto: ((UIImage?) -> Void)?

    /// Stands in for the camera in screen tests.
    static var isPretend: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-sampleCamera")
        #else
        return false
        #endif
    }

    private static var device: AVCaptureDevice? { AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) }
    static var isAvailable: Bool { isPretend || device != nil }

    func start() {
        if Self.isPretend { state = .ready; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { allowed in
                DispatchQueue.main.async { if allowed { self.run() } else { self.state = .denied } }
            }
        default: state = .denied
        }
    }

    func stop() {
        queue.async { if self.session.isRunning { self.session.stopRunning() } }
    }

    private func run() {
        queue.async {
            if !self.built { self.built = self.build() }
            if self.built, !self.session.isRunning { self.session.startRunning() }
            let works = self.built
            DispatchQueue.main.async { self.state = works ? .ready : .failed }
        }
    }

    private func build() -> Bool {
        guard let device = Self.device, let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(photos) else { return false }
        session.addInput(input)
        session.addOutput(photos)
        if let upright = photos.connection(with: .video), upright.isVideoRotationAngleSupported(90) { upright.videoRotationAngle = 90 }
        frames.alwaysDiscardsLateVideoFrames = true
        frames.setSampleBufferDelegate(self, queue: looking)
        if session.canAddOutput(frames) { session.addOutput(frames) } // without it only the outline is missing
        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            device.unlockForConfiguration()
        }
        return true
    }

    /// Takes one photo. Nil = that failed.
    func shoot(_ done: @escaping (UIImage?) -> Void) {
        guard state == .ready, !shooting else { return }
        shooting = true
        #if DEBUG
        if Self.isPretend {
            shooting = false
            done(ScanWork.samplePhoto)
            return
        }
        #endif
        onPhoto = done
        let wantsFlash = flash
        queue.async {
            guard self.session.isRunning, self.photos.connection(with: .video)?.isActive == true else { self.deliver(nil); return }
            let settings = AVCapturePhotoSettings()
            if self.photos.supportedFlashModes.contains(.on) { settings.flashMode = wantsFlash ? .on : .off }
            self.photos.capturePhoto(with: settings, delegate: self)
        }
    }

    private func deliver(_ photo: UIImage?) {
        DispatchQueue.main.async {
            self.shooting = false
            let done = self.onPhoto
            self.onPhoto = nil
            done?(photo)
        }
    }
}

extension ScanCamera: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        deliver(error == nil ? photo.fileDataRepresentation().flatMap { UIImage(data: $0) } : nil)
    }
}

extension ScanCamera: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput buffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard Date().timeIntervalSince(lastLook) > 0.2, let pixels = CMSampleBufferGetImageBuffer(buffer) else { return }
        lastLook = Date()
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cvPixelBuffer: pixels, options: [:]).perform([request])
        let found = ScanWork.corners(request.results?.first)?.points ?? []
        DispatchQueue.main.async { self.outline = found }
    }
}

/// The live picture with a frame around the paper.
private struct CameraPicture: UIViewRepresentable {
    let session: AVCaptureSession
    let outline: [CGPoint]

    final class Screen: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
        let frameLayer = CAShapeLayer()
        override func layoutSubviews() {
            super.layoutSubviews()
            frameLayer.frame = bounds
        }
    }

    func makeUIView(context: Context) -> Screen {
        let view = Screen()
        view.backgroundColor = .black
        view.preview?.session = session
        view.preview?.videoGravity = .resizeAspectFill
        view.frameLayer.fillColor = UIColor.systemRed.withAlphaComponent(0.16).cgColor
        view.frameLayer.strokeColor = UIColor.systemRed.cgColor
        view.frameLayer.lineWidth = 3
        view.frameLayer.lineJoin = .round
        view.layer.addSublayer(view.frameLayer)
        return view
    }

    func updateUIView(_ view: Screen, context: Context) {
        guard let preview = view.preview else { return }
        if let connection = preview.connection, connection.isVideoRotationAngleSupported(90), connection.videoRotationAngle != 90 {
            connection.videoRotationAngle = 90
        }
        let path = UIBezierPath()
        for (i, point) in outline.enumerated() {
            let p = preview.layerPointConverted(fromCaptureDevicePoint: point)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        if !outline.isEmpty { path.close() }
        view.frameLayer.path = path.cgPath
    }
}

/// Camera screen: one big button. The photo goes straight to the page with all its choices.
struct ScanCameraView: View {
    let onPhoto: (UIImage) -> Void
    let onClose: () -> Void
    @StateObject private var camera = ScanCamera()
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch camera.state {
            case .denied:
                message("LucyPDF may not use the camera", "Allow the camera in Settings to scan paper.") {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(KitPrimaryButtonStyle())
                }
            case .failed:
                message("The camera did not start", "Close this screen and try again.") { EmptyView() }
            case .starting, .ready:
                CameraPicture(session: camera.session, outline: camera.outline).ignoresSafeArea()
            }
            VStack {
                HStack {
                    round("xmark", "Close camera", id: "scanClose", action: onClose)
                    Spacer()
                    if camera.state == .ready {
                        round(camera.flash ? "bolt.fill" : "bolt.slash", camera.flash ? "Flash on" : "Flash off", id: "scanFlash") { camera.flash.toggle() }
                    }
                }
                Spacer()
                if camera.state == .ready {
                    Text("Hold the iPhone over the page")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(.black.opacity(0.45), in: Capsule())
                        .padding(.bottom, 14)
                    Button(action: shoot) {
                        Circle().fill(.white).frame(width: 66, height: 66)
                            .padding(5)
                            .overlay(Circle().stroke(.white, lineWidth: 4))
                            .opacity(camera.shooting ? 0.4 : 1)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(camera.shooting)
                    .accessibilityLabel("Take photo")
                    .accessibilityIdentifier("scanShutter")
                    .padding(.bottom, 20)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
        }
        .statusBarHidden()
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in camera.start() }
        .alert("The photo was not taken", isPresented: $failed) { Button("Try Again", role: .cancel) {} }
    }

    private func shoot() {
        Haptics.tap()
        camera.shoot { photo in
            if let photo { onPhoto(photo) } else { failed = true }
        }
    }

    private func round(_ icon: String, _ label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(.black.opacity(0.45), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private func message<More: View>(_ title: String, _ text: String, @ViewBuilder more: () -> More) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "camera").font(.largeTitle).accessibilityHidden(true)
            Text(title).font(.title3.bold())
            Text(text).font(.subheadline)
            more().padding(.top, 8)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
        .padding(32)
    }
}
