import AVFoundation
import Foundation

/// Rough plant-light categories. Phone cameras measure reflected light, so this is an estimate.
enum LightLevel: String, CaseIterable, Identifiable {
    case low, medium, brightIndirect, direct

    var id: String { rawValue }

    var title: String {
        switch self {
        case .low: return "Low light"
        case .medium: return "Medium light"
        case .brightIndirect: return "Bright indirect"
        case .direct: return "Direct sun"
        }
    }

    var detail: String {
        switch self {
        case .low: return "Good for snake plant, ZZ plant, pothos and cast iron plant."
        case .medium: return "Suits most foliage plants such as philodendron, peace lily and calathea."
        case .brightIndirect: return "Ideal for monstera, fiddle-leaf fig, ferns and most tropical plants."
        case .direct: return "Best for cacti, succulents, aloe and jade. Many tropical leaves may scorch."
        }
    }

    var symbol: String {
        switch self {
        case .low: return "moon.fill"
        case .medium: return "cloud.sun.fill"
        case .brightIndirect: return "sun.max"
        case .direct: return "sun.max.fill"
        }
    }

    /// Thresholds in approximate lux (roughly 250 / 1,000 / 2,500 foot-candles).
    static func classify(lux: Double) -> LightLevel {
        if lux < 2_500 { return .low }
        if lux < 10_000 { return .medium }
        if lux < 25_000 { return .brightIndirect }
        return .direct
    }

    /// Scene brightness from exposure settings: EV100 = log2(N²/t) − log2(ISO/100),
    /// then lux ≈ 2.5 × 2^EV100 (a common reflected-light calibration).
    static func estimateLux(aperture: Double, exposureSeconds: Double, iso: Double) -> Double {
        guard aperture > 0, exposureSeconds > 0, iso > 0 else { return 0 }
        let ev100 = log2((aperture * aperture) / exposureSeconds) - log2(iso / 100)
        return 2.5 * pow(2, ev100)
    }
}

/// Reads the back camera's auto-exposure values to estimate light where the phone points.
@MainActor
final class LightMeter: ObservableObject {
    enum Status: Equatable { case idle, running, denied, unavailable }

    @Published private(set) var status: Status = .idle
    @Published private(set) var lux: Double = 0
    @Published private(set) var level: LightLevel = .low

    let session = AVCaptureSession()
    private var device: AVCaptureDevice?
    private var timer: Timer?
    private var configured = false
    private let queue = DispatchQueue(label: "plantid.lightmeter")

    func start() async {
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            status = .unavailable
            return
        }
        var allowed = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            allowed = await AVCaptureDevice.requestAccess(for: .video)
        }
        guard allowed else { status = .denied; return }

        if !configured {
            session.beginConfiguration()
            session.sessionPreset = .low
            if let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) {
                session.addInput(input)
            }
            session.commitConfiguration()
            if (try? camera.lockForConfiguration()) != nil {
                if camera.isExposureModeSupported(.continuousAutoExposure) {
                    camera.exposureMode = .continuousAutoExposure
                }
                camera.unlockForConfiguration()
            }
            configured = true
        }
        device = camera
        let s = session
        queue.async { if !s.isRunning { s.startRunning() } }
        status = .running
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
        if status == .running { status = .idle }
    }

    private func sample() {
        guard let device else { return }
        let seconds = CMTimeGetSeconds(device.exposureDuration)
        let value = LightLevel.estimateLux(aperture: Double(device.lensAperture),
                                           exposureSeconds: seconds,
                                           iso: Double(device.iso))
        guard value.isFinite, value > 0 else { return }
        // Smooth jitter from auto-exposure hunting.
        lux = lux == 0 ? value : lux * 0.7 + value * 0.3
        level = LightLevel.classify(lux: lux)
    }
}
