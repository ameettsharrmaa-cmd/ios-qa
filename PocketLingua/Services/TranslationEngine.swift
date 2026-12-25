import Foundation
import Translation

enum PackStatus: Equatable {
    case installed      // works offline now
    case downloadable   // iOS asks to download it first
    case unsupported
}

enum TranslateFailure: LocalizedError, Equatable {
    case emptyText
    case cannotDetect
    case sameLanguage(String)
    case unsupportedPair(String, String)
    case packNeeded(String, String)
    case interrupted
    case unavailable
    case dailyLimit
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .emptyText: return "There is no text to translate."
        case .cannotDetect: return "Couldn't tell which language this is. Choose it above."
        case .sameLanguage(let name): return "This text is already in \(name). Choose another language."
        case .unsupportedPair(let a, let b): return "\(a) to \(b) isn't supported by iOS translation."
        case .packNeeded(let a, let b): return "\(a) to \(b) needs a language pack. Download it to translate."
        case .interrupted: return "Translation was interrupted. Try again."
        case .unavailable: return "Translation isn't available on this device right now."
        case .dailyLimit: return "You've used today's \(FreePlan.dailyTranslations) free translations."
        case .failed(let message): return message
        }
    }
}

/// Everything the app needs from a translation provider. Language ids are `Lang.id` values.
@MainActor
protocol TranslationEngine: AnyObject {
    func supportedLanguageIDs() async -> [String]
    func status(from source: String, to target: String) async -> PackStatus
    /// Returns one translation per input, in the same order.
    func translate(_ texts: [String], from source: String, to target: String) async throws -> [String]
    /// iOS shows its own download prompt when the pack is missing.
    func prepare(from source: String, to target: String) async throws
}

/// Apple's on-device Translation framework.
///
/// On iOS 18 a `TranslationSession` only exists inside `.translationTask`, so requests wait in a queue and
/// `EngineHost`, attached once at the root view, runs them one by one.
@MainActor
final class AppleEngine: ObservableObject, TranslationEngine {
    @Published private(set) var configuration: TranslationSession.Configuration?

    private final class Job {
        let source: Locale.Language
        let target: Locale.Language
        let sourceID: String
        let targetID: String
        let texts: [String]?   // nil: only prepare the pack
        let continuation: CheckedContinuation<[String], Error>
        var started = false

        init(source: Locale.Language, target: Locale.Language, sourceID: String, targetID: String,
             texts: [String]?, continuation: CheckedContinuation<[String], Error>) {
            self.source = source
            self.target = target
            self.sourceID = sourceID
            self.targetID = targetID
            self.texts = texts
            self.continuation = continuation
        }
    }

    /// Apple's own values, so its codes are handed back exactly as it gave them.
    private var known: [String: Locale.Language] = [:]
    private var queue: [Job] = []
    private var current: Job?

    private func language(_ id: String) -> Locale.Language { known[id] ?? Locale.Language(identifier: id) }

    func supportedLanguageIDs() async -> [String] {
        let list = await LanguageAvailability().supportedLanguages
        var ids: [String] = []
        for language in list {
            let id = language.minimalIdentifier
            if known[id] == nil { known[id] = language }
            if !ids.contains(id) { ids.append(id) }
        }
        return ids
    }

    func status(from source: String, to target: String) async -> PackStatus {
        let result = await LanguageAvailability().status(from: language(source), to: language(target))
        switch result {
        case .installed: return .installed
        case .supported: return .downloadable
        case .unsupported: return .unsupported
        @unknown default: return .unsupported
        }
    }

    func translate(_ texts: [String], from source: String, to target: String) async throws -> [String] {
        guard !texts.isEmpty else { return [] }
        return try await enqueue(texts, source, target)
    }

    func prepare(from source: String, to target: String) async throws {
        _ = try await enqueue(nil, source, target)
    }

