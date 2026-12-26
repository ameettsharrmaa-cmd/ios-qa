import SwiftUI
import AVFoundation
import UIKit

@MainActor
struct QrScanView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays

    @State private var hasPermission = false
    @State private var permissionDenied = false
    @State private var result: String?

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "QR scanner", onBack: { router.pop() })
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .screenFrame()
        .onAppear { checkPermission() }
    }

    @ViewBuilder
    private var content: some View {
        if let result {
            QrResultCard(value: result, onScanAgain: { scanAgain() })
        } else if LaunchSetup.denyCamera {
            deniedView
        } else if LaunchSetup.sampleScan {
            samplePreview
        } else if hasPermission {
            QrCameraPreview { code in
                if result == nil { result = code }
            }
            .accessibilityIdentifier("qrCamera")
        } else if permissionDenied {
            deniedView
        }
    }

    private var deniedView: some View {
            VStack(spacing: 12) {
                Text("Camera permission is required to scan QR codes.")
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurface)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("qrDeniedText")
                Button("Grant permission") { grantPermission() }
                    .buttonStyle(FilledButtonStyle())
                    .accessibilityIdentifier("qrGrant")
            }
            .padding(24)
    }

    /// Stands in for the camera with `-sampleScan`: the simulator has none.
    private var samplePreview: some View {
        Color.black
            .overlay {
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 96))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
            .accessibilityElement()
            .accessibilityLabel("Camera preview")
            .accessibilityIdentifier("qrSamplePreview")
            .task {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { return }
                if result == nil { result = SampleContent.qrPayload }
            }
    }

    private func scanAgain() {
        result = nil
    }

    private func checkPermission() {
        if LaunchSetup.sampleScan || LaunchSetup.denyCamera { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            hasPermission = true
            permissionDenied = false
        case .notDetermined:
            requestPermission()
        default:
            hasPermission = false
            permissionDenied = true
        }
    }

    private func requestPermission() {
        Task { @MainActor in
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            hasPermission = granted
            permissionDenied = !granted
        }
    }

    /// iOS asks only once. After a refusal the switch is in the Settings app.
    private func grantPermission() {
        if LaunchSetup.noExternal || LaunchSetup.denyCamera {
            overlays.showToast("Opening \(UIApplication.openSettingsURLString)")
        } else if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            requestPermission()
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }
}

@MainActor
struct QrResultCard: View {
    let value: String
    let onScanAgain: () -> Void
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scanned code")
                    .font(Typo.labelMedium)
                    .foregroundStyle(Palette.onSurface)
                Text(value)
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurface)
                    .accessibilityIdentifier("qrValue")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardSurface()
            HStack(spacing: 12) {
                Button("Copy") { overlays.copyToClipboard(value) }
                    .buttonStyle(OutlinedButtonStyle())
                    .accessibilityIdentifier("qrCopy")
                Button("Share") { overlays.share = ShareUtils.textRequest(value) }
                    .buttonStyle(OutlinedButtonStyle())
                    .accessibilityIdentifier("qrShare")
                if ShareUtils.isWebURL(value) {
                    Button("Open") { overlays.openURL(value) }
                        .buttonStyle(FilledButtonStyle())
                        .accessibilityIdentifier("qrOpen")
                }
            }
            .padding(.top, 16)
            Button("Scan again", action: onScanAgain)
                .buttonStyle(WideOutlinedButtonStyle())
                .padding(.top, 12)
                .accessibilityIdentifier("qrScanAgain")
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A view whose layer shows the camera.
final class QrPreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer? { layer as? AVCaptureVideoPreviewLayer }
}

/// Live camera preview that reports the first readable code.
struct QrCameraPreview: UIViewRepresentable {
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> QrPreviewView {
        let view = QrPreviewView()
        view.backgroundColor = .black
        view.previewLayer?.videoGravity = .resizeAspectFill
        view.previewLayer?.session = context.coordinator.session
        context.coordinator.start()
        return view
    }

    func updateUIView(_ view: QrPreviewView, context: Context) {}

    static func dismantleUIView(_ view: QrPreviewView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        let session = AVCaptureSession()
        private let onCode: (String) -> Void
        private let queue = DispatchQueue(label: "scanly.qr.session")
        private let wanted: [AVMetadataObject.ObjectType] = [
            .qr, .aztec, .dataMatrix, .pdf417, .ean13, .ean8, .upce, .code128, .code39, .code93, .itf14,
        ]

        init(onCode: @escaping (String) -> Void) {
            self.onCode = onCode
        }

        func start() {
            queue.async { [weak self] in
                self?.configureAndRun()
            }
        }

        private func configureAndRun() {
            if session.inputs.isEmpty {
                guard let device = AVCaptureDevice.default(for: .video),
                      let input = try? AVCaptureDeviceInput(device: device),
                      session.canAddInput(input) else { return }
                session.beginConfiguration()
                session.addInput(input)
                let output = AVCaptureMetadataOutput()
                if session.canAddOutput(output) {
                    session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                    let available = output.availableMetadataObjectTypes
                    output.metadataObjectTypes = wanted.filter { available.contains($0) }
                }
                session.commitConfiguration()
            }
            if !session.isRunning { session.startRunning() }
        }

        func stop() {
            queue.async { [session] in
                if session.isRunning { session.stopRunning() }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            for object in metadataObjects {
                guard let code = object as? AVMetadataMachineReadableCodeObject, let value = code.stringValue else { continue }
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
                onCode(value)
                return
            }
        }
    }
}
