import SwiftUI
import UIKit

enum AppRoute: Hashable {
    case mix(listen: Bool)
    case text, voice, camera, conversation, packs, phrases, review
    case entry(UUID)
}

enum AppTab: Hashable {
    case home, learn, history, settings
}

/// Languages, the translation flow and app-wide UI state.
@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var languages: [Lang] = []
    @Published private(set) var languagesLoaded = false
    @Published private(set) var pair: LanguagePair
    @Published private(set) var lastDetected: String?
    @Published private(set) var remainingToday: Int
    @Published private(set) var phraseResults: [String: String] = [:]
    @Published var path: [AppRoute] = []
    @Published var tab: AppTab = .home
    @Published var showPaywall = false
    @Published private(set) var toast: String?

    let engine: TranslationEngine
    /// Set when the real engine is in use; the root view attaches its host.
    let appleEngine: AppleEngine?
    let history: HistoryStore
    private let pro: ProStore
    private let quota: DailyQuota
    private let defaults: UserDefaults
    private var toastID = 0

    private static let sourceKey = "pairSource"
    private static let targetKey = "pairTarget"
    private static let autoValue = "auto"

    init(history: HistoryStore, pro: ProStore, defaults: UserDefaults = .standard, engine: TranslationEngine? = nil) {
        self.history = history
        self.pro = pro
        self.defaults = defaults
        let quota = DailyQuota(defaults: defaults)
        self.quota = quota

        if AppFlags.resetData {
            for key in [Self.sourceKey, Self.targetKey, SettingsKey.autoSpeak, SettingsKey.voiceSpeed] {
                defaults.removeObject(forKey: key)
            }
            quota.reset()
        }
        if AppFlags.quotaUsedUp {
            for _ in 0..<FreePlan.dailyTranslations { quota.record() }
        }
        remainingToday = quota.remaining()

        if let engine {
            self.engine = engine
            appleEngine = engine as? AppleEngine
        } else {
            let made = Self.makeEngine()
            self.engine = made
            appleEngine = made as? AppleEngine
        }

        let device = AppFlags.mockTranslation ? "en" : (Locale.preferredLanguages.first ?? "en")
        let deviceCode = LanguageMatch.parts(device).code
        let savedSource = defaults.string(forKey: Self.sourceKey)
        let source: String? = savedSource == Self.autoValue ? nil : (savedSource ?? device)
        pair = LanguagePair(source: source,
                            target: defaults.string(forKey: Self.targetKey) ?? (deviceCode == "en" ? "es" : "en"))
    }

    private static func makeEngine() -> TranslationEngine {
        #if DEBUG
        if AppFlags.mockTranslation { return MockEngine() }
        #endif
        return AppleEngine()
    }

    // MARK: Languages

    func loadLanguages() async {
        let ids = await engine.supportedLanguageIDs().sorted()
        languages = ids.map { Lang(id: $0) }.sorted { $0.name < $1.name }
        languagesLoaded = true
        guard !ids.isEmpty else { return }
        // Move saved or device codes ("en-US") onto the codes the engine uses.
        var fixed = pair
        if let source = pair.source { fixed.source = LanguageMatch.best(source, in: ids) }
        fixed.target = LanguageMatch.best(pair.target, in: ids) ?? ids.first { $0 != fixed.source } ?? pair.target
        if fixed.source == fixed.target { fixed.target = fallback(avoiding: fixed.target) }
        if fixed != pair { setPair(fixed) }
    }

    private var ids: [String] { languages.map { $0.id } }

    /// A sensible second language that differs from `id`.
    private func fallback(avoiding id: String) -> String {
        let device = Locale.preferredLanguages.first ?? "en"
        for wanted in [device, "en", "es"] {
            let match = LanguageMatch.best(wanted, in: ids) ?? wanted
            if match != id { return match }
        }
        return "en"
    }

    private func setPair(_ new: LanguagePair) {
        pair = new
        defaults.set(new.source ?? Self.autoValue, forKey: Self.sourceKey)
        defaults.set(new.target, forKey: Self.targetKey)
    }

    func setSource(_ id: String?) { setPair(pair.settingSource(id, fallback: fallback(avoiding: id ?? pair.target))) }
    func setTarget(_ id: String) { setPair(pair.settingTarget(id)) }

    func swap() {
        setPair(pair.swapped(detected: lastDetected, fallback: fallback(avoiding: pair.target)))
    }

    /// Speech needs a known language, so "Detect" becomes the device language.
    func resolveAutoSource() {
        guard pair.source == nil else { return }
        setPair(LanguagePair(source: fallback(avoiding: pair.target), target: pair.target))
    }

    func status(from source: String, to target: String) async -> PackStatus {
        await engine.status(from: source, to: target)
    }

    /// Downloads a pack through iOS's own prompt. Returns true when it is ready.
    func preparePack(from source: String, to target: String) async -> Bool {
        do {
            try await engine.prepare(from: source, to: target)
        } catch {
            show(error.localizedDescription)
            return false
        }
        if await engine.status(from: source, to: target) == .installed { return true }
        show("Still downloading. Check again in a moment.")
        return false
    }

    // MARK: Translate

    /// Checks the languages and free limit, translates and counts one use.
    /// `source == nil` detects the language.
    func translate(_ texts: [String], from source: String?, to target: String) async throws -> (source: String, texts: [String]) {
        let joined = texts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { throw TranslateFailure.emptyText }
        guard !languages.isEmpty else { throw TranslateFailure.unavailable }
        refreshQuota()
        guard pro.isPro || remainingToday > 0 else { throw TranslateFailure.dailyLimit }

        let from: String
        if let source {
            from = source
        } else {
            guard let detected = LanguageDetector.detect(joined, supported: ids) else { throw TranslateFailure.cannotDetect }
            lastDetected = detected
            from = detected
        }
        guard from != target else { throw TranslateFailure.sameLanguage(LanguageNames.name(target)) }
        guard await engine.status(from: from, to: target) != .unsupported else {
            throw TranslateFailure.unsupportedPair(LanguageNames.name(from), LanguageNames.name(target))
        }
        let output = try await engine.translate(texts, from: from, to: target)
        if !pro.isPro {
            quota.record()
            refreshQuota()
        }
        return (source: from, texts: output)
    }

    /// One text, saved to the history.
    func translateAndSave(_ text: String, from source: String?, to target: String, kind: EntryKind) async throws -> TranslationEntry {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let result = try await translate([clean], from: source, to: target)
        let entry = TranslationEntry(kind: kind, sourceID: result.source, targetID: target,
                                     sourceText: clean, targetText: result.texts.first ?? "")
        history.add(entry)
        return entry
    }

    /// Call when a screen appears, so the count is right after midnight.
    func refreshQuota() { remainingToday = quota.remaining() }

    static func phraseKey(_ phrase: TravelPhrase, _ target: String) -> String { target + "|" + phrase.text }

    /// Repeats come from memory and don't use a free translation.
    func translatePhrase(_ phrase: TravelPhrase, to target: String) async throws {
        let key = Self.phraseKey(phrase, target)
        guard phraseResults[key] == nil else { return }
        let source = LanguageMatch.best(Phrasebook.languageID, in: ids) ?? Phrasebook.languageID
        let result = try await translate([phrase.text], from: source, to: target)
        phraseResults[key] = result.texts.first
    }

    // MARK: UI

    func open(_ route: AppRoute) {
        if (route == .camera || route == .conversation) && !pro.isPro {
            showPaywall = true
        } else {
            path.append(route)
        }
    }

    /// Text for the screen to show. The daily limit opens the paywall instead.
    func message(for error: Error) -> String? {
        if let failure = error as? TranslateFailure, failure == .dailyLimit { showPaywall = true }
        return error.localizedDescription
    }

    func copy(_ text: String) {
        UIPasteboard.general.string = text
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        show("Copied")
    }

    func show(_ message: String) {
        toastID += 1
        let id = toastID
        withAnimation { toast = message }
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self.toastID == id { withAnimation { self.toast = nil } }
        }
    }
}

enum SettingsKey {
    static let autoSpeak = "autoSpeak"
    static let voiceSpeed = "voiceSpeed"
    static let newWords = "newWordsPerDay"
}
