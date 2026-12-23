import SwiftUI

/// Spoken words with the dropped ones crossed out.
struct MessyText: View {
    let words: [MarkedWord]

    var body: some View { Text(Self.attributed(words)) }

    static func attributed(_ words: [MarkedWord]) -> AttributedString {
        var out = AttributedString()
        for w in words {
            out.append(AttributedString(w.gap))
            var part = AttributedString(w.text)
            if w.dropped {
                part[AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute.self] = Text.LineStyle.single
                part[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] = Color.secondary.opacity(0.7)
            }
            out.append(part)
        }
        return out
    }
}

/// Soft blue block with what was said.
struct MessyBlock: View {
    let words: [MarkedWord]
    var lines: Int? = nil

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Kit.blue)
                .accessibilityHidden(true)
            MessyText(words: words)
                .font(.subheadline)
                .lineLimit(lines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Small round arrow between the messy and the neat text.
struct NeatArrow: View {
    var body: some View {
        Image(systemName: "arrow.down")
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 30, height: 30)
            .background(Kit.gradient, in: Circle())
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}

/// Card: what was said, an arrow, and the neat text.
struct MessyNeatCard: View {
    let raw: String
    let neat: String
    var neatLines: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            MessyBlock(words: MessyMarkup.compare(raw: raw, polished: neat), lines: neatLines == nil ? nil : 3)
            NeatArrow()
            Text(neat)
                .font(.body.weight(.medium))
                .foregroundStyle(Color.primary)
                .lineLimit(neatLines)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
        }
        .kitCard()
    }
}

/// The example on the home screen until there is a real dictation. It runs through the real built-in cleaner.
enum NeatExample {
    static let raw = "hi Sam um I am running late. Let's meet at 5 no wait 6. Bring the the slides you know."
    static func neat(_ style: FlowStyle) -> String { TextCleaner.apply(style, to: raw) }
}

/// Square soft-blue icon. Use as a Button label together with `.accessibilityLabel`.
struct SquareIcon: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Kit.blue)
            .frame(width: 50, height: 54)
            .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
    }
}

/// The result of the current dictation: messy words, style row, neat text and what to do with it.
struct ResultCard: View {
    let entry: DictationEntry
    let limitHit: Bool
    let isBusy: Bool
    let isPro: Bool
    let onStyle: (FlowStyle) -> Void
    let onCopy: () -> Void
    let onEdit: () -> Void
    let onNew: () -> Void
    let onUpgrade: () -> Void
    @State private var showAll = false

    private var showsMessy: Bool { !limitHit && entry.raw != entry.polished }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if limitHit { limitBanner }
            if showsMessy { messy }
            StyleStrip(selected: entry.style, isPro: isPro, onSelect: onStyle)
                .disabled(isBusy)
            Divider()
            caption
            Text(entry.polished)
                .font(.title3)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isBusy ? 0.4 : 1)
                .accessibilityIdentifier("resultText")
            actions
        }
        .kitCard()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("resultCard")
    }

    private var limitBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("You've used your \(WordAllowance.weeklyLimit.formatted()) free words this week. Here's your raw transcript.")
                .font(.footnote)
                .accessibilityIdentifier("limitBanner")
            Button(action: onUpgrade) {
                Text("Unlock Unlimited")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("limitUpgradeButton")
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var messy: some View {
        Button { withAnimation { showAll.toggle() } } label: {
            MessyBlock(words: MessyMarkup.compare(raw: entry.raw, polished: entry.polished), lines: showAll ? nil : 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("What you said: \(entry.raw)")
        .accessibilityHint(showAll ? "Shows less" : "Shows everything you said")
        .accessibilityIdentifier("originalToggle")
    }

    private var caption: some View {
        HStack(spacing: 6) {
            Label(limitHit ? "Raw transcript" : entry.style.title, systemImage: limitHit ? "waveform" : entry.style.icon)
                .fontWeight(.semibold)
                .foregroundStyle(Kit.blue)
            Spacer(minLength: 8)
            if isBusy {
                ProgressView()
            } else if !limitHit {
                Text("\(entry.words.formatted()) words").foregroundStyle(.secondary)
            }
        }
        .font(.caption)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onCopy) { Label("Copy", systemImage: "doc.on.doc").lineLimit(1).minimumScaleFactor(0.7) }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("copyButton")
            ShareLink(item: entry.polished) { SquareIcon(systemName: "square.and.arrow.up") }
                .buttonStyle(.plain)
                .accessibilityLabel("Share")
                .accessibilityIdentifier("shareButton")
            Button(action: onEdit) { SquareIcon(systemName: "pencil") }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit")
                .accessibilityIdentifier("editButton")
            Button(action: onNew) { SquareIcon(systemName: "plus") }
                .buttonStyle(.plain)
                .accessibilityLabel("New")
                .accessibilityIdentifier("newButton")
        }
        .disabled(isBusy)
    }
}