    private func enqueue(_ texts: [String]?, _ source: String, _ target: String) async throws -> [String] {
        let from = language(source)
        let to = language(target)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String], Error>) in
            queue.append(Job(source: from, target: to, sourceID: source, targetID: target,
                             texts: texts, continuation: continuation))
            startNext()
        }
    }

    private func startNext() {
        guard current == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        current = job
        if var same = configuration, same.source == job.source, same.target == job.target {
            same.invalidate() // same pair again: this is what re-runs the task
            configuration = same
        } else {
            configuration = TranslationSession.Configuration(source: job.source, target: job.target)
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            guard let self else { return }
            // iOS never handed over a session. Once started there is no limit: a download can take minutes.
            if !job.started { self.finish(job, .failure(TranslateFailure.unavailable)) }
        }
    }

    private func finish(_ job: Job, _ result: Result<[String], Error>) {
        guard current === job else { return }
        current = nil
        job.continuation.resume(with: result)
        startNext()
    }

    /// Called by `EngineHost` whenever iOS provides a session.
    func run(_ session: TranslationSession) async {
        guard !Task.isCancelled, let job = current, !job.started else { return }
        job.started = true
        do {
            guard let texts = job.texts else {
                try await session.prepareTranslation()
                finish(job, .success([]))
                return
            }
            var requests: [TranslationSession.Request] = []
            for (index, text) in texts.enumerated() {
                requests.append(TranslationSession.Request(sourceText: text, clientIdentifier: String(index)))
            }
            let responses = try await session.translations(from: requests)
            var byID: [String: String] = [:]
            for response in responses {
                if let id = response.clientIdentifier { byID[id] = response.targetText }
            }
            let output = texts.indices.compactMap { byID[String($0)] }
            if output.count == texts.count {
                finish(job, .success(output))
            } else {
                finish(job, .failure(TranslateFailure.failed("Part of the text couldn't be translated. Try again.")))
            }
        } catch {
            finish(job, .failure(Self.failure(error, from: job.sourceID, to: job.targetID)))
        }
    }

    private static func failure(_ error: Error, from source: String, to target: String) -> TranslateFailure {
        let a = LanguageNames.name(source)
        let b = LanguageNames.name(target)
        if error is CancellationError { return .interrupted }
        if let cocoa = error as? CocoaError, cocoa.code == .userCancelled { return .packNeeded(a, b) }
        switch error {
        case TranslationError.unsupportedLanguagePairing,
             TranslationError.unsupportedSourceLanguage,
             TranslationError.unsupportedTargetLanguage:
            return .unsupportedPair(a, b)
        case TranslationError.unableToIdentifyLanguage:
            return .cannotDetect
        case TranslationError.nothingToTranslate:
            return .emptyText
        default:
            return .failed("Couldn't translate this. Check that the language pack is installed and try again.")
        }
    }
}

#if DEBUG
/// Fixed answers for UI tests, because the Translation framework doesn't run in the simulator.
/// Debug builds only, and only with the `-mockTranslation` launch argument.
@MainActor
final class MockEngine: TranslationEngine {
    private var installed: Set<String> = ["en", "es", "fr"]

    private let answers: [String: String] = [
        "es|Where is the train station?": "¿Dónde está la estación de tren?",
        "es|Good morning": "Buenos días",
        "es|Thank you very much.": "Muchas gracias.",
        "en|La estación está cerca.": "The station is close by.",
        "es|FRESH BREAD": "PAN FRESCO",
        "es|OPEN DAILY": "ABIERTO TODOS LOS DÍAS",
        "es|CLOSED SUNDAY": "CERRADO LOS DOMINGOS",
    ]

    func supportedLanguageIDs() async -> [String] { ["en", "es", "fr", "de", "it", "pt", "ja", "hi", "ar", "th"] }

    /// Thai is always unsupported, so the message for it can be tested.
    func status(from source: String, to target: String) async -> PackStatus {
        if source == "th" || target == "th" || source == target { return .unsupported }
        return installed.contains(source) && installed.contains(target) ? .installed : .downloadable
    }

    func translate(_ texts: [String], from source: String, to target: String) async throws -> [String] {
        texts.map { answers["\(target)|\($0)"] ?? "[\(target)] \($0)" }
    }

    func prepare(from source: String, to target: String) async throws {
        installed.insert(source)
        installed.insert(target)
    }
}
#endif
