import SwiftUI

/// Say or type a sentence; some of its words come back in the learning language.
@MainActor
struct MixView: View {
    let listenAtStart: Bool
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var speech: SpeechOutput
    @StateObject private var listener = SpeechListener()
    @State private var text = ""
    @State private var result: MixResult?
    @State private var busy = false
    @State private var errorText: String?
    @State private var opened: MixSwap?
    @State private var saying = false
    @State private var didStart = false
    @FocusState private var editing: Bool

    private var isBlank: Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                MixPairBar(onChange: clearResult).kitCard(padding: 10).disabled(listener.isListening || busy)
                if !learn.isInBank(learn.learnID) { PackBanner(source: learn.speakID, target: learn.learnID) }
                input
                if let errorText { ErrorCard(message: errorText) }
                if let result {
                    if result.swaps.isEmpty { nothing(result) } else { mixed(result) }
                }
                levelCard
                QuotaLabel(remaining: learn.remainingToday, limit: FreePlan.dailyMixes)
            }
            .padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Kit.page)
        .navigationTitle("Mix & Learn")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editing = false }.accessibilityIdentifier("keyboardDone")
            }
        }
        .sheet(item: $opened) { swap in
            WordSheet(conceptID: swap.conceptID, original: swap.original)
        }
        .sheet(isPresented: $saying) {
            if let result { SayItView(result: result) }
        }
        .onAppear {
            learn.refreshQuota()
            if listenAtStart && !didStart && SpeechListener.canListen(learn.speakID) { startListening() }
            didStart = true
        }
        .onDisappear {
            listener.cancel()
            speech.stop()
        }
        .onChange(of: listener.ended) { _, ended in
            if ended && listener.isListening { finishListening() }
        }
    }

    // MARK: Input

    private var input: some View {
        VStack(spacing: 14) {
            if listener.isListening {
                Text(listener.text.isEmpty ? "Listening…" : listener.text)
                    .font(.title3.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 60)
                    .accessibilityIdentifier("heardText")
                KitWaveform(levels: listener.levels, color: Kit.blue).frame(height: 44)
            } else {
                TextField("Type a sentence", text: $text, axis: .vertical)
                    .font(.title3)
                    .lineLimit(2...6)
                    .focused($editing)
                    .accessibilityIdentifier("mixField")
            }
            HStack(spacing: 12) {
                if SpeechListener.canListen(learn.speakID) { micButton }
                Button { mix() } label: {
                    if busy { ProgressView().tint(.white) } else { Label("Mix", systemImage: "shuffle") }
                }
                .buttonStyle(KitPrimaryButtonStyle())
                .disabled(isBlank || busy || listener.isListening)
                .accessibilityIdentifier("mixButton")
            }
            if !SpeechListener.canListen(learn.speakID) {
                Text("This iPhone can't listen to \(LanguageNames.name(learn.speakID)) offline. Typing works.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("noListening")
            }
        }
        .kitCard(padding: 16)
    }

    private var micButton: some View {
        Button { listener.isListening ? finishListening() : startListening() } label: {
            Image(systemName: listener.isListening ? "stop.fill" : "mic.fill")
                .font(.title2.weight(.semibold))
                .foregroundStyle(listener.isListening ? Color.red : Kit.blue)
                .frame(width: 64, height: 54)
                .background(Kit.tint, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(listener.isListening ? "Stop and mix" : "Speak")
        .accessibilityIdentifier("mixMic")
    }

    private var levelCard: some View {
        VStack(spacing: 6) {
            Slider(value: levelBinding, in: 0...2, step: 1)
                .accessibilityLabel("How much to mix")
                .accessibilityValue(learn.level.title)
                .accessibilityIdentifier("levelSlider")
            HStack {
                ForEach(MixLevel.allCases) { level in
                    Button { setLevel(level) } label: {
                        HStack(spacing: 4) {
                            Text(level.title)
                            if level == .most && !pro.isPro { Image(systemName: "crown.fill").accessibilityLabel("Pro") }
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(level == learn.level ? Kit.blue : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: alignment(level))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(level == learn.level ? [.isSelected] : [])
                    .accessibilityIdentifier("level-\(level.rawValue)")
                }
            }
        }
        .disabled(busy)
        .kitCard()
    }

    private func alignment(_ level: MixLevel) -> Alignment {
        switch level {
        case .few: return .leading
        case .half: return .center
        case .most: return .trailing
        }
    }

    private var levelBinding: Binding<Double> {
        Binding(get: { Double(learn.level.rawValue) }, set: { value in
            if let level = MixLevel(rawValue: Int(value.rounded())), level != learn.level { setLevel(level) }
        })
    }

    // MARK: Result

    private func mixed(_ result: MixResult) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            FlowLayout(spacing: 6) {
                ForEach(MixLayout.words(result.segments)) { word in
                    HStack(spacing: 0) {
                        ForEach(word.pieces) { piece in pieceView(piece) }
                    }
                }
            }
            HStack(spacing: 10) {
                if canListenToMix { listenButton(result) }
                Button { openSayIt() } label: { Label("Say it", systemImage: "person.wave.2.fill") }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("sayItButton")
            }
            if !speech.hasVoice(learn.learnID) { NoVoiceNote(languageID: learn.learnID) }
            if result.heldBackNewWords > 0 { moreWords }
        }
        .kitCard(padding: 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mixedSentence")
    }

    @ViewBuilder private func pieceView(_ piece: MixLayout.Piece) -> some View {
        if let swap = piece.swap {
            Button { openWord(swap) } label: {
                Text(piece.text)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(piece.text)
            .accessibilityHint("Means \(swap.original). Opens the word.")
            .accessibilityIdentifier("chip-\(swap.conceptID)")
        } else {
            Text(piece.text).font(.title3)
        }
    }

    private var canListenToMix: Bool { speech.hasVoice(learn.learnID) && speech.hasVoice(learn.speakID) }

    private func listenButton(_ result: MixResult) -> some View {
        let speaking = speech.speakingKey == "mix"
        return Button {
            speech.toggle(parts: result.spokenParts(speak: learn.speakID, learn: learn.learnID), key: "mix")
        } label: { Label(speaking ? "Stop" : "Listen", systemImage: speaking ? "stop.fill" : "speaker.wave.2.fill") }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("listenMix")
    }

    private var moreWords: some View {
        Button {
            learn.allowMoreNewWords()
            mix()
        } label: {
            Label("\(learn.today.newWords) new words today. Add \(LearnModel.newWordsDefault) more", systemImage: "plus.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Kit.blue)
                .multilineTextAlignment(.leading)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("moreNewWords")
    }

    private func nothing(_ result: MixResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if result.heldBackNewWords > 0 {
                Text("You've met today's new words").font(.headline)
                moreWords
            } else {
                Text("No words to swap here").font(.headline).accessibilityIdentifier("nothingToSwap")
                Text("Try a sentence with one of these:").font(.subheadline).foregroundStyle(.secondary)
                ForEach(learn.suggestions.prefix(4)) { item in
                    HStack(spacing: 8) {
                        Text(item.source)
                        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
                        Text(item.target).bold().foregroundStyle(Kit.blue)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .kitCard(padding: 18)
    }

    // MARK: Actions

    private func openWord(_ swap: MixSwap) {
        speech.stop()
        opened = swap
    }

    private func openSayIt() {
        speech.stop()
        saying = true
    }

    private func clearResult() {
        result = nil
        errorText = nil
    }

    private func setLevel(_ level: MixLevel) {
        guard learn.setLevel(level) else {
            model.showPaywall = true
            return
        }
        if result != nil { mix() }
    }

    private func startListening() {
        speech.stop()
        editing = false
        clearResult()
        let language = learn.speakID
        Task {
            do {
                try await listener.start(languageID: language, mockText: "I want to drink water with my friend")
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func finishListening() {
        guard !busy else { return }
        busy = true
        Task {
            let heard = await listener.stop()
            busy = false
            if heard.isEmpty {
                errorText = "Didn't catch that. Try again, closer to the microphone."
            } else {
                text = heard
                mix()
            }
        }
    }

    private func mix() {
        guard !busy else { return }
        editing = false
        errorText = nil
        speech.stop()
        busy = true
        Task {
            do {
                let new = try await learn.mix(text)
                withAnimation { result = new }
            } catch {
                result = nil
                errorText = error.localizedDescription
                if let failure = error as? MixFailure, failure.needsPro { model.showPaywall = true }
            }
            busy = false
        }
    }
}

extension MixResult {
    /// The sentence split by language, so that each part gets its own voice.
    func spokenParts(speak: String, learn: String) -> [(text: String, languageID: String)] {
        segments.map { segment in
            (text: segment.text, languageID: segment.swap == nil ? speak : learn)
        }
    }
}

struct NoVoiceNote: View {
    let languageID: String
    var body: some View {
        Label("This iPhone has no \(LanguageNames.name(languageID)) voice. Use the pronunciation text.", systemImage: "speaker.slash.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("noVoice")
    }
}

/// One word: meaning, script, pronunciation, sound, and "I know this".
@MainActor
struct WordSheet: View {
    let conceptID: String
    /// The form used in the sentence, if it came from one.
    var original: String?
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var speech: SpeechOutput
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let word = learn.word(conceptID, learn.learnID) { content(word) }
            }
            .background(Kit.page)
            .navigationTitle(original ?? learn.word(conceptID, learn.speakID)?.text ?? "Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.accessibilityIdentifier("closeWord")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .onDisappear { speech.stop() }
    }

    private func content(_ word: BankWord) -> some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Text(word.withArticle)
                    .font(.system(.largeTitle, design: .rounded).bold())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("wordText")
                if let roman = word.roman {
                    Text(roman).font(.title3).opacity(0.9).accessibilityIdentifier("wordRoman")
                }
                if let gender = word.genderName { Text(gender).font(.caption.weight(.semibold)).opacity(0.85) }
                if let plural = word.plurals?.first { Text("Plural: \(plural)").font(.subheadline).opacity(0.9) }
            }
            .foregroundStyle(.white)
            .padding(24)
            .frame(maxWidth: .infinity)
            .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            if !learn.isInBank(learn.learnID) {
                Text("Translated by iOS").font(.footnote).foregroundStyle(.secondary)
            }
            actions(word)
            if let record = learn.record(conceptID) {
                Text(record.seen == 1 ? "Met once" : "Met \(record.seen) times").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }

    @ViewBuilder private func actions(_ word: BankWord) -> some View {
        let known = learn.record(conceptID)?.known ?? false
        if speech.hasVoice(learn.learnID) {
            Button { speech.toggle(word.text, languageID: learn.learnID, key: "word") } label: {
                Label("Listen", systemImage: "speaker.wave.2.fill")
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("listenWord")
        } else {
            NoVoiceNote(languageID: learn.learnID)
        }
        if learn.record(conceptID) != nil {
            Button { learn.setKnown(conceptID, !known) } label: {
                Label(known ? "Known" : "I know this", systemImage: known ? "checkmark.circle.fill" : "circle")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityAddTraits(known ? [.isSelected] : [])
            .accessibilityIdentifier("knowButton")
        }
    }
}
