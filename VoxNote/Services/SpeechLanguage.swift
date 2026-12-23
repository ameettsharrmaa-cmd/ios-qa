import Foundation
import Speech

/// The language that is spoken in the recordings. Only languages this iPhone understands by itself are offered,
/// because no audio may leave the phone.
enum SpeechLanguage {
    /// UserDefaults key, also used by `LanguageMenu`. Empty = not chosen, use the phone's language.
    static let key = "speechLanguage"

    /// For example "en-US".
    static var current: String {
        if let saved = UserDefaults.standard.string(forKey: key), !saved.isEmpty { return saved }
        return phoneDefault
    }

    static func name(_ id: String) -> String { Locale.current.localizedString(forIdentifier: id) ?? id }

    /// What stands between two words: nothing in Chinese, Japanese and Thai.
    static func space(_ id: String) -> String {
        ["zh", "yue", "ja", "th"].contains(parts(id).language) ? "" : " "
    }

    /// Every language that works on this iPhone, sorted by name. Checking them all takes a moment.
    static func available() async -> [String] {
        await Task.detached(priority: .userInitiated) { onDevice }.value
    }

    private static let onDevice: [String] = supported.filter(worksOnDevice).sorted { name($0) < name($1) }

    private static let phoneDefault: String =
        ranked(supported, for: Locale.preferredLanguages).first(where: worksOnDevice) ?? "en-US"

    private static var supported: [String] {
        SFSpeechRecognizer.supportedLocales().map { $0.identifier.replacingOccurrences(of: "_", with: "-") }.sorted()
    }

    private static func worksOnDevice(_ id: String) -> Bool {
        SFSpeechRecognizer(locale: Locale(identifier: id))?.supportsOnDeviceRecognition ?? false
    }

    /// The languages that fit the user's own ones, best first. Pure, tested.
    static func ranked(_ all: [String], for preferred: [String]) -> [String] {
        var result: [String] = []
        for wish in preferred {
            let want = parts(wish)
            let usual = parts(want.language)
            let fits = all.filter { parts($0).language == want.language && !result.contains($0) }
            func score(_ id: String) -> Int {
                let have = parts(id)
                return (have.script == want.script ? 4 : 0) + (have.region == want.region ? 2 : 0) + (have.region == usual.region ? 1 : 0)
            }
            result += fits.sorted { (score($0), $1) > (score($1), $0) }
        }
        return result
    }

    /// Fills in what an identifier leaves out: "zh-TW" is written in Traditional Chinese, "en" means "en-US".
    private static func parts(_ id: String) -> (language: String, script: String, region: String) {
        let full = Locale.Language(identifier: Locale.Language(identifier: id).maximalIdentifier)
        return (full.languageCode?.identifier ?? id, full.script?.identifier ?? "", full.region?.identifier ?? "")
    }
}
