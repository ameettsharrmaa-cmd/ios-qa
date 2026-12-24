import SwiftUI

/// Plan, safety notes, photo tips, where the photos go, and the legal links.
@MainActor
struct SettingsView: View {
    let showPaywall: () -> Void
    @EnvironmentObject var pro: ProStore
    @State private var restoring = false
    @State private var restoreMessage: String?

    private static let subscriptions = URL(string: "https://apps.apple.com/account/subscriptions")!

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    var body: some View {
        HeroPage {
            KitHero(title: "Settings", subtitle: pro.isPro ? "Plant ID Pro is active" : "You're on the free plan") {
                HeroCrown(action: showPaywall)
            }
        } content: {
            planCard
            SafetyCard()
            PhotoTips()
            privacyCard
            links
            Text("Plant ID \(version)").font(.footnote).foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
        .alert("Restore Purchases", isPresented: Binding(get: { restoreMessage != nil }, set: { if !$0 { restoreMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(restoreMessage ?? "")
        }
    }

    private var planCard: some View {
        VStack(spacing: 0) {
            if !pro.isPro {
                Button(action: showPaywall) { row("crown.fill", "Go Pro") }
                    .accessibilityIdentifier("settingsGoPro")
                Divider()
            }
            Button(action: restore) { row("arrow.clockwise", "Restore Purchases") }
                .disabled(restoring)
                .accessibilityIdentifier("settingsRestore")
            Divider()
            Link(destination: Self.subscriptions) { row("creditcard", "Manage Subscription") }
        }
        .buttonStyle(.plain)
        .kitCard(padding: 6)
    }

    private var privacyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitSectionTitle("Your photos")
            IconLine(systemName: "iphone", text: "My Garden stays on this iPhone.")
            IconLine(systemName: "paperplane", text: "Only when you tap Identify, photos are sent to the Pl@ntNet identification service. Plant ID's server does not store them.")
        }
        .kitCard()
    }

    private var links: some View {
        VStack(spacing: 0) {
            Link(destination: AppLinks.plantnet) { row("leaf", "Identification by Pl@ntNet") }
            Divider()
            Link(destination: AppLinks.terms) { row("doc.text", "Terms of Use") }
            Divider()
            Link(destination: AppLinks.privacy) { row("hand.raised", "Privacy Policy") }
        }
        .buttonStyle(.plain)
        .kitCard(padding: 6)
    }

    private func row(_ icon: String, _ title: String) -> some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: icon, solid: false, size: 36)
            Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Color.primary).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 8)
        .frame(minHeight: 54)
        .contentShape(Rectangle())
    }

    private func restore() {
        restoring = true
        Task {
            await pro.restore()
            restoring = false
            restoreMessage = pro.isPro ? "Plant ID Pro is active." : "No previous purchase was found for this Apple ID."
        }
    }
}

/// What a photo match can and cannot tell.
struct SafetyCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            KitSectionTitle("Stay safe")
            IconLine(systemName: "fork.knife", text: "Never eat or use a plant because of a photo match. Ask an expert.")
            IconLine(systemName: "pawprint", text: "Pet warnings cover common houseplants only. No warning does not mean safe.")
            IconLine(systemName: "percent", text: "The percentage is a similarity score, not proof.")
        }
        .kitCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("safetyCard")
    }
}
