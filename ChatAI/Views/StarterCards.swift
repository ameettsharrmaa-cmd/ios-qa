import SwiftUI

/// Card for one assistant: a small picture of what it makes, its name and one line. Use as a Button label.
struct StarterCard: View {
    let template: AssistantTemplate
    let locked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            StarterArt(templateID: template.id, icon: template.icon)
                .frame(maxWidth: .infinity)
                .frame(height: 84)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topTrailing) {
                    if locked { ProBadge().padding(7) }
                }
                .padding(.bottom, 6)
            Text(template.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
            Text(template.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2, reservesSpace: true)
        }
        .multilineTextAlignment(.leading)
        .kitCard(padding: 10)
        .contentShape(Rectangle())
    }
}

/// Small crown on things that need Pro.
struct ProBadge: View {
    var body: some View {
        Image(systemName: "crown.fill")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(Kit.blue, in: Circle())
            .accessibilityLabel("Pro")
    }
}

/// Two-column grid of starter cards.
struct StarterGrid: View {
    let templates: [AssistantTemplate]
    let isPro: Bool
    let open: (AssistantTemplate) -> Void

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(templates) { template in
                Button { open(template) } label: {
                    StarterCard(template: template, locked: template.isPro && !isPro)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("assistant-\(template.id)")
            }
        }
    }
}

/// Every assistant on one screen.
@MainActor
struct AssistantsView: View {
    let start: (AssistantTemplate) -> Void
    @EnvironmentObject var pro: ProStore
    @State private var paywall: PaywallRequest?

    init(start: @escaping (AssistantTemplate) -> Void) {
        self.start = start
    }

    var body: some View {
        ScrollView {
            StarterGrid(templates: AssistantTemplate.all, isPro: pro.isPro, open: open)
                .padding(16)
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Assistants")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $paywall) { request in PaywallView(reason: request.reason) }
    }

    private func open(_ template: AssistantTemplate) {
        if template.isPro && !pro.isPro {
            paywall = PaywallRequest(reason: PaywallRequest.assistant(template.name))
        } else {
            start(template)
        }
    }
}

// MARK: Pictures

/// Little drawing of an assistant's result, made of shapes so it follows light and dark mode.
/// Decorative: fixed sizes, hidden from VoiceOver.
struct StarterArt: View {
    let templateID: String
    let icon: String

    var body: some View {
        art.accessibilityHidden(true)
    }

    @ViewBuilder private var art: some View {
        switch templateID {
        case "email": email
        case "summarize": summarize
        case "rewrite": rewrite
        case "translate": translate
        case "social": social
        case "brainstorm": brainstorm
        case "eli5": explain
        case "study": study
        default: KitIconBox(systemName: icon, size: 44)
        }
    }

    private func line(_ width: CGFloat, strong: Bool = false) -> some View {
        Capsule()
            .fill(strong ? Kit.blue : Kit.blue.opacity(0.25))
            .frame(width: width, height: strong ? 6 : 4)
    }

    private func word(_ text: String, filled: Bool) -> some View {
        Text(text)
            .font(.system(size: 13, weight: .bold))
            .lineLimit(1)
            .foregroundStyle(filled ? Color.white : Kit.blue)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(filled ? Kit.blue : Kit.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var email: some View {
        VStack(alignment: .leading, spacing: 6) {
            line(38, strong: true)
            line(74)
            line(66)
            line(44)
        }
        .padding(11)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: "paperplane.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 26)
                .background(Kit.blue, in: Circle())
                .offset(x: 9, y: 8)
        }
    }

    private var summarize: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(0..<6, id: \.self) { index in line(index == 5 ? 22 : 38) }
            }
            Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(Kit.blue)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 4) {
                        Circle().fill(Kit.blue).frame(width: 6, height: 6)
                        line(26, strong: true)
                    }
                }
            }
        }
    }

    private var rewrite: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("their going")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .strikethrough(true, color: Kit.blue)
            HStack(spacing: 5) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 13, weight: .bold))
                Text("they’re going").font(.system(size: 14, weight: .bold))
            }
            .foregroundStyle(Kit.blue)
        }
    }

    private var translate: some View {
        HStack(spacing: 6) {
            word("Hello", filled: false)
            Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Kit.blue)
            word("Hola", filled: true)
        }
    }

    private var social: some View {
        HStack(spacing: 10) {
            Image(systemName: "cup.and.saucer.fill")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 52, height: 52)
                .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 7) {
                line(46, strong: true)
                line(38)
                Text("#cozy").font(.system(size: 11, weight: .bold)).foregroundStyle(Kit.blue)
            }
        }
    }

    private var brainstorm: some View {
        HStack(spacing: 10) {
            Image(systemName: "lightbulb.fill").font(.system(size: 30)).foregroundStyle(Kit.blue)
            VStack(alignment: .leading, spacing: 6) {
                numbered(1, width: 46)
                numbered(2, width: 34)
                numbered(3, width: 42)
            }
        }
    }

    private func numbered(_ number: Int, width: CGFloat) -> some View {
        HStack(spacing: 5) {
            Text("\(number)").font(.system(size: 10, weight: .heavy)).foregroundStyle(Kit.blue)
            line(width)
        }
    }

    private var explain: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "face.smiling.inverse").font(.system(size: 34)).foregroundStyle(Kit.blue)
            word("Oh, I see!", filled: false)
        }
    }

    private var study: some View {
        VStack(alignment: .leading, spacing: 6) {
            answer("A", width: 58, right: false)
            answer("B", width: 70, right: true)
            answer("C", width: 48, right: false)
        }
    }

    private func answer(_ letter: String, width: CGFloat, right: Bool) -> some View {
        HStack(spacing: 7) {
            Text(letter)
                .font(.system(size: 9, weight: .heavy))
                .foregroundStyle(right ? Color.white : Kit.blue)
                .frame(width: 18, height: 18)
                .background(right ? Kit.blue : Kit.card, in: Circle())
            line(width, strong: right)
        }
    }
}
