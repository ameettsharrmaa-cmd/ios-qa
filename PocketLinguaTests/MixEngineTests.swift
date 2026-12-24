import XCTest
@testable import PocketLingua

final class MixEngineTests: XCTestCase {
    private var bank: WordBank!
    private let sample = "I want to drink water with my friend."

    override func setUpWithError() throws {
        bank = try XCTUnwrap(WordBank.bundled(), "word_bank.json must load")
    }

    private func mix(_ text: String, _ source: String = "en", _ target: String = "es", _ level: MixLevel = .few,
                     memory: MixMemory = MixMemory(met: [], known: [], newWordsAllowed: 50),
                     classify: MixEngine.Classifier? = nil) -> String {
        MixEngine.mix(text, source: source, target: target, level: level, memory: memory, bank: bank, classify: classify).text
    }

    func testBankHasEverythingItNeeds() {
        XCTAssertGreaterThan(bank.entries.count, 280)
        XCTAssertEqual(Set(bank.languages), ["en", "hi", "es", "pa", "fr", "de"])
        for entry in bank.entries {
            for language in ["hi", "pa"] {
                if let word = entry.words[language] { XCTAssertNotNil(word.roman, "\(entry.id) \(language)") }
            }
        }
    }

    func testSampleSentence() {
        XCTAssertEqual(mix(sample), "I want to drink agua with my amigo.")
        XCTAssertEqual(mix(sample, "en", "pa"), "I want to drink ਪਾਣੀ with my ਦੋਸਤ.")
    }

    func testLevels() {
        XCTAssertEqual(mix(sample, "en", "es", .half), "I want to beber agua with my amigo.")
        let long = "Today my mother and my brother eat bread and rice in the kitchen."
        let counts = MixLevel.allCases.map { level in
            MixEngine.mix(long, source: "en", target: "es", level: level,
                          memory: MixMemory(met: [], known: [], newWordsAllowed: 50), bank: bank).swaps.count
        }
        XCTAssertEqual(counts, [3, 6, 6])
    }

    func testLongestMatchWins() {
        XCTAssertEqual(mix("Where is the train station?"), "Where is the estación de tren?")
        XCTAssertEqual(mix("See you tomorrow!"), "Hasta mañana!")
        // "right now" has no French cell, so "now" alone must not be swapped.
        XCTAssertEqual(mix("Come here right now", "en", "fr"), "Come ici right now")
    }

    func testPunctuationAndCapitals() {
        XCTAssertEqual(mix("Water, please!"), "Agua, por favor!")
        XCTAssertEqual(mix("GOOD MORNING"), "BUENOS DÍAS")
        XCTAssertEqual(mix("  “Hello”, my friend… "), "  “Hola”, my amigo… ")
    }

    func testAmbiguousWordsStay() {
        XCTAssertEqual(mix("मैं कल आऊँगा", "hi", "en"), "मैं कल आऊँगा")               // yesterday or tomorrow
        XCTAssertEqual(mix("Nos vemos mañana", "es", "en"), "Nos vemos mañana")     // tomorrow or morning
        XCTAssertEqual(mix("I need help"), "I need help")                           // noun or verb, no tagger
    }

    func testTaggerDecidesBetweenMeanings() {
        let asNoun: MixEngine.Classifier = { _, _, ranges in ranges.map { _ in .noun } }
        XCTAssertEqual(mix("I need help", classify: asNoun), "I need ayuda")
        let asName: MixEngine.Classifier = { _, _, ranges in ranges.map { _ in .name } }
        XCTAssertEqual(mix(sample, classify: asName), sample)
    }

    func testUnmatchedNamesAddressesAndCodesStay() {
        for text in ["Nothing matches at all", "Write to water@home.com or www.water.com", "Gate water7 and #water", "A water-park"] {
            XCTAssertEqual(mix(text, "en", "es", .most), text)
        }
        XCTAssertEqual(mix("We stayed at Hotel Paris"), "We stayed at Hotel Paris")
    }

    func testPlurals() {
        XCTAssertEqual(mix("My friends like apples"), "My amigos like manzanas")
        // Hindi plurals are not in the bank, so nothing wrong is shown.
        XCTAssertEqual(mix("My friends like apples", "en", "hi"), "My friends like apples")
    }

    func testVerbsOnlyInBaseForm() {
        XCTAssertEqual(mix("I drink water", "en", "es", .most), "I drink agua")
        XCTAssertEqual(mix("Ich möchte heute Wasser trinken.", "de", "en", .half), "Ich möchte today water drink.")
        XCTAssertEqual(mix("Wir trinken Wasser", "de", "en", .most), "Wir trinken water")
    }

