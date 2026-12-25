import Foundation
import AVFoundation
import Speech
import UIKit

/// Live speech-to-text: AVAudioEngine microphone tap → SFSpeechAudioBufferRecognitionRequest.
/// Recognition runs on-device whenever the recognizer supports it. `-mockSpeech` feeds a canned transcript.
@MainActor
final class LiveTranscriber {

    enum Failure: LocalizedError {
        case notAuthorized, unavailable, noMicrophone

        var errorDescription: String? {
            switch self {
            case .notAuthorized: return "Allow Microphone and Speech Recognition for SayNeat in Settings to dictate."
            case .unavailable: return "Speech recognition isn't available right now. Please try again in a moment."
            case .noMicrophone: return "No microphone is available."
            }
        }
    }

    nonisolated static let mockTranscript = "um so I wanted to like, follow up on the launch. Let's meet at 5 no wait 6 on Thursday. First, book the room. Second, send the invites and third, order lunch you know."

    var onUpdate: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    /// Listening is over without a tap: a phone call, the app went to the background, or recognition stopped.
    var onEnded: (() -> Void)?
    /// Why recognition stopped, when it wasn't just silence.
    private(set) var failure: Failure?
    let isMock: Bool

    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var joiner = TranscriptJoiner()
    private var gotFinal = false
    /// Late answers from an earlier recording are ignored.
    private var runID = 0
    private var observers: [NSObjectProtocol] = []
    private var mockTask: Task<Void, Never>?

    init(mock: Bool) {
        isMock = mock
    }

    // MARK: Permissions

    nonisolated static func requestPermissions() async -> Bool {
        let speech: Bool = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { status in
                cont.resume(returning: status == .authorized)
            }
        }
        guard speech else { return false }
        return await AVAudioApplication.requestRecordPermission()
    }

    nonisolated static var permissionsGranted: Bool {
        SFSpeechRecognizer.authorizationStatus() == .authorized
            && AVAudioApplication.shared.recordPermission == .granted
    }

    // MARK: Session

    func start(contextualStrings: [String]) throws {
        joiner = TranscriptJoiner()
        gotFinal = false
        failure = nil
        runID += 1
        let run = runID
        if isMock {
            startMock()
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else { throw Failure.unavailable }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw Failure.noMicrophone // for example during a phone call
        }

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.taskHint = .dictation
        req.contextualStrings = contextualStrings
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        request = req

        // A new engine each time: an old one can keep the format of headphones that are gone.
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw Failure.noMicrophone }
        input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.makeTap(request: req, owner: self))
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw Failure.noMicrophone
        }
        audioEngine = engine
        watchForInterruptions(run: run)
        task = recognizer.recognitionTask(with: req, resultHandler: Self.makeHandler(owner: self, run: run))
    }

    /// Stops listening and returns the final transcript.
    func stop() async -> String {
        if isMock {
            mockTask?.cancel()
            mockTask = nil
            onUpdate?(Self.mockTranscript)
            return Self.mockTranscript
        }
        stopAudio()
        var waited = 0
        while !gotFinal && waited < 20 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            waited += 1
        }
        task?.cancel()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        return joiner.text
    }

    func cancel() {
        runID += 1
        mockTask?.cancel()
        mockTask = nil
        stopAudio()
        task?.cancel()
        task = nil
        request = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func stopAudio() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        guard let engine = audioEngine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        request?.endAudio()
    }

    /// A call, Siri, unplugged headphones or another app stop the microphone without telling the recognizer.
    private func watchForInterruptions(run: Int) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
                let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                guard type == AVAudioSession.InterruptionType.began.rawValue else { return }
                Task { @MainActor in self?.microphoneStopped(run: run) }
            },
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    // Small changes leave the engine running.
                    guard let self, self.audioEngine?.isRunning == false else { return }
                    self.microphoneStopped(run: run)
                }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.microphoneStopped(run: run) }
            },
        ]
    }

    private func microphoneStopped(run: Int) {
        guard run == runID, audioEngine != nil else { return }
        stopAudio()
        onEnded?()
    }

    // MARK: Callbacks (built outside the main actor: the audio and speech frameworks call them on their own queues)

    nonisolated private static func makeTap(request: SFSpeechAudioBufferRecognitionRequest,
                                            owner: LiveTranscriber) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        return { buffer, _ in
            request.append(buffer)
            let level = LiveTranscriber.level(of: buffer)
            Task { @MainActor in owner.receive(level: level) }
        }
    }

    nonisolated private static func makeHandler(owner: LiveTranscriber, run: Int) -> @Sendable (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        return { result, error in
            let text = result?.bestTranscription.formattedString
            let endsUtterance = result?.speechRecognitionMetadata != nil
            let isDone = error != nil || (result?.isFinal ?? false)
            // 1110: nothing was said. That is not a fault.
            let failed = error.map { ($0 as NSError).code != 1110 } ?? false
            Task { @MainActor in
                owner.receive(text: text, endsUtterance: endsUtterance, isDone: isDone, failed: failed, run: run)
            }
        }
    }

    private func receive(level: Float) {
        onLevel?(level)
    }

    private func receive(text: String?, endsUtterance: Bool, isDone: Bool, failed: Bool, run: Int) {
        guard run == runID else { return }
        if let text, !text.isEmpty {
            joiner.update(text, endsUtterance: endsUtterance)
            onUpdate?(joiner.text)
        }
        guard isDone else { return }
        gotFinal = true
        if failed { failure = .unavailable }
        microphoneStopped(run: run) // does nothing after a tap on stop
    }

    /// RMS of the first channel mapped to 0…1 (-50 dB floor). Pure.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        let samples = data[0]
        var sum: Float = 0
        for i in 0..<n {
            let s = samples[i]
            sum += s * s
        }
        let rms = (sum / Float(n)).squareRoot()
        let db = 20 * log10(max(rms, 0.000_001))
        return normalized(db: db)
    }

    nonisolated static func normalized(db: Float) -> Float {
        let floor: Float = -50
        guard db > floor else { return 0 }
        return min(1, (db - floor) / -floor)
    }

    // MARK: Mock

    private func startMock() {
        let words = Self.mockTranscript.split(separator: " ").map(String.init)
        mockTask = Task { [weak self] in
            var shown: [String] = []
            for (i, w) in words.enumerated() {
                try? await Task.sleep(nanoseconds: 60_000_000)
                if Task.isCancelled { return }
                shown.append(w)
                let wave = Float(abs(sin(Double(i) * 0.7)))
                self?.receive(level: 0.25 + 0.7 * wave)
                self?.onUpdate?(shown.joined(separator: " "))
            }
        }
    }
}
