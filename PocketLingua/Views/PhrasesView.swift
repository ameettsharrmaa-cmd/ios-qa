import SwiftUI

/// Bundled English travel phrases, translated by the same engine as everything else.
@MainActor
struct PhrasesView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var history: HistoryStore
    @EnvironmentObject var speech: SpeechOutput
    @State private var topicID = Phrasebook.topics[0].id
    @State private var openID: String?
    @State private var busyID: String?
    @State private var errorText: String?
    @State private var picking = false
    /// Phrases are in English, so an English target is replaced here only.
    @State private var chosenTarget: String?

    private var target: String {
        if let chosenTarget { return chosenTarget }
        let english = LanguageMatch.parts(Phrasebook.languageID).code
        if LanguageMatch.parts(model.pair.target).code != english { return model.pair.target }
        if let source = model.pair.source, LanguageMatch.parts(source).code != english { return source }
        return LanguageMatch.best("es", in: model.languages.map { $0.id }) ?? "es"
    }

    private var topic: PhraseTopic { Phrasebook.topics.first { $0.id == topicID } ?? Phrasebook.topics[0] }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                languageCard
                topicChips
                PackBanner(source: Phrasebook.languageID, target: target)
                if let errorText { ErrorCard(message: errorText) }
                ForEach(topic.phrases) { card($0) }
            }
            .padding(16)
        }
        .background(Kit.page)
        .navigationTitle("Phrasebook")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $picking) { picker }
        .onDisappear { speech.stop() }
    }

    private var picker: some View {
        LanguagePicker(title: "Phrases in",
                       groups: [LanguageGroup(title: "\(model.languages.count) languages", languages: model.languages)],
                       selected: target, allowsAuto: false) { id in
            chosenTarget = id
            openID = nil
            errorText = nil
        }
    }

    private var languageCard: some View {
        Button { picking = true } label: {
            HStack(spacing: 12) {
                LangBadge(id: target, onBlue: true)
                Text(LanguageNames.name(target)).font(.headline)
                Spacer()
                Image(systemName: "chevron.down").font(.subheadline.bold()).accessibilityHidden(true)
            }
            .foregroundStyle(.white)
            .padding(14)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: Kit.cardRadius, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Phrases in \(LanguageNames.name(target))")
        .accessibilityHint("Changes the language")
        .accessibilityIdentifier("phraseLanguage")
    }

    private var topicChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Phrasebook.topics) { item in topicChip(item) }
            }
        }
    }

    private func topicChip(_ item: PhraseTopic) -> some View {
        Button {
            topicID = item.id
            openID = nil
            errorText = nil
        } label: { KitChip(title: item.title, selected: item.id == topicID).frame(minHeight: 44) }
            .buttonStyle(.plain)
            .accessibilityAddTraits(item.id == topicID ? [.isSelected] : [])
            .accessibilityIdentifier("topic-\(item.id)")
    }

    private func card(_ phrase: TravelPhrase) -> some View {
        let translation = model.phraseResults[AppModel.phraseKey(phrase, target)]
        let isOpen = openID == phrase.id
        return VStack(alignment: .leading, spacing: 12) {
            Button { tap(phrase) } label: {
                HStack(spacing: 12) {
                    KitIconBox(systemName: topic.icon, solid: isOpen, size: 40)
                    Text(phrase.text).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if busyID == phrase.id { ProgressView() }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(busyID != nil)
            .accessibilityIdentifier("phraseRow")
            if isOpen, let translation { opened(phrase, translation) }
        }
        .kitCard()
    }

    private func opened(_ phrase: TravelPhrase, _ translation: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(translation)
                .font(.title3.bold())
                .foregroundStyle(Kit.blue)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("phraseTranslation")
            HStack(spacing: 10) {
                SpeakButton(text: translation, languageID: target, key: "phrase")
                Button { model.copy(translation) } label: { ActionIcon(systemName: "doc.on.doc") }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Copy translation")
                    .accessibilityIdentifier("copyPhrase")
                Spacer()
                starButton(phrase, translation)
            }
        }
    }

    private func starButton(_ phrase: TravelPhrase, _ translation: String) -> some View {
        let saved = history.entries.first {
            $0.kind == .phrase && $0.sourceText == phrase.text && $0.targetID == target
        }
        let starred = saved?.isFavorite ?? false
        return Button {
            if let saved {
                history.toggleFavorite(saved.id)
            } else {
                history.add(TranslationEntry(kind: .phrase, sourceID: Phrasebook.languageID, targetID: target,
                                             sourceText: phrase.text, targetText: translation, isFavorite: true))
            }
        } label: { ActionIcon(systemName: starred ? "star.fill" : "star") }
            .buttonStyle(.plain)
            .accessibilityLabel(starred ? "Remove from favorites" : "Add to favorites")
            .accessibilityIdentifier("favoritePhrase")
    }

    private func tap(_ phrase: TravelPhrase) {
        speech.stop()
        errorText = nil
        if openID == phrase.id {
            openID = nil
            return
        }
        busyID = phrase.id
        let language = target
        Task {
            do {
                try await model.translatePhrase(phrase, to: language)
                withAnimation { openID = phrase.id }
            } catch {
                errorText = model.message(for: error)
            }
            busyID = nil
        }
    }
}
