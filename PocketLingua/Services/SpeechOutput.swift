import AVFoundation

/// Reads translations aloud with the voices installed on the iPhone.
@MainActor
final class SpeechOutput: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    /// Which item is being read, so its button can show "stop".
    @Published private(set) var speakingKey: String?
    private let synthesizer = AVSpeechSynthesizer()
    private var currentUtterance: ObjectIdentifier?

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    private var voices: [String: Bool] = [:]

    /// False means there is no voice for the language itself; another language's voice is never used instead.
    func hasVoice(_ id: String) -> Bool {
        if let known = voices[id] { return known }
        let found = Self.voice(for: id) != nil
        voices[id] = found
        return found
    }

    /// Voices can be added in Settings while the app is open.
    func checkMissingVoicesAgain() {
        guard voices.contains(where: { !$0.value }) else { return }
        objectWillChange.send()
        voices = voices.filter { $0.value }
    }

    static func voice(for id: String) -> AVSpeechSynthesisVoice? {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        guard let code = LanguageMatch.best(id, in: voices.map { $0.language }) else { return nil }
        return AVSpeechSynthesisVoice(language: code) ?? voices.first { $0.language == code }
    }

    /// Returns false when the iPhone has no voice for the language. Speaking the same key again stops it.
    @discardableResult
    func toggle(_ text: String, languageID: String, key: String) -> Bool {
        if speakingKey == key {
            stop()
            return true
        }
        return speak([(text: text, languageID: languageID)], key: key)
    }

    /// Reads parts one after another, each with its own language's voice.
    @discardableResult
    func toggle(parts: [(text: String, languageID: String)], key: String) -> Bool {
        if speakingKey == key {
            stop()
            return true
        }
        return speak(parts, key: key)
    }

    private func speak(_ parts: [(text: String, languageID: String)], key: String) -> Bool {
        var utterances: [AVSpeechUtterance] = []
        let saved = UserDefaults.standard.double(forKey: SettingsKey.voiceSpeed)
        for part in parts where part.text.contains(where: { $0.isLetter || $0.isNumber }) {
            guard let voice = Self.voice(for: part.languageID) else { return false }
            let utterance = AVSpeechUtterance(string: part.text)
            utterance.voice = voice
            utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(saved > 0 ? saved : 1)
            utterances.append(utterance)
        }
        guard let last = utterances.last else { return false }
        silence()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try? session.setActive(true)
        currentUtterance = ObjectIdentifier(last)
        speakingKey = key
        for utterance in utterances { synthesizer.speak(utterance) }
        return true
    }

    func stop() {
        guard speakingKey != nil else { return }
        silence()
        // Other apps' sound gets its volume back.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func silence() {
        currentUtterance = nil
        speakingKey = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func ended(_ id: ObjectIdentifier) {
        guard currentUtterance == id else { return }
        currentUtterance = nil
        speakingKey = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor in self.ended(id) }
    }
}
