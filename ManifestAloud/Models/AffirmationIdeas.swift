import Foundation

/// Original affirmation library, written for this app. Exactly 10 per category.
struct AffirmationIdea: Hashable {
    let category: String
    let text: String
}

enum AffirmationLibrary {
    static let categories = ["Money", "Wealth", "Health", "Love", "Abundance", "Property"]

    /// SF Symbol per category.
    static func icon(for category: String) -> String {
        switch category {
        case "Money": return "banknote.fill"
        case "Wealth": return "diamond.fill"
        case "Health": return "heart.fill"
        case "Love": return "hands.sparkles.fill"
        case "Abundance": return "leaf.fill"
        case "Property": return "house.fill"
        default: return "sparkles"
        }
    }

    static func ideas(for category: String) -> [AffirmationIdea] {
        ideas.filter { $0.category == category }
    }

    static let ideas: [AffirmationIdea] = [
        AffirmationIdea(category: "Money", text: "Money flows to me easily, and I welcome it with open hands."),
        AffirmationIdea(category: "Money", text: "I am open to receiving more than I expected."),
        AffirmationIdea(category: "Money", text: "I deserve to be paid well for what I offer the world."),
        AffirmationIdea(category: "Money", text: "I release my fear around money and trust that I am supported."),
        AffirmationIdea(category: "Money", text: "Every day I grow more comfortable with having and keeping money."),
        AffirmationIdea(category: "Money", text: "I handle my money with calm, clear, confident decisions."),
        AffirmationIdea(category: "Money", text: "There is always enough, and more is on its way to me."),
        AffirmationIdea(category: "Money", text: "I am a good steward of what I have, and it grows."),
        AffirmationIdea(category: "Money", text: "I spend with intention and save with ease."),
        AffirmationIdea(category: "Money", text: "I am at peace with money, and money is at peace with me."),
        AffirmationIdea(category: "Wealth", text: "I am building lasting wealth, one steady step at a time."),
        AffirmationIdea(category: "Wealth", text: "Wealth is safe in my hands, and I let it grow."),
        AffirmationIdea(category: "Wealth", text: "I think like someone who is already prosperous."),
        AffirmationIdea(category: "Wealth", text: "My wealth allows me to be generous and free."),
        AffirmationIdea(category: "Wealth", text: "I am worthy of abundance in every form it takes."),
        AffirmationIdea(category: "Wealth", text: "Opportunities to prosper find me wherever I am."),
        AffirmationIdea(category: "Wealth", text: "I create value, and value returns to me many times over."),
        AffirmationIdea(category: "Wealth", text: "I am patient, and my wealth compounds quietly over time."),
        AffirmationIdea(category: "Wealth", text: "I welcome prosperity without guilt or fear."),
        AffirmationIdea(category: "Wealth", text: "Everything I build today supports the life I am creating."),
        AffirmationIdea(category: "Health", text: "I treat my body with patience and kindness."),
        AffirmationIdea(category: "Health", text: "I am healing at my own pace, and that is enough."),
        AffirmationIdea(category: "Health", text: "I listen to what my body needs and honor it."),
        AffirmationIdea(category: "Health", text: "Each breath I take steadies and restores me."),
        AffirmationIdea(category: "Health", text: "I am grateful for everything my body does for me today."),
        AffirmationIdea(category: "Health", text: "I choose calm, and my body softens in response."),
        AffirmationIdea(category: "Health", text: "I deserve rest, and I allow myself to receive it."),
        AffirmationIdea(category: "Health", text: "I move and nourish myself with care, not punishment."),
        AffirmationIdea(category: "Health", text: "I am gentle with myself on the hard days."),
        AffirmationIdea(category: "Health", text: "My wellbeing matters, and I make room for it."),
        AffirmationIdea(category: "Love", text: "I am worthy of deep, steady, honest love."),
        AffirmationIdea(category: "Love", text: "I give and receive love freely and without fear."),
        AffirmationIdea(category: "Love", text: "I am open to a relationship that feels safe and kind."),
        AffirmationIdea(category: "Love", text: "I am becoming the partner I would want to be loved by."),
        AffirmationIdea(category: "Love", text: "I let go of old hurt and make room for new warmth."),
        AffirmationIdea(category: "Love", text: "The love I seek is also seeking me."),
        AffirmationIdea(category: "Love", text: "I am loved, I am lovable, and I am loving."),
        AffirmationIdea(category: "Love", text: "I attract people who treat me with respect and care."),
        AffirmationIdea(category: "Love", text: "I love myself first, and that love overflows to others."),
        AffirmationIdea(category: "Love", text: "I am safe to be fully myself in love."),
        AffirmationIdea(category: "Abundance", text: "My life is full, and there is always room for more good."),
        AffirmationIdea(category: "Abundance", text: "I notice the abundance already around me."),
        AffirmationIdea(category: "Abundance", text: "Good things come to me from expected and unexpected places."),
        AffirmationIdea(category: "Abundance", text: "I am a magnet for opportunity and ease."),
        AffirmationIdea(category: "Abundance", text: "The more grateful I am, the more I have to be grateful for."),
        AffirmationIdea(category: "Abundance", text: "I trust that what I need arrives at the right time."),
        AffirmationIdea(category: "Abundance", text: "There is more than enough for everyone, including me."),
        AffirmationIdea(category: "Abundance", text: "I receive with gratitude and give with an open heart."),
        AffirmationIdea(category: "Abundance", text: "Abundance flows to me through many channels."),
        AffirmationIdea(category: "Abundance", text: "I live in a world that is generous and supportive."),
        AffirmationIdea(category: "Property", text: "I am ready to welcome a home that is truly mine."),
        AffirmationIdea(category: "Property", text: "The right place for me exists, and I am moving toward it."),
        AffirmationIdea(category: "Property", text: "I create a home that feels safe, warm, and peaceful."),
        AffirmationIdea(category: "Property", text: "I am capable of owning and caring for what is mine."),
        AffirmationIdea(category: "Property", text: "My space reflects the calm and order I want in my life."),
        AffirmationIdea(category: "Property", text: "I attract the resources to build the home I imagine."),
        AffirmationIdea(category: "Property", text: "I deserve a place where I feel settled and at ease."),
        AffirmationIdea(category: "Property", text: "Doors open for me as I move toward my own home."),
        AffirmationIdea(category: "Property", text: "I trust the right home will find me at the right time."),
        AffirmationIdea(category: "Property", text: "I am grounded, and my home grounds me."),
    ]
}
