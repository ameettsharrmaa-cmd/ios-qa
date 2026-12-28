import Foundation
import SwiftUI

/// Per-app language (the Android `LocaleHelper`). The texts come from `StringTables`, generated from the
/// Android string resources. Tag "" follows the system language.
enum L10n {
    struct Lang: Identifiable, Equatable {
        let tag: String
        let nativeName: String
        var id: String { tag }
    }

    static let languages: [Lang] = [
        Lang(tag: "", nativeName: ""),
        Lang(tag: "en", nativeName: "English"),
        Lang(tag: "hi", nativeName: "हिन्दी"),
        Lang(tag: "es", nativeName: "Español"),
        Lang(tag: "pt", nativeName: "Português"),
        Lang(tag: "id", nativeName: "Bahasa Indonesia"),
        Lang(tag: "ar", nativeName: "العربية"),
        Lang(tag: "fr", nativeName: "Français"),
    ]

    static let prefsKey = "app_lang"

    /// The saved choice ("" = system default).
    static var savedTag: String = UserDefaults.standard.string(forKey: prefsKey) ?? ""

    /// The language the texts are shown in.
    static var effectiveTag: String {
        if !savedTag.isEmpty, StringTables.all[savedTag] != nil { return savedTag }
        return systemTag(preferred: Bundle.main.preferredLocalizations + Locale.preferredLanguages)
    }

    /// First supported language among the user's languages, else English.
    static func systemTag(preferred: [String]) -> String {
        for code in preferred {
            let short = String(code.prefix(2)).lowercased()
            let tag = short == "in" ? "id" : short
            if StringTables.all[tag] != nil { return tag }
        }
        return "en"
    }

    static func text(_ key: String, tag: String) -> String {
        if let value = StringTables.all[tag]?[key] { return value }
        return StringTables.en[key] ?? key
    }

    /// The text for an Android string name in the current language; English when the language has none.
    static func t(_ key: String) -> String {
        text(key, tag: effectiveTag)
    }

    static var isRightToLeft: Bool { effectiveTag == "ar" }
}

/// Publishes the chosen language so the screens redraw at once.
@MainActor
final class LocaleStore: ObservableObject {
    @Published private(set) var tag: String = L10n.savedTag

    func setLanguage(_ tag: String) {
        UserDefaults.standard.set(tag, forKey: L10n.prefsKey)
        L10n.savedTag = tag
        self.tag = tag
    }

    func reload() {
        L10n.savedTag = UserDefaults.standard.string(forKey: L10n.prefsKey) ?? ""
        tag = L10n.savedTag
    }
}
