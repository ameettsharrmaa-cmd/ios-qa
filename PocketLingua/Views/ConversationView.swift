import SwiftUI

/// Two people, one microphone each. Person A speaks the "from" language, person B the "to" language.
@MainActor
struct ConversationView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var speech: SpeechOutput
    @StateObject private var listener = SpeechListener()
    @AppStorage(SettingsKey.autoSpeak) private var autoSpeak = true
    @State private var turns: [Turn] = []
    @State private var active: Person?
    @State private var busy = false
    @State private var translation: Task<Void, Never>?
    @State private var errorText: String?
    @State private var confirmClear = false

    private enum Person: String { case a, b }

    private struct Turn: Identifiable {
        let id: UUID
        let person: Person
        let entry: TranslationEntry
    }

    private func language(_ person: Person) -> String {
        person == .a ? (model.pair.source ?? "en") : model.pair.target
    }

    var body: some View {
        VStack(spacing: 0) {
            LanguageBar(allowsAuto: false)
                .kitCard(padding: 10)
                .disabled(active != nil || busy)
                .padding(.horizontal, 16)
                .padding(.top, 8)
            chat
            controls
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle("Conversation")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { confirmClear = true } label: { Image(systemName: "trash") }
                    .disabled(turns.isEmpty)
                    .accessibilityLabel("Clear conversation")
                    .accessibilityIdentifier("clearConversation")
            }
        }
        .alert("Clear this conversation?", isPresented: $confirmClear) {
            Button("Clear", role: .destructive) { turns = [] }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The translations stay in your history.")
        }
        .onAppear { model.resolveAutoSource() }
        .onDisappear {
            translation?.cancel() // it is still saved, but not read aloud on another screen
            listener.cancel()
            speech.stop()
        }
        .onChange(of: listener.ended) { _, ended in
            if ended && listener.isListening { finish() }
        }
    }

    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 12) {
                    PackBanner(source: model.pair.source, target: model.pair.target)
                    if turns.isEmpty && active == nil {
                        KitEmpty(systemName: "person.2.wave.2.fill", title: "Take turns",
                                 message: "Each person taps their own microphone and speaks.")
                    }
                    ForEach(turns) { turn in bubble(turn).id(turn.id) }
                    if let errorText { ErrorCard(message: errorText) }
                }
                .padding(16)
            }
            .onChange(of: turns.count) { _, _ in
                if let last = turns.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }

    private func bubble(_ turn: Turn) -> some View {
        let isA = turn.person == .a
        return HStack(alignment: .bottom, spacing: 8) {
            if isA { Spacer(minLength: 36) }
            VStack(alignment: .leading, spacing: 6) {
                Text(turn.entry.sourceText).font(.subheadline).opacity(0.85)
                Text(turn.entry.targetText).font(.headline).accessibilityIdentifier("bubbleTranslation")
            }
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isA ? Color.white : Color.primary)
            .padding(14)
            .background(isA ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.card),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            SpeakButton(text: turn.entry.targetText, languageID: turn.entry.targetID, key: turn.id.uuidString)
            if !isA { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: isA ? .trailing : .leading)
    }

    private var controls: some View {
        VStack(spacing: 10) {
            if active != nil {
                Text(listener.text.isEmpty ? "Listening…" : listener.text)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(3)
                    .multilineTextAlignment(.center)
                KitWaveform(levels: listener.levels, color: Kit.blue).frame(height: 30)
            }
            HStack(spacing: 12) {
                mic(.b)
                mic(.a)
            }
        }
        .padding(16)
        .background(alignment: .top) {
            UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28)
                .fill(Kit.card)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func mic(_ person: Person) -> some View {
        let id = language(person)
        let listening = active == person
        let solid = person == .a
        return Button { listening ? finish() : start(person) } label: {
            VStack(spacing: 6) {
                if busy && listening {
                    ProgressView().frame(height: 30)
                } else {
                    Image(systemName: listening ? "stop.fill" : "mic.fill").font(.title2.weight(.semibold)).frame(height: 30)
                }
                Text(LanguageNames.name(id)).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(listening ? Color.red : (solid ? Color.white : Kit.blue))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 84)
            .background(solid && !listening ? AnyShapeStyle(Kit.gradient) : AnyShapeStyle(Kit.tint),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy || (active != nil && !listening))
        .accessibilityLabel(listening ? "Stop and translate" : "Speak \(LanguageNames.name(id))")
        .accessibilityIdentifier("mic-\(person.rawValue)")
    }

    private func start(_ person: Person) {
        speech.stop()
        errorText = nil
        active = person
        let id = language(person)
        Task {
            do {
                try await listener.start(languageID: id)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch {
                errorText = error.localizedDescription
                active = nil
            }
        }
    }

    private func finish() {
        guard let person = active, listener.isListening, !busy else { return }
        busy = true
        let source = language(person)
        let target = language(person == .a ? .b : .a)
        translation = Task {
            let text = await listener.stop()
            if text.isEmpty {
                errorText = "Didn't catch that. Try again."
            } else {
                do {
                    let entry = try await model.translateAndSave(text, from: source, to: target, kind: .conversation)
                    let turn = Turn(id: entry.id, person: person, entry: entry)
                    turns.append(turn)
                    if autoSpeak && !Task.isCancelled { speech.toggle(entry.targetText, languageID: target, key: turn.id.uuidString) }
                } catch {
                    errorText = model.message(for: error)
                }
            }
            active = nil
            busy = false
        }
    }
}
