import AVFoundation
import Foundation

struct EPVoice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let language: String
    let languageName: String
    /// Apple's own label for larger downloaded voices ("Enhanced", "Premium"), or empty.
    let edition: String
    let isNovelty: Bool
}

struct EPVoiceGroup: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let voices: [EPVoice]
}

/// The voices already on this iPhone.
enum VoiceCatalog {
    static let voiceKey = "voice.identifier"

    /// The voice to read with: the chosen one, else the iPhone's voice for the book's language.
    static func voice(identifier: String, language: String?) -> AVSpeechSynthesisVoice? {
        if !identifier.isEmpty, let chosen = AVSpeechSynthesisVoice(identifier: identifier) { return chosen }
        let current = AVSpeechSynthesisVoice.currentLanguageCode()
        if let language, !language.isEmpty, base(language) != base(current),
           let match = AVSpeechSynthesisVoice(language: language) ?? anyVoice(for: language) {
            return match
        }
        return AVSpeechSynthesisVoice(language: current) ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    private static func anyVoice(for language: String) -> AVSpeechSynthesisVoice? {
        AVSpeechSynthesisVoice.speechVoices().first { base($0.language) == base(language) }
    }

    static func base(_ code: String) -> String {
        String(code.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
    }

    /// Slow the first time, so call it off the main thread.
    static func groups() -> [EPVoiceGroup] {
        let current = AVSpeechSynthesisVoice.currentLanguageCode()
        let voices = AVSpeechSynthesisVoice.speechVoices().map { voice in
            EPVoice(id: voice.identifier, name: voice.name, language: voice.language,
                    languageName: languageName(voice.language), edition: edition(voice.quality),
                    isNovelty: voice.voiceTraits.contains(.isNoveltyVoice))
        }
        return group(voices, current: current)
    }

    /// The user's own language first, then alphabetical; plain voices before novelty ones. Pure, unit-tested.
    static func group(_ voices: [EPVoice], current: String) -> [EPVoiceGroup] {
        let byLanguage = Dictionary(grouping: voices, by: \.language)
        let groups = byLanguage.map { code, list -> EPVoiceGroup in
            let sorted = list.sorted { a, b in
                if a.isNovelty != b.isNovelty { return !a.isNovelty }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            return EPVoiceGroup(id: code, name: list[0].languageName, voices: sorted)
        }
        func rank(_ code: String) -> Int {
            if code == current { return 0 }
            return base(code) == base(current) ? 1 : 2
        }
        return groups.sorted { a, b in
            let ra = rank(a.id)
            let rb = rank(b.id)
            if ra != rb { return ra < rb }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    static func languageName(_ code: String) -> String {
        Locale.current.localizedString(forIdentifier: code) ?? code
    }

    private static func edition(_ quality: AVSpeechSynthesisVoiceQuality) -> String {
        switch quality {
        case .enhanced: return "Enhanced"
        case .premium: return "Premium"
        case .default: return ""
        @unknown default: return ""
        }
    }
}

/// Says a few words with a voice before it's chosen.
@MainActor
final class VoicePreviewer: ObservableObject {
    private let synthesizer = AVSpeechSynthesizer()

    func play(_ voice: EPVoice) {
        stop()
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        // Name, language and numbers work in every language.
        let own = Locale(identifier: voice.language).localizedString(forLanguageCode: VoiceCatalog.base(voice.language))
        let utterance = AVSpeechUtterance(string: "\(voice.name). \(own ?? ""). 1, 2, 3, 4, 5.")
        utterance.voice = AVSpeechSynthesisVoice(identifier: voice.id)
        synthesizer.speak(utterance)
    }

    func stop() {
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
    }
}
