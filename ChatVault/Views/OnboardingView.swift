import SwiftUI

/// "How to export a chat": generic steps that work for common messaging apps.
@MainActor
struct OnboardingView: View {
    @Environment(\.dismiss) private var dismiss

    private let steps: [(title: String, detail: String)] = [
        ("Open the chat", "In your messaging app, open the chat you want to keep."),
        ("Tap the contact or group name", "It's at the top of the chat."),
        ("Tap Export Chat", "Scroll down to find it. Attach Media adds photos, videos and voice notes."),
        ("Choose Chat Vault", "Or save the file, then import it here with the + button."),
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                KitHero(title: "How to export a chat", subtitle: "Keep a private, searchable copy.") {
                    EmptyView()
                } extra: {
                    journey
                }
                .padding(.top, 8)
                KitSheet {
                    ForEach(0..<steps.count, id: \.self) { index in stepCard(index) }
                    notes
                }
            }
            .padding(.bottom, 16)
        }
        .background(Kit.page.ignoresSafeArea())
        .accessibilityIdentifier("onboarding")
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    /// Chat → exported file → vault.
    private var journey: some View {
        HStack(spacing: 10) {
            journeyIcon("bubble.left.and.bubble.right.fill")
            arrow
            journeyIcon("doc.zipper")
            arrow
            VaultDoor(size: 84, symbol: "lock.fill")
        }
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }

    private func journeyIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 24, weight: .semibold))
            .frame(width: 60, height: 60)
            .background(Color.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 16, weight: .bold)).opacity(0.85)
    }

    private func stepCard(_ index: Int) -> some View {
        HStack(spacing: 16) {
            GuideArt(step: index)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(index + 1)")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Kit.blue, in: Circle())
                Text(steps[index].title).font(.headline)
                Text(steps[index].detail).font(.footnote).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .kitCard()
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Everything stays on this iPhone. No account, no servers.", systemImage: "lock.fill")
            Label("Chat Vault shows only what's inside the file you export. It can't recover deleted messages.",
                  systemImage: "info.circle")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 4)
    }

    private var footer: some View {
        VStack(spacing: 8) {
            Button("Get Started") { dismiss() }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("onboardingDone")
            Text("Not affiliated with any messaging service.")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("disclaimer")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(Kit.page)
    }
}
