import SwiftUI

/// The colour themes for a new presentation, shown after "New Slides". Drawn over Home, like the "Add file" sheet.
@MainActor
struct DeckTemplateSheet: View {
    @EnvironmentObject private var app: AppModel

    private let columns: [GridItem] = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture { app.deckTemplatesOpen = false }
            VStack(spacing: 0) {
                header
                // Scrolls when the phone lies on its side.
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(DeckTheme.allCases) { theme in
                            card(theme)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                }
                .frame(maxHeight: 310)
            }
            .padding(.bottom, 8)
            .background(RoundedRectangle(cornerRadius: 20).fill(Pal.surfaceWhite).ignoresSafeArea(edges: .bottom))
        }
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("Choose a template")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Pal.textPrimary)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("templateTitle")
            Spacer(minLength: 0)
            BarIcon(symbol: "xmark", label: "Close", id: "templateClose", tint: Pal.textSecondary) { app.deckTemplatesOpen = false }
        }
        .padding(.leading, 20)
        .padding(.trailing, 8)
        .padding(.top, 8)
    }

    private func card(_ theme: DeckTheme) -> some View {
        Button { app.newDeck(theme) } label: {
            VStack(spacing: 6) {
                sample(theme)
                Text(theme.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Pal.textPrimary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
        .accessibilityIdentifier("template-\(theme.rawValue)")
    }

    /// A small slide in the colours of the theme.
    private func sample(_ theme: DeckTheme) -> some View {
        let back: Color = Pal.color(hexString: theme.background) ?? Color.white
        let title: Color = Pal.color(hexString: theme.titleColor) ?? Color.black
        let text: Color = Pal.color(hexString: theme.textColor) ?? Color.black
        return VStack(alignment: .leading, spacing: 6) {
            Text("Title").font(.system(size: 17, weight: .bold)).foregroundStyle(title)
            Text("Your text here").font(.system(size: 11)).foregroundStyle(text)
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 104)
        .background(RoundedRectangle(cornerRadius: 8).fill(back))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Pal.borderGray, lineWidth: 1))
    }
}
