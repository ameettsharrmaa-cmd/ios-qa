import AVFoundation
import Foundation
import Speech

/// Live speech to text for the Dictate screen. Records no audio. Recognition stays on the device:
/// when the iPhone cannot do that for its language, dictation is reported as unavailable.
@MainActor
final class DictationController: ObservableObject {
    enum Stage {
        case preparing, denied, unavailable, idle, listening
    }

    static let mockSentence = "I am calm, focused and ready for today"

    @Published private(set) var stage: Stage = .preparing
    @Published private(set) var permanentlyDenied = false
    /// Finished phrases joined together.
    @Published private(set) var finalText = ""
    /// The phrase being spoken now.
    @Published private(set) var partial = ""

    private let mock: Bool
    private var started = false
    /// True once Stop is tapped, so a restart cannot fight the stop.
    private var stopping = false
    /// Results from an older session are ignored.
    private var session = 0
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let engine = AVAudioEngine()
    private var tapInstalled = false
    private var mockFeed: Task<Void, Never>?

    init(mock: Bool = LaunchSetup.mockSpeech) {
        self.mock = mock
    }

    /// Everything recognised so far.
    var display: String { DictationController.join(finalText, partial) }

    static func join(_ a: String, _ b: String) -> String {
        [a, b]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: Permissions

    func setup() async {
        guard !started else { return }
        started = true
        await prepare()
    }

    func retry() async {
        stage = .preparing
        await prepare()
    }

    private func prepare() async {
        let mic = await Permissions.requestMic(mock: mock)
        guard mic == .granted else {
            permanentlyDenied = mic == .permanentlyDenied
            stage = .denied
            return
        }
        if mock {
            stage = .idle
            return
        }
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { answer in
                continuation.resume(returning: answer)
            }
        }
        guard status == .authorized else {
            // Speech recognition is asked once too; after a "no" only Settings can change it.
            permanentlyDenied = true
            stage = .denied
            return
        }
        let made = SFSpeechRecognizer()
        recognizer = made
        let usable: Bool = (made?.isAvailable ?? false) && (made?.supportsOnDeviceRecognition ?? false)
        stage = usable ? .idle : .unavailable
    }

    // MARK: Listening

    func start() {
        guard stage == .idle else { return }
        stopping = false
        stage = .listening
        if mock {
            feedMock()
            return
        }
        if !beginSession() {
            stage = .unavailable
        }
    }

    /// Stops listening and returns the text. Empty text puts the screen back to idle for another try.
    func stop() -> String {
        stopping = true
        mockFeed?.cancel()
        mockFeed = nil
        endSession()
        let text = display
        if text.isEmpty {
            finalText = ""
            partial = ""
            stopping = false
            if stage == .listening { stage = .idle }
        }
        return text
    }

    /// Lets go of the microphone when the screen closes.
    func cancel() {
        stopping = true
        mockFeed?.cancel()
        mockFeed = nil
        endSession()
    }

    private func beginSession() -> Bool {
        guard let recognizer, recognizer.isAvailable else { return false }
        let audio = AVAudioSession.sharedInstance()
        do {
            try audio.setCategory(.record, mode: .measurement)
            try audio.setActive(true, options: [.notifyOthersOnDeactivation])
        } catch {
            return false
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // A device without an input reports an empty format; installing a tap on it would crash.
        guard format.sampleRate > 0, format.channelCount > 0 else { return false }

        let made = SFSpeechAudioBufferRecognitionRequest()
        made.shouldReportPartialResults = true
        made.requiresOnDeviceRecognition = true
        made.taskHint = .dictation
        request = made

        if tapInstalled { input.removeTap(onBus: 0) }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            made.append(buffer)
        }
        tapInstalled = true
        engine.prepare()
        do {
            try engine.start()
        } catch {
            endSession()
            return false
        }

        session += 1
        let current = session
        task = recognizer.recognitionTask(with: made) { [weak self] result, error in
            let words: String? = result?.bestTranscription.formattedString
            let isFinal: Bool = result?.isFinal ?? false
            let ended: Bool = isFinal || error != nil
            Task { @MainActor [weak self] in
                self?.handle(words: words, isFinal: isFinal, ended: ended, session: current)
            }
        }
        return true
    }

    private func endSession() {
        if engine.isRunning { engine.stop() }
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
        if !mock {
            try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }

    private func handle(words: String?, isFinal: Bool, ended: Bool, session: Int) {
        guard session == self.session, stage == .listening, !stopping else { return }
        if let words {
            if isFinal {
                finalText = DictationController.join(finalText, words)
                partial = ""
            } else {
                partial = words
            }
        }
        // The recogniser ends a session by itself after a pause. While the user is still
        // dictating, start another so the text keeps growing until Stop.
        if ended { restart() }
    }

    private func restart() {
        // Keeps a phrase that was still in progress.
        if !partial.isEmpty {
            finalText = DictationController.join(finalText, partial)
            partial = ""
        }
        endSession()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, self.stage == .listening, !self.stopping else { return }
            if !self.beginSession() { self.stage = .idle }
        }
    }

    // MARK: Mock

    private func feedMock() {
        let words = DictationController.mockSentence.split(separator: " ").map { String($0) }
        mockFeed = Task { @MainActor [weak self] in
            var spoken: [String] = []
            for word in words {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
                spoken.append(word)
                self?.partial = spoken.joined(separator: " ")
            }
        }
    }
}
