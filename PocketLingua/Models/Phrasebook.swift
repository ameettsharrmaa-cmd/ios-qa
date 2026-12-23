import Foundation

struct TravelPhrase: Identifiable, Hashable {
    let text: String
    var id: String { text }
}

struct PhraseTopic: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let phrases: [TravelPhrase]

    init(_ id: String, _ title: String, _ icon: String, _ lines: [String]) {
        self.id = id
        self.title = title
        self.icon = icon
        phrases = lines.map { TravelPhrase(text: $0) }
    }
}

/// English phrases. Translations come from the same engine as everything else.
enum Phrasebook {
    static let languageID = "en"

    static let topics: [PhraseTopic] = [
        PhraseTopic("basics", "Basics", "hand.wave.fill", [
            "Hello, nice to meet you.",
            "Thank you very much.",
            "Excuse me, can you help me?",
            "I don't understand.",
            "Please speak more slowly.",
            "Can you write that down?",
            "Do you speak English?",
            "Have a good day!",
        ]),
        PhraseTopic("around", "Getting around", "tram.fill", [
            "Where is the train station?",
            "How much is a ticket to the city center?",
            "Does this bus go to the airport?",
            "Please take me to this address.",
            "Please stop here.",
            "Is it far on foot?",
            "Which platform does it leave from?",
            "I think I am lost.",
        ]),
        PhraseTopic("food", "Food", "fork.knife", [
            "A table for two, please.",
            "Can I see the menu?",
            "What do you recommend?",
            "I don't eat meat.",
            "I am allergic to nuts.",
            "Not too spicy, please.",
            "A bottle of water, please.",
            "Can we have the bill?",
        ]),
        PhraseTopic("stay", "Hotel", "bed.double.fill", [
            "I have a reservation.",
            "Do you have a room for tonight?",
            "What time is breakfast?",
            "What is the Wi-Fi password?",
            "The shower is not working.",
            "Can I leave my bags here?",
            "Can I check out later?",
            "Could I have another towel?",
        ]),
        PhraseTopic("shopping", "Shopping", "bag.fill", [
            "How much does this cost?",
            "Do you have a smaller size?",
            "Can I try this on?",
            "Can I pay by card?",
            "I am just looking, thank you.",
            "Can I have a receipt?",
            "Can I return this?",
            "What time do you close?",
        ]),
        PhraseTopic("help", "Emergency", "cross.case.fill", [
            "Please call an ambulance.",
            "I need a doctor.",
            "Where is the nearest pharmacy?",
            "It hurts here.",
            "Please call the police.",
            "My passport was stolen.",
            "I lost my phone.",
            "Is there a hospital nearby?",
        ]),
    ]
}
