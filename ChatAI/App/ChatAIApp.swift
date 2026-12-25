import SwiftUI

@main
struct ChatAIApp: App {
    @StateObject private var store = ChatStore()
    @StateObject private var pro = ProStore()
    @StateObject private var usage = UsageMeter()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .environmentObject(pro)
                .environmentObject(usage)
                .task { await pro.load() }
        }
    }
}

/// Navigation destinations inside the home NavigationStack.
enum AppRoute: Hashable {
    case chat(UUID)
    /// A new chat that sends this question as soon as it opens.
    case ask(UUID, String)
    case assistants
    case history
}

/// A request to show the paywall, with an optional line explaining why.
struct PaywallRequest: Identifiable {
    let id = UUID()
    let reason: String?

    static let attachments = "Asking about documents and photos is part of Chat AI Pro."
    static let voice = "Read-aloud and voice input are part of Chat AI Pro."

    static func assistant(_ name: String) -> String {
        "\(name) is a Pro assistant. Free includes Chat, Email Writer, Summarize Text and Rewrite & Fix Grammar."
    }

    static func dailyLimit(_ limit: Int) -> String {
        "You've used today's \(limit) free messages. They refresh at midnight, or go unlimited with Pro."
    }
}
