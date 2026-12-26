import SwiftUI

/// Read-only library of suggested affirmations grouped by topic.
@MainActor
struct AffirmationsView: View {
    @EnvironmentObject private var router: AppRouter
    /// nil means "All".
    @Binding var selected: String?

    private var categories: [String] {
        if let selected { return [selected] }
        return AffirmationLibrary.categories
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBand
            topicChips
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(categories, id: \.self) { category in
                        section(category)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.white)
    }

    private var headerBand: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Affirmations")
                .font(Typo.font(28, .bold))
                .foregroundStyle(Palette.navy)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("affirmationsTitle")
            Text("Tap any one to read it")
                .font(Typo.font(15))
                .foregroundStyle(Palette.blue)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.band)
    }

    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil)
                ForEach(AffirmationLibrary.categories, id: \.self) { category in
                    chip(category, category)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func chip(_ label: String, _ value: String?) -> some View {
        let isSelected = selected == value
        return Button {
            selected = value
        } label: {
            Text(label)
                .font(Typo.font(14, .semibold))
                .foregroundStyle(isSelected ? Color.white : Palette.navy)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(isSelected ? Palette.blue : Palette.band, in: RoundedRectangle(cornerRadius: 20))
                .animation(.easeInOut(duration: 0.15), value: isSelected)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityIdentifier("topic-\(label)")
    }

    private func section(_ category: String) -> some View {
        let ideas = AffirmationLibrary.ideas(for: category)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: AffirmationLibrary.icon(for: category))
                    .font(.system(size: 17))
                    .foregroundStyle(Palette.navy)
                    .accessibilityHidden(true)
                Text(category)
                    .font(Typo.font(18, .bold))
                    .foregroundStyle(Palette.navy)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("section-\(category)")
            }
            .padding(.horizontal, 4)
            .padding(.top, 16)
            .padding(.bottom, 8)
            ForEach(Array(ideas.enumerated()), id: \.offset) { index, idea in
                Button {
                    router.push(.reading(category: category, index: index))
                } label: {
                    Text(idea.text)
                        .font(Typo.serif(17))
                        .lineHeight(1.4, size: 17)
                        .foregroundStyle(Palette.navy)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(18)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.blue.opacity(0.35), lineWidth: 0.5))
                        .contentShape(RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                .padding(.vertical, 5)
                .accessibilityIdentifier("idea-\(category)-\(index)")
            }
        }
    }
}

/// Full-screen reading view. Swipe, chevrons and dots move through the affirmations of one topic.
@MainActor
struct ReadingView: View {
    let category: String
    let initialIndex: Int
    @EnvironmentObject private var router: AppRouter
    @State private var index: Int
    @State private var opened = false

    init(category: String, initialIndex: Int) {
        self.category = category
        self.initialIndex = initialIndex
        _index = State(initialValue: max(0, initialIndex))
    }

    private var ideas: [AffirmationIdea] { AffirmationLibrary.ideas(for: category) }

    var body: some View {
        let count = ideas.count
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                IconButton(symbol: "arrow.left", label: "Back", id: "readingBack", color: Palette.navy) {
                    router.pop()
                }
                Text(category)
                    .font(Typo.font(15, .semibold))
                    .foregroundStyle(Palette.blue)
                    .accessibilityIdentifier("readingCategory")
                Spacer(minLength: 0)
            }
            .padding(.leading, 4)
            .padding(.trailing, 16)
            .padding(.top, 4)

            TabView(selection: $index) {
                ForEach(Array(ideas.enumerated()), id: \.offset) { position, idea in
                    Text(idea.text)
                        .font(Typo.serif(24))
                        .lineHeight(1.5, size: 24)
                        .foregroundStyle(Palette.navy)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 32)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("readingText-\(position)")
                        .tag(position)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            HStack(spacing: 0) {
                IconButton(symbol: "chevron.left", label: "Previous", id: "readingPrevious", size: 26, color: Palette.navy) {
                    go(-1)
                }
                .disabled(index <= 0)
                Spacer(minLength: 0)
                HStack(spacing: 6) {
                    ForEach(0..<count, id: \.self) { position in
                        Circle()
                            .fill(position == index ? Palette.blue : Palette.blue.opacity(0.3))
                            .frame(width: position == index ? 9 : 7, height: position == index ? 9 : 7)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: index)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(index + 1) of \(count)")
                .accessibilityIdentifier("readingDots")
                Spacer(minLength: 0)
                IconButton(symbol: "chevron.right", label: "Next", id: "readingNext", size: 26, color: Palette.navy) {
                    go(1)
                }
                .disabled(index >= count - 1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .screenFrame(background: Palette.band)
        .onAppear {
            guard !opened else { return }
            opened = true
            // Opening the reader counts as reading an affirmation.
            Analytics.shared.logAffirmationRead(topic: category)
        }
    }

    private func go(_ delta: Int) {
        let next = index + delta
        guard next >= 0, next < ideas.count else { return }
        withAnimation(.easeInOut(duration: 0.25)) { index = next }
    }
}
