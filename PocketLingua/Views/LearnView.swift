import SwiftUI

@MainActor
struct LearnView: View {
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var model: AppModel
    @State private var opened: WordRecord?
    @State private var limit = 30

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                hero
                KitSheet {
                    review
                    Button { model.open(.phrases) } label: {
                        LinkCard(systemName: "text.book.closed.fill", title: "Phrasebook", subtitle: "Travel basics")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("phrasebookRow")
                    words
                }
            }
            .padding(.bottom, 16)
        }
        .background(Kit.page)
        .sheet(item: $opened) { word in WordSheet(conceptID: word.conceptID, original: nil) }
    }

    private var hero: some View {
        let known = learn.words.filter { $0.known }.count
        return KitHero(eyebrow: "I'm learning", title: LanguageNames.name(learn.learnID)) {
            LangBadge(id: learn.learnID, onBlue: true, size: 44)
        } extra: {
            HStack(spacing: 0) {
                stat("\(learn.streak)", learn.streak == 1 ? "day in a row" : "days in a row", "statStreak")
                stat("\(learn.today.newWords)", "new today", "statNew")
                stat("\(known)", "known", "statKnown")
            }
            .kitGlass()
        }
    }

    private func stat(_ value: String, _ label: String, _ id: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title.bold())
            Text(label).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }

    private var review: some View {
        let due = learn.dueCount
        return Button { model.open(.review) } label: {
            Label(due == 0 ? "Nothing to review yet" : "Review \(due) \(due == 1 ? "word" : "words")",
                  systemImage: "rectangle.on.rectangle.angled")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(due == 0)
        .accessibilityIdentifier("reviewButton")
    }

    @ViewBuilder private var words: some View {
        let all = learn.words
        if all.isEmpty {
            KitEmpty(systemName: "character.bubble.fill", title: "Your words go here",
                     message: "Mix a sentence to meet your first words.")
        } else {
            KitSectionTitle(all.count == 1 ? "1 word" : "\(all.count) words")
            LazyVStack(spacing: 10) {
                ForEach(all.prefix(limit)) { word in row(word) }
            }
            if all.count > limit {
                Button("Show more") { limit += 30 }.buttonStyle(KitSecondaryButtonStyle())
            }
        }
    }

    private func row(_ word: WordRecord) -> some View {
        Button { opened = word } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(word.text).font(.headline).foregroundStyle(Color.primary)
                    Text(learn.word(word.conceptID, learn.speakID)?.text ?? "").font(.subheadline).foregroundStyle(Color.secondary)
                }
                Spacer(minLength: 0)
                boxes(word)
            }
            .kitCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("word-\(word.conceptID)")
    }

    /// Five dots for the review boxes.
    private func boxes(_ word: WordRecord) -> some View {
        HStack(spacing: 4) {
            ForEach(1...ReviewSchedule.lastBox, id: \.self) { box in
                Circle().fill(box <= word.box ? Kit.blue : Kit.tint).frame(width: 8, height: 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(word.known ? "Known" : "Step \(word.box) of \(ReviewSchedule.lastBox)")
    }
}

@MainActor
struct ReviewView: View {
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var speech: SpeechOutput
    @Environment(\.dismiss) private var dismiss
    @State private var cards: [ReviewCard] = []
    @State private var loaded = false
    @State private var index = 0
    @State private var chosen: String?
    @State private var right = 0

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                if index < cards.count {
                    ProgressView(value: Double(index), total: Double(cards.count)).accessibilityLabel("Progress")
                    cardView(cards[index])
                } else if loaded {
                    done
                }
            }
            .padding(16)
        }
        .background(Kit.page)
        .navigationTitle("Review")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            guard !loaded else { return }
            cards = learn.reviewCards(hasVoice: speech.hasVoice(learn.learnID))
            loaded = true
        }
        .onDisappear { speech.stop() }
    }

    private func cardView(_ card: ReviewCard) -> some View {
        VStack(spacing: 14) {
            question(card)
            ForEach(card.options, id: \.self) { option in optionButton(card, option) }
            if chosen != nil {
                Button("Next") { next() }.buttonStyle(KitPrimaryButtonStyle()).accessibilityIdentifier("reviewNext")
            }
        }
    }

    private func question(_ card: ReviewCard) -> some View {
        VStack(spacing: 10) {
            switch card.kind {
            case .match:
                Text("What does it mean?").font(.subheadline).opacity(0.9)
                Text(card.word.text).font(.system(.largeTitle, design: .rounded).bold())
                if let roman = learn.word(card.word.conceptID, card.word.languageID)?.roman { Text(roman).font(.title3) }
            case .listen:
                Text("What do you hear?").font(.subheadline).opacity(0.9)
                Button { speech.toggle(card.word.text, languageID: card.word.languageID, key: "review") } label: {
                    Image(systemName: "speaker.wave.3.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(Kit.blue)
                        .frame(width: 88, height: 88)
                        .background(.white, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Play the word")
                .accessibilityIdentifier("reviewPlay")
            case .gap(let before, let after):
                Text("Your sentence").font(.subheadline).opacity(0.9)
                Text(before + "____" + after).font(.title2.bold())
                    .accessibilityLabel(before + " blank " + after)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: 170)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reviewQuestion")
    }

    private func optionButton(_ card: ReviewCard, _ option: String) -> some View {
        let isAnswer = option == card.answer
        let answered = chosen != nil
        let highlighted = answered && isAnswer
        return Button { choose(card, option) } label: {
            HStack {
                Text(option).font(.headline).foregroundStyle(highlighted ? Color.white : Color.primary)
                Spacer()
                if highlighted {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.white).accessibilityLabel("Right answer")
                } else if chosen == option {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("Not this one")
                }
            }
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(highlighted ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.card),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(answered)
        .accessibilityIdentifier("reviewOption")
    }

    private var done: some View {
        VStack(spacing: 16) {
            KitEmpty(systemName: "checkmark.seal.fill", title: cards.isEmpty ? "Nothing to review" : "\(right) of \(cards.count) right",
                     message: cards.isEmpty ? "Mix a few more sentences first." : "Missed words come back sooner.")
            Button("Done") { dismiss() }.buttonStyle(KitPrimaryButtonStyle()).accessibilityIdentifier("reviewDone")
        }
    }

    private func choose(_ card: ReviewCard, _ option: String) {
        guard chosen == nil else { return }
        let correct = option == card.answer
        chosen = option
        if correct { right += 1 }
        UINotificationFeedbackGenerator().notificationOccurred(correct ? .success : .warning)
        learn.answer(card, correct: correct)
    }

    private func next() {
        speech.stop()
        chosen = nil
        withAnimation { index += 1 }
    }
}
