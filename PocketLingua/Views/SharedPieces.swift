import SwiftUI

struct ActionIcon: View {
    let systemName: String
    var onBlue = false
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(onBlue ? Color.white : Kit.blue)
            .frame(width: 44, height: 44)
            .background(onBlue ? AnyShapeStyle(Color.white.opacity(0.2)) : AnyShapeStyle(Kit.tint), in: Circle())
            .contentShape(Circle())
    }
}

/// Speak button that turns into "stop" while reading.
@MainActor
struct SpeakButton: View {
    let text: String
    let languageID: String
    let key: String
    var onBlue = false
    @EnvironmentObject var speech: SpeechOutput
    @EnvironmentObject var model: AppModel

    var body: some View {
        let speaking = speech.speakingKey == key
        Button {
            if !speech.toggle(text, languageID: languageID, key: key) {
                model.show("No \(LanguageNames.name(languageID)) voice on this iPhone")
            }
        } label: {
            ActionIcon(systemName: speaking ? "stop.fill" : "speaker.wave.2.fill", onBlue: onBlue)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(speaking ? "Stop" : "Listen in \(LanguageNames.name(languageID))")
        .accessibilityIdentifier("speak-\(key)")
    }
}

/// Speak, copy, share and favorite for one translation.
@MainActor
struct EntryActions: View {
    let entry: TranslationEntry
    var onBlue = false
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var history: HistoryStore

    var body: some View {
        let favorite = history.entry(entry.id)?.isFavorite ?? false
        HStack(spacing: 10) {
            SpeakButton(text: entry.targetText, languageID: entry.targetID, key: "result", onBlue: onBlue)
            Button { model.copy(entry.targetText) } label: { ActionIcon(systemName: "doc.on.doc", onBlue: onBlue) }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy translation")
                .accessibilityIdentifier("copyButton")
            ShareLink(item: entry.targetText) { ActionIcon(systemName: "square.and.arrow.up", onBlue: onBlue) }
                .buttonStyle(.plain)
                .accessibilityLabel("Share translation")
                .accessibilityIdentifier("shareButton")
            Spacer(minLength: 0)
            Button { history.toggleFavorite(entry.id) } label: {
                ActionIcon(systemName: favorite ? "star.fill" : "star", onBlue: onBlue)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(favorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityIdentifier("favoriteButton")
        }
    }
}

/// Blue card with the translated text.
@MainActor
struct ResultCard: View {
    let entry: TranslationEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                LangBadge(id: entry.targetID, onBlue: true, size: 32)
                Text(LanguageNames.name(entry.targetID)).font(.subheadline.weight(.semibold))
            }
            Text(entry.targetText)
                .font(.title2.weight(.semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("resultText")
            EntryActions(entry: entry, onBlue: true)
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// History row: open on tap, star on the right.
@MainActor
struct EntryRow: View {
    let entry: TranslationEntry
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var history: HistoryStore

    var body: some View {
        HStack(spacing: 4) {
            Button { model.open(.entry(entry.id)) } label: { content }
                .buttonStyle(.plain)
                .accessibilityIdentifier("entryRow")
            Button { history.toggleFavorite(entry.id) } label: {
                Image(systemName: entry.isFavorite ? "star.fill" : "star")
                    .foregroundStyle(entry.isFavorite ? Kit.blue : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.isFavorite ? "Remove from favorites" : "Add to favorites")
            .accessibilityIdentifier("rowFavorite")
        }
        .kitCard(padding: 12)
    }

    private var content: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: entry.kind.icon, solid: false, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.targetText).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(2)
                Text(entry.sourceText).font(.caption).foregroundStyle(Color.secondary).lineLimit(1)
                HStack(spacing: 4) {
                    Text(LanguageMatch.parts(entry.sourceID).code.uppercased())
                    Image(systemName: "arrow.right").accessibilityLabel("to")
                    Text(LanguageMatch.parts(entry.targetID).code.uppercased())
                }
                .font(.caption2.weight(.bold))
                .foregroundStyle(Kit.blue)
            }
            Spacer(minLength: 0)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct ErrorCard: View {
    let message: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Kit.blue).accessibilityHidden(true)
            Text(message).font(.subheadline).accessibilityIdentifier("errorText")
        }
        .kitCard()
    }
}

/// White card that opens another screen.
struct LinkCard: View {
    let systemName: String
    let title: String
    let subtitle: String
    var body: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: systemName)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(Color.primary)
                Text(subtitle).font(.subheadline).foregroundStyle(Color.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").foregroundStyle(Color.secondary).accessibilityHidden(true)
        }
        .multilineTextAlignment(.leading)
        .kitCard()
        .contentShape(Rectangle())
    }
}

/// Remaining free uses; opens the paywall. Hidden with Pro.
@MainActor
struct QuotaLabel: View {
    let remaining: Int
    let limit: Int
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pro: ProStore

    var body: some View {
        if !pro.isPro {
            Button { model.showPaywall = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bolt.fill")
                    Text("\(remaining) of \(limit) free left today")
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Kit.blue)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("quotaLabel")
        }
    }
}

/// Places words side by side and wraps them like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 8

    private struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(_ maxWidth: CGFloat, _ subviews: Subviews) -> [Row] {
        var result: [Row] = []
        var row = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            if size.width > maxWidth { size = subviews[index].sizeThatFits(ProposedViewSize(width: maxWidth, height: nil)) }
            let gap: CGFloat = row.items.isEmpty ? 0 : spacing
            if !row.items.isEmpty && row.width + gap + size.width > maxWidth {
                result.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append((index: index, size: size))
        }
        if !row.items.isEmpty { result.append(row) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        let lines = rows(maxWidth, subviews)
        let height = lines.reduce(CGFloat(0)) { $0 + $1.height } + lineSpacing * CGFloat(max(lines.count - 1, 0))
        let widest = lines.map { $0.width }.max() ?? 0
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.minX
            for item in row.items {
                let point = CGPoint(x: x, y: y + (row.height - item.size.height) / 2)
                subviews[item.index].place(at: point, proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }
}