    func testAdjectivesOnlyWhereTheFormFits() {
        XCTAssertEqual(mix("I am happy today", "en", "es", .half), "I am feliz hoy")
        XCTAssertEqual(mix("We are happy", "en", "es", .most), "We are happy")
        XCTAssertEqual(mix("The happy dog is very big", "en", "es", .half), "The happy perro is very grande")
        XCTAssertEqual(mix("The house is red", "en", "es", .most), "The casa is red") // "rojo" would need to agree
    }

    func testNumbers() {
        XCTAssertEqual(mix("I have two dogs"), "I have dos perros")
        XCTAssertEqual(mix("Twenty five dogs"), "Twenty five perros")
        XCTAssertEqual(mix("Room 2 has 3 beds"), "Habitación 2 has 3 camas")
    }

    func testFrenchElisionStays() {
        XCTAssertEqual(mix("Je bois de l'eau", "fr", "en"), "Je bois de l'eau")
        XCTAssertEqual(mix("J'ai faim", "fr", "en"), "I am hungry")
    }

    func testHindiSource() {
        XCTAssertEqual(mix("मैं अपने दोस्त के साथ पानी पीना चाहता हूँ।", "hi", "en"),
                       "मैं अपने friend के साथ water पीना चाहता हूँ।")
        // Longer words that only start or end like a bank word.
        for text in ["पानीपत दूर है", "मेरे दोस्तों को बताओ"] { XCTAssertEqual(mix(text, "hi", "en", .most), text) }
    }

    func testPunjabiSource() {
        XCTAssertEqual(mix("ਮੈਂ ਆਪਣੇ ਦੋਸਤ ਨਾਲ ਪਾਣੀ ਪੀਣਾ ਚਾਹੁੰਦਾ ਹਾਂ।", "pa", "es"),
                       "ਮੈਂ ਆਪਣੇ amigo ਨਾਲ agua ਪੀਣਾ ਚਾਹੁੰਦਾ ਹਾਂ।")
        XCTAssertEqual(mix("ਮੇਰੇ ਦੋਸਤਾਂ ਨੂੰ", "pa", "es", .most), "ਮੇਰੇ ਦੋਸਤਾਂ ਨੂੰ")
    }

    func testKnownAndNewWords() {
        let one = MixEngine.mix(sample, source: "en", target: "es", level: .few,
                                memory: MixMemory(met: [], known: [], newWordsAllowed: 1), bank: bank)
        XCTAssertEqual(one.swaps.map { $0.conceptID }, ["water"])
        XCTAssertEqual(one.heldBackNewWords, 1)
        XCTAssertEqual(mix(sample, memory: MixMemory(met: ["friend"], known: ["friend"], newWordsAllowed: 0)),
                       "I want to drink water with my amigo.")
        let long = "Today my mother and my brother eat bread and rice in the kitchen."
        XCTAssertEqual(mix(long, memory: MixMemory(met: ["kitchen"], known: ["kitchen"], newWordsAllowed: 0)),
                       "Today my mother and my brother eat bread and rice in the cocina.")
    }

    func testSameInputSameResult() {
        let first = MixEngine.mix(sample, source: "en", target: "de", level: .half, memory: MixMemory(), bank: bank)
        for _ in 0..<5 {
            XCTAssertEqual(MixEngine.mix(sample, source: "en", target: "de", level: .half, memory: MixMemory(), bank: bank), first)
        }
    }

    func testNounsFromAnotherEngine() {
        let result = MixEngine.mix(sample, source: "en", target: "it", level: .most, memory: MixMemory(), bank: bank,
                                   extra: ["water": "acqua", "drink": "bere"])
        XCTAssertEqual(result.text, "I want to drink acqua with my friend.") // nouns only
    }

    func testLayoutKeepsPunctuationWithTheChip() {
        let result = MixEngine.mix(sample, source: "en", target: "es", level: .few, memory: MixMemory(), bank: bank)
        let words = MixLayout.words(result.segments)
        XCTAssertEqual(words.count, 8)
        XCTAssertEqual(words.last?.pieces.map { $0.text }, ["amigo", "."])
        XCTAssertNotNil(words.last?.pieces.first?.swap)
    }

    func testSpeechMatch() {
        XCTAssertEqual(SpeechMatch.grade(expected: "agua", heard: "Agua."), .good)
        XCTAssertEqual(SpeechMatch.grade(expected: "agua", heard: "el agua"), .good)
        XCTAssertEqual(SpeechMatch.grade(expected: "amigo", heard: "amiga"), .close)
        XCTAssertEqual(SpeechMatch.grade(expected: "agua", heard: "perro"), .different)
        XCTAssertEqual(SpeechMatch.grade(expected: "agua", heard: ""), .different)
    }
}
