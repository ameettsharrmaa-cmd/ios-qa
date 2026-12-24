import Foundation

/// Launch arguments for QA: `-resetData`, `-sampleData`, `-skipOnboarding`, `-limitReached`.
/// (`-mockAI`, `-mockSpeech`, `-mockPlans`, `-forcePro` are read where they apply.)
enum LaunchSetup {
    static let onboardedKey = "onboarded"

    static func prepare() {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") {
            if let id = Bundle.main.bundleIdentifier {
                UserDefaults.standard.removePersistentDomain(forName: id)
            }
            FlowShared.defaults.removeObject(forKey: FlowShared.proKey)
            try? FileManager.default.removeItem(at: FlowShared.containerURL())
        }
        if args.contains("-skipOnboarding") {
            UserDefaults.standard.set(true, forKey: onboardedKey)
        }
        if args.contains("-sampleData") {
            SampleData.seed(in: FlowShared.containerURL())
        }
        if args.contains("-limitReached") {
            UsageStore.seedUsed(WordAllowance.weeklyLimit)
        }
    }
}

/// Demo content for first-run QA and screenshots.
enum SampleData {
    static func seed(in dir: URL) {
        let historyURL = FlowHistoryStore.fileURL(in: dir)
        if FlowHistoryStore.readEntries(from: historyURL).isEmpty {
            let now = Date()
            let entries = [
                DictationEntry(created: now.addingTimeInterval(-600),
                               raw: "hey sam um can we push the design review to 3 no wait 4 tomorrow thanks",
                               polished: "Hey Sam, can we push the design review to 4 tomorrow? Thanks!",
                               style: .message, words: 12),
                DictationEntry(created: now.addingTimeInterval(-7_200),
                               raw: "for the trip I need to first renew my passport second book the hotel and third get travel insurance",
                               polished: "For the trip I need to:\n1. Renew my passport\n2. Book the hotel\n3. Get travel insurance",
                               style: .clean, words: 16),
                DictationEntry(created: now.addingTimeInterval(-86_400),
                               raw: "hi priya just wanted to say the quarterly numbers look great and uh I'll send the deck on friday",
                               polished: "Hi Priya,\n\nJust wanted to say the quarterly numbers look great. I'll send the deck on Friday.\n\nBest regards",
                               style: .email, words: 18),
                DictationEntry(created: now.addingTimeInterval(-172_800),
                               raw: "so the idea is basically, a habit tracker that you know rewards streaks",
                               polished: "So the idea is a habit tracker that rewards streaks.",
                               style: .clean, words: 10),
            ]
            FlowHistoryStore.writeEntries(entries, to: historyURL)
        }
        let dictURL = DictionaryStore.fileURL(in: dir)
        if DictionaryStore.read(from: dictURL).isEmpty {
            DictionaryStore.write([
                DictionaryTerm(term: "Anaya", soundsLike: ["a naya", "ananya"]),
                DictionaryTerm(term: "Kubernetes", soundsLike: ["cooper netties"]),
                DictionaryTerm(term: "SayNeat", soundsLike: ["say neat", "say need"]),
            ], to: dictURL)
        }
    }
}
