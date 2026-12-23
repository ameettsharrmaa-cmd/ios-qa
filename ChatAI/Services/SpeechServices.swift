import Foundation
import AVFoundation
import Speech

/// Dictation with the Speech framework. Uses on-device recognition when the device supports it.
@MainActor
final class VoiceInput: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var transcript = ""

    private let recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapInstalled = false
    private var words = DictationText()
    private var starting = false
    /// Goes up with every start and discard: words that arrive for an older one are ignored.
    private var session = 0

    /// Starts listening. Returns nil on success, or a message to show the user.
    func start() async -> String? {
        // A second tap while the permission question is open must not start twice.
        guard !starting, !isRecording else { return nil }
        starting = true
        defer { starting = false }
        session += 1
        let mine = session
        guard await Self.requestSpeechAuthorization() else {
            return "Allow Speech Recognition for Chat AI in Settings to use voice input."
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            return "Allow microphone access for Chat AI in Settings to use voice input."
        }
        guard let recognizer, recognizer.isAvailable else {
            return "Voice input isn't available right now."
        }
        guard mine == session else { return nil } // the chat was closed in the meantime
        transcript = ""
        words = DictationText()
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
            try audio.setActive(true, options: .notifyOthersOnDeactivation)
            // Without a working microphone (a call is active) the format is empty and a tap would crash.
            guard audioEngine.inputNode.outputFormat(forBus: 0).sampleRate > 0 else {
                try? audio.setActive(false, options: .notifyOthersOnDeactivation)
                return "The microphone is in use. Try again in a moment."
            }

            let newRequest = SFSpeechAudioBufferRecognitionRequest()
            newRequest.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                newRequest.requiresOnDeviceRecognition = true
            }
            Self.installTap(on: audioEngine.inputNode, request: newRequest)
            tapInstalled = true
            audioEngine.prepare()
            try audioEngine.start()
            request = newRequest
            task = Self.makeTask(recognizer: recognizer, request: newRequest) { [weak self] text, done in
                Task { @MainActor in
                    // The last words often arrive just after "Stop", so they still count.
                    guard let self, self.session == mine else { return }
                    if let text, !text.isEmpty {
                        self.words.update(text)
                        self.transcript = self.words.text
                    }
                    if done { self.stop() }
                }
            }
            isRecording = true
            return nil
        } catch {
            stop()
            return "Couldn't start the microphone."
        }
    }

    func stop() {
        if audioEngine.isRunning { audioEngine.stop() }
        if tapInstalled {
            audioEngine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        request?.endAudio()
        request = nil
        task?.finish()
        task = nil
        if isRecording {
            isRecording = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    /// Stops and drops words that are still on their way: the message was sent or the chat closed.
    func discard() {
        session += 1
        stop()
    }

    // Audio and recognition callbacks run off the main thread, so they are built in nonisolated helpers.
    private nonisolated static func installTap(on node: AVAudioInputNode, request: SFSpeechAudioBufferRecognitionRequest) {
        let format = node.outputFormat(forBus: 0)
        node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            request.append(buffer)
        }
    }

    private nonisolated static func makeTask(recognizer: SFSpeechRecognizer,
                                             request: SFSpeechAudioBufferRecognitionRequest,
                                             update: @escaping @Sendable (String?, Bool) -> Void) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString
            let done = error != nil || (result?.isFinal ?? false)
            update(text, done)
        }
    }

    private nonisolated static func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }
}

/// Joins the recogniser's partial results. After a pause it may start again from an empty text, so a sudden
/// big shrink means "new sentence", not "the old words were wrong". Pure, tested.
struct DictationText {
    private var committed = ""
    private var current = ""

    var text: String { Self.join(committed, current) }

    mutating func update(_ partial: String) {
        if current.count >= 24 && partial.count * 2 <= current.count { committed = text }
        current = partial
    }

    /// Adds spoken words to what is already in the message field.
    static func join(_ before: String, _ spoken: String) -> String {
        guard !before.isEmpty, !spoken.isEmpty else { return before + spoken }
        return before.last?.isWhitespace == true ? before + spoken : before + " " + spoken
    }
}

/// Reads replies aloud with AVSpeechSynthesizer.
@MainActor
final class Speaker: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var speakingID: UUID?
    private let synthesizer = AVSpeechSynthesizer()
    private var utteranceID: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func toggle(id: UUID, text: String) {
        if speakingID == id {
            stop()
            return
        }
        silence()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let utterance = AVSpeechUtterance(string: Self.plainText(text))
        utterance.voice = AVSpeechSynthesisVoice(language: AVSpeechSynthesisVoice.currentLanguageCode())
        utteranceID = ObjectIdentifier(utterance)
        speakingID = id
        synthesizer.speak(utterance)
    }

    func stop() {
        guard speakingID != nil else { return }
        silence()
        releaseAudio()
    }

    private func silence() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        utteranceID = nil
        speakingID = nil
    }

    /// Lets music from other apps go on.
    private func releaseAudio() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let finished = ObjectIdentifier(utterance)
        Task { @MainActor in self.clear(finished) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let cancelled = ObjectIdentifier(utterance)
        Task { @MainActor in self.clear(cancelled) }
    }

    private func clear(_ id: ObjectIdentifier) {
        guard utteranceID == id else { return }
        utteranceID = nil
        speakingID = nil
        releaseAudio()
    }

    /// Strips Markdown markers so they aren't read out. Pure, tested.
    nonisolated static func plainText(_ markdown: String) -> String {
        var text = markdown
        for marker in ["**", "__", "`", "#"] {
            text = text.replacingOccurrences(of: marker, with: "")
        }
        text = text.replacingOccurrences(of: "\n- ", with: "\n")
        text = text.replacingOccurrences(of: "\n• ", with: "\n")
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
