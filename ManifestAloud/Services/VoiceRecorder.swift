import AVFoundation
import Foundation
import UIKit

/// Outcome of asking for the microphone.
enum MicPermission {
    case granted, denied, permanentlyDenied
}

enum Permissions {
    /// Asks for the microphone. iOS asks only once: after a "no" the answer can change only in Settings.
    /// `mock`: nothing is asked, because the microphone is not used.
    static func requestMic(mock: Bool = false) async -> MicPermission {
        if LaunchSetup.denyMic { return .denied }
        if mock { return .granted }
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return .granted
        case .denied:
            return .permanentlyDenied
        case .undetermined:
            let allowed: Bool = await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
            return allowed ? .granted : .denied
        @unknown default:
            return .denied
        }
    }

    @MainActor
    static func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Records one voice affirmation: no time limit, pause and resume. The recorder owns the microphone alone.
@MainActor
final class VoiceRecorder: ObservableObject {
    enum Stage {
        case preparing, denied, recording, finishing
    }

    @Published private(set) var stage: Stage = .preparing
    @Published private(set) var paused = false
    @Published private(set) var elapsedMs = 0
    @Published private(set) var permanentlyDenied = false

    private let mock: Bool
    private var recorder: AVAudioRecorder?
    private var fileURL: URL?
    private var ticker: Timer?
    /// Time recorded before the current run (pauses excluded).
    private var banked: TimeInterval = 0
    private var runStart: Date?
    private var started = false

    init(mock: Bool = LaunchSetup.mockRecorder) {
        self.mock = mock
    }

    deinit {
        ticker?.invalidate()
        recorder?.stop()
        // Drops the temporary file if it was never saved (a saved one has already been moved).
        if let fileURL { try? FileManager.default.removeItem(at: fileURL) }
    }

    /// Asks for the microphone and starts recording at once.
    func setup() async {
        guard !started else { return }
        started = true
        await begin()
    }

    func retry() async {
        stage = .preparing
        await begin()
    }

    private func begin() async {
        let permission = await Permissions.requestMic(mock: mock)
        guard permission == .granted else {
            permanentlyDenied = permission == .permanentlyDenied
            stage = .denied
            return
        }
        let ext = mock ? "wav" : "m4a"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString.lowercased()).\(ext)")
        fileURL = url
        if !mock { startRecorder(at: url) }
        banked = 0
        runStart = Date()
        elapsedMs = 0
        paused = false
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        stage = .recording
    }

    private func startRecorder(at url: URL) {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
        try? session.setActive(true)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
        ]
        let made = try? AVAudioRecorder(url: url, settings: settings)
        made?.record()
        recorder = made
    }

    private var measured: TimeInterval {
        var total = banked
        if let runStart { total += Date().timeIntervalSince(runStart) }
        return total
    }

    private func tick() {
        elapsedMs = Int(measured * 1000)
    }

    func togglePause() {
        guard stage == .recording else { return }
        if paused {
            recorder?.record()
            runStart = Date()
        } else {
            recorder?.pause()
            banked = measured
            runStart = nil
        }
        paused.toggle()
    }

    /// Stops and returns the recorded file with its measured length.
    func stop() -> (url: URL, durationMs: Int)? {
        guard stage == .recording, let fileURL else { return nil }
        stage = .finishing
        ticker?.invalidate()
        ticker = nil
        let durationMs = Int(measured * 1000)
        banked = measured
        runStart = nil
        elapsedMs = durationMs
        if mock {
            let seconds: Double = min(max(Double(durationMs) / 1000, 0.5), 20)
            try? ToneWriter.wav(seconds: seconds).write(to: fileURL)
        } else {
            recorder?.stop()
            recorder = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
        return (fileURL, durationMs)
    }
}
