import Foundation

/// Original writing prompts and affirmations for Daily Glow.
enum Content {

    static let prompts: [String] = [
        "What made you smile today?",
        "Who is someone you're glad is in your life, and why?",
        "What's a small comfort you enjoyed today?",
        "What did your body help you do today?",
        "What's something you learned recently?",
        "Which part of your home do you love most?",
        "What's a challenge that helped you grow?",
        "Who did something kind for you lately?",
        "What's a sound, smell or taste you enjoyed today?",
        "What's something you're looking forward to?",
        "What's a skill you have that you're thankful for?",
        "Which moment today would you like to remember?",
        "What's a place that makes you feel calm?",
        "What's a simple pleasure you often overlook?",
        "Who taught you something important?",
        "What's working well in your life right now?",
        "What made today easier than it could have been?",
        "What's a recent win, however small?",
        "What in nature caught your attention lately?",
        "What's a memory that still makes you laugh?",
        "What's something you own that makes life better?",
        "Who would you like to thank, and for what?",
        "What's a habit that's been good for you?",
        "What's something beautiful you saw today?",
        "What's a mistake that turned out okay?",
        "What do you appreciate about your work or studies?",
        "What's a song, book or show you're enjoying?",
        "What helped you rest or recharge recently?",
        "What's a quality you like about yourself?",
        "What's something that went better than expected?",
        "Who makes you feel understood?",
        "What's a freedom you have that you're grateful for?",
        "What's the best part of your morning routine?",
        "What's a tradition that means a lot to you?",
        "What gave you energy today?",
        "What are you proud of this week?",
        "What's something you'd miss if it were gone?",
        "What made you feel connected to someone today?",
        "What's a lesson today taught you?",
        "What's one thing you can let go of tonight?",
    ]

    static let affirmations: [String] = [
        "I am allowed to take up space.",
        "Small steps still move me forward.",
        "I notice the good, even on hard days.",
        "I am enough, exactly as I am today.",
        "I can handle what today brings.",
        "My kindness makes a difference.",
        "I choose progress over perfection.",
        "I deserve rest without guilt.",
        "I am learning and growing every day.",
        "I trust myself to make good choices.",
        "Gratitude turns what I have into enough.",
        "I release what I can't control.",
        "My feelings are valid and they will pass.",
        "I bring something valuable to the people around me.",
        "I am calm, focused and ready.",
        "Every day is a fresh start.",
        "I speak to myself with kindness.",
        "I celebrate my small wins.",
        "I am worthy of good things.",
        "I can do hard things.",
        "I attract people who lift me up.",
        "I give myself permission to slow down.",
        "I am proud of how far I've come.",
        "My mind is clear and my heart is open.",
        "I welcome joy into my day.",
        "I am patient with my own journey.",
        "Today I choose to see what is going right.",
        "I am safe, supported and at peace.",
        "My best is always enough.",
        "I am grateful for this moment.",
    ]
}

/// Picks the same item for everyone on a given day, rotating daily. Pure and unit-tested.
enum DailyPick {
    static func index(for date: Date, count: Int, calendar: Calendar = .current) -> Int {
        guard count > 0 else { return 0 }
        let day = calendar.ordinality(of: .day, in: .era, for: date) ?? 0
        return ((day % count) + count) % count
    }

    static func prompt(for date: Date, calendar: Calendar = .current) -> String {
        Content.prompts[index(for: date, count: Content.prompts.count, calendar: calendar)]
    }

    static func affirmation(for date: Date, calendar: Calendar = .current) -> String {
        Content.affirmations[index(for: date, count: Content.affirmations.count, calendar: calendar)]
    }
}
