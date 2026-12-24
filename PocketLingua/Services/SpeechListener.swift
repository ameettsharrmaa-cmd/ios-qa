import AVFoundation
import Speech
import UIKit

enum ListenFailure: LocalizedError {
    case microphoneDenied, speechDenied, noLanguage(String), noInput

    var errorDescription: String? {
        switch self {
        case .microphoneDenied: return "Allow the microphone in Settings to translate speech."
        case .speechDenied: return "Allow Speech Recognition in Settings to translate speech."
        case .noLanguage(let name): return "On-device speech isn't available for \(name) on this iPhone. You can type instead."
        case .noInput: return "The microphone isn't available right now."
        }
    }
}

/// Live speech to text. Recognition is always on-device: languages that would need a server are refused.
@MainActor
final class SpeechListener: ObservableObject {
    @Published private(set) var isListening = false
    /// Listening is over without a tap: a long silence, a phone call, or the app went to the background.
    @Published private(set) var ended = false
    @Published private(set) var text = ""
    @Published private(set) var levels: [CGFloat] = []

    static let barCount = 36
    private static var support: [String: Bool] = [:]

    /// Languages can be added in Settings while the app is open.
    static func checkMissingAgain() { support = support.filter { $0.value } }

    /// Whether this iPhone can recognise the language without a server.
    static func canListen(_ languageID: String) -> Bool {
        if AppFlags.mockTranslation { return ["en", "es", "hi"].contains(languageID) }
        if let known = support[languageID] { return known }
        let found = recognizer(for: languageID) != nil
        support[languageID] = found
        return found
    }

    private var audioEngine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var joiner = TranscriptJoiner()
    private var runID = 0
    /// The recognizer has sent its last words.
    private var recognizerDone = false
    private var observers: [NSObjectProtocol] = []

    func start(languageID: String, mockText: String? = nil) async throws {
        cancel()
        runID += 1
        let run = runID
        joiner = TranscriptJoiner()
        text = ""
        ended = false
        recognizerDone = false
        levels = []

        if AppFlags.mockTranslation {
            isListening = true
            levels = KitWaveform.shape(Self.barCount)
            text = mockText ?? (languageID == "es" ? "La estación está cerca." : "Where is the train station?")
            return
        }

        guard await AVAudioApplication.requestRecordPermission() else { throw ListenFailure.microphoneDenied }
        guard await Self.authorizeSpeech() else { throw ListenFailure.speechDenied }
        guard run == runID else { return } // the screen closed while iOS was asking
        guard let recognizer = Self.recognizer(for: languageID) else {
            throw ListenFailure.noLanguage(LanguageNames.name(languageID))
        }

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try session.setActive(true)
        } catch {
            throw ListenFailure.noInput // for example during a phone call
        }

        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw ListenFailure.noInput }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true

        Self.installTap(on: input, format: format, request: request) { [weak self] level in
            Task { @MainActor in self?.push(level, run: run) }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw ListenFailure.noInput
        }
        audioEngine = engine
        self.request = request
        isListening = true
        watchForInterruptions(run: run)
        task = Self.recognize(recognizer, request) { [weak self] text, endsUtterance, isDone in
            Task { @MainActor in self?.receive(text, endsUtterance: endsUtterance, isDone: isDone, run: run) }
        }
    }

    /// Stops the microphone, waits briefly for the last words and returns the text.
    func stop() async -> String {
        guard isListening else { return text }
        isListening = false
        if AppFlags.mockTranslation { return text }
        let run = runID
        stopAudio()
        for _ in 0..<20 {
            if recognizerDone || run != runID { break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard run == runID else { return "" }
        let result = text
        cleanUp()
        return result
    }

    func cancel() {
        runID += 1
        isListening = false
        stopAudio()
        cleanUp()
    }

    private func cleanUp() {
        task?.cancel()
        task = nil
        request = nil
    }

    private func stopAudio() {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        observers = []
        guard let engine = audioEngine else { return }
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        request?.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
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

    /// The screen then calls `stop()`, so the words heard so far are used.
    private func microphoneStopped(run: Int) {
        guard run == runID, isListening else { return }
        stopAudio()
        ended = true
    }

    private func push(_ level: CGFloat, run: Int) {
        guard run == runID, isListening else { return }
        levels.append(level)
        if levels.count > Self.barCount { levels.removeFirst(levels.count - Self.barCount) }
    }

    private func receive(_ newText: String?, endsUtterance: Bool, isDone: Bool, run: Int) {
        guard run == runID else { return }
        if let newText {
            joiner.update(newText, endsUtterance: endsUtterance)
            text = joiner.text
        }
        if isDone {
            recognizerDone = true
            ended = true
        }
    }

    // MARK: Framework callbacks run on background threads, so these helpers stay off the main actor.

    nonisolated private static func authorizeSpeech() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
    }

    nonisolated private static func recognizer(for id: String) -> SFSpeechRecognizer? {
        let codes = SFSpeechRecognizer.supportedLocales().map { $0.identifier(.bcp47) }.sorted()
        for code in LanguageMatch.ranked(id, in: codes) {
            if let recognizer = SFSpeechRecognizer(locale: Locale(identifier: code)),
               recognizer.supportsOnDeviceRecognition {
                return recognizer
            }
        }
        return nil
    }

    nonisolated private static func installTap(on input: AVAudioInputNode, format: AVAudioFormat,
                                               request: SFSpeechAudioBufferRecognitionRequest,
                                               onLevel: @escaping @Sendable (CGFloat) -> Void) {
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
            request.append(buffer)
            onLevel(level(of: buffer))
        }
    }

    nonisolated private static func recognize(_ recognizer: SFSpeechRecognizer,
                                              _ request: SFSpeechAudioBufferRecognitionRequest,
                                              onUpdate: @escaping @Sendable (String?, Bool, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let endsUtterance = result?.speechRecognitionMetadata != nil
            let isDone = error != nil || (result?.isFinal ?? false)
            onUpdate(text, endsUtterance, isDone)
        }
    }

    nonisolated private static func level(of buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for i in 0..<count { sum += channel[i] * channel[i] }
        let rms: Float = (sum / Float(count)).squareRoot()
        return normalized(rms: rms)
    }

    /// Loudness 0...1 with a -50 dB floor.
    nonisolated static func normalized(rms: Float) -> CGFloat {
        guard rms > 0 else { return 0 }
        let decibels: Float = 20 * log10(rms)
        let scaled: Float = (decibels + 50) / 50
        return CGFloat(min(max(scaled, 0), 1))
    }
}
