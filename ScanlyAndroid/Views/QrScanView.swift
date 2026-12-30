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
            topBar
            Text(result == nil ? "Point the camera at a QR code" : "Code found")
                .font(Typo.bodySmall)
                .foregroundStyle(Palette.line)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
                .padding(.horizontal, Metrics.side)
                .accessibilityIdentifier("qrHint")
            Spacer(minLength: 12)
            scanFrame
            statusPill
                .padding(.top, 14)
            Spacer(minLength: 12)
            if let result {
                QrResultCard(value: result, onScanAgain: { scanAgain() })
                    .padding(.horizontal, 16)
                    .padding(.bottom, 12)
            }
        }
        .screenFrame(Palette.night)
        .statusBarHidden(true)
        .onAppear { checkPermission() }
    }

    /// Dark top bar: round close button, title in the middle.
    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                router.pop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 44, height: 44)
                    .background(Palette.nightCard, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("backButton")
            Text("QR scanner")
                .font(Typo.barTitle)
                .foregroundStyle(Color.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("screenTitle")
            Color.clear
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .frame(minHeight: 48)
    }

    /// The square the camera shows in, with the blue corners of the design over it.
    private var scanFrame: some View {
        let shape = RoundedRectangle(cornerRadius: 30, style: .continuous)
        return ZStack {
            Palette.nightPanel
            content
        }
        .clipShape(shape)
        .overlay {
            QrCorners()
                .stroke(Palette.blueBright, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay {
            if result == nil && !refused {
                Capsule()
                    .fill(Palette.blueSky)
                    .frame(height: 3)
                    .padding(.horizontal, 26)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .frame(maxWidth: 268, maxHeight: 268)
        .padding(.horizontal, 40)
    }

    private var refused: Bool {
        LaunchSetup.denyCamera || (!LaunchSetup.sampleScan && !hasPermission && permissionDenied)
    }

    private var statusPill: some View {
        let found: Bool = result != nil
        let text: String = found ? "Code detected" : (refused ? "Camera is off" : "Looking for a code")
        return HStack(spacing: 8) {
            Circle()
                .fill(found ? Palette.green : Palette.faint)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(text)
                .font(Typo.metaStrong)
                .foregroundStyle(Color.white)
                .accessibilityIdentifier("qrStatus")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 34)
        .background(Palette.nightCard, in: Capsule())
    }

    @ViewBuilder
    private var content: some View {
        if result != nil {
            Image(systemName: "qrcode")
                .font(.system(size: 96))
                .foregroundStyle(Color.white.opacity(0.85))
                .accessibilityHidden(true)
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
        VStack(spacing: 14) {
            Text("Camera permission is required to scan QR codes.")
                .font(Typo.rowLabel)
                .foregroundStyle(Color.white)
                .multilineTextAlignment(.center)
                .accessibilityIdentifier("qrDeniedText")
            Button("Grant permission") { grantPermission() }
                .buttonStyle(PrimaryButtonStyle(height: 46, radius: 16, font: Typo.buttonSmall))
                .accessibilityIdentifier("qrGrant")
        }
        .padding(24)
    }

    /// Stands in for the camera with `-sampleScan`: the simulator has none.
    private var samplePreview: some View {
        Palette.nightPanel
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

/// The four rounded corners of the scan frame.
struct QrCorners: Shape {
    func path(in rect: CGRect) -> Path {
        let inset: CGFloat = 4
        let box = rect.insetBy(dx: inset, dy: inset)
        let radius: CGFloat = min(30, box.width / 4)
        let arm: CGFloat = min(20, box.width / 6)
        var path = Path()
        // Top left.
        path.move(to: CGPoint(x: box.minX, y: box.minY + radius + arm))
        path.addLine(to: CGPoint(x: box.minX, y: box.minY + radius))
        path.addArc(center: CGPoint(x: box.minX + radius, y: box.minY + radius), radius: radius,
                    startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        path.addLine(to: CGPoint(x: box.minX + radius + arm, y: box.minY))
        // Top right.
        path.move(to: CGPoint(x: box.maxX - radius - arm, y: box.minY))
        path.addLine(to: CGPoint(x: box.maxX - radius, y: box.minY))
        path.addArc(center: CGPoint(x: box.maxX - radius, y: box.minY + radius), radius: radius,
                    startAngle: .degrees(270), endAngle: .degrees(0), clockwise: false)
        path.addLine(to: CGPoint(x: box.maxX, y: box.minY + radius + arm))
        // Bottom right.
        path.move(to: CGPoint(x: box.maxX, y: box.maxY - radius - arm))
        path.addLine(to: CGPoint(x: box.maxX, y: box.maxY - radius))
        path.addArc(center: CGPoint(x: box.maxX - radius, y: box.maxY - radius), radius: radius,
                    startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        path.addLine(to: CGPoint(x: box.maxX - radius - arm, y: box.maxY))
        // Bottom left.
        path.move(to: CGPoint(x: box.minX + radius + arm, y: box.maxY))
        path.addLine(to: CGPoint(x: box.minX + radius, y: box.maxY))
        path.addArc(center: CGPoint(x: box.minX + radius, y: box.maxY - radius), radius: radius,
                    startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        path.addLine(to: CGPoint(x: box.minX, y: box.maxY - radius - arm))
        return path
    }
}

/// The white card with the scanned value: Copy, Share, Open (links only) and Scan again.
@MainActor
struct QrResultCard: View {
    let value: String
    let onScanAgain: () -> Void
    @EnvironmentObject private var overlays: Overlays

    var body: some View {
        let isLink: Bool = ShareUtils.isWebURL(value)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                IconTile(systemName: isLink ? "link" : "qrcode", side: 44, radius: 14, iconSize: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isLink ? "Link found" : "Scanned code")
                        .font(Typo.metaStrong)
                        .foregroundStyle(Palette.ink2)
                    Text(value)
                        .font(Typo.heading)
                        .foregroundStyle(Palette.ink)
                        .lineLimit(4)
                        .multilineTextAlignment(.leading)
                        .accessibilityIdentifier("qrValue")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 10) {
                Button("Copy") { overlays.copyToClipboard(value) }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("qrCopy")
                Button("Share") { overlays.share = ShareUtils.textRequest(value) }
                    .buttonStyle(SoftButtonStyle())
                    .accessibilityIdentifier("qrShare")
                if isLink {
                    Button("Open") { overlays.openURL(value) }
                        .buttonStyle(PrimaryButtonStyle(height: 50, radius: 16, font: Typo.buttonSmall))
                        .accessibilityIdentifier("qrOpen")
                }
            }
            .padding(.top, 16)
            Button("Scan again", action: onScanAgain)
                .buttonStyle(SecondaryButtonStyle(height: 46, radius: 16))
                .padding(.top, 10)
                .accessibilityIdentifier("qrScanAgain")
        }
        .padding(18)
        .background(Palette.page, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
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
