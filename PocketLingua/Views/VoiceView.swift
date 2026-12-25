import SwiftUI

/// Speak a sentence and get the whole of it translated.
@MainActor
struct VoiceView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var speech: SpeechOutput
    @StateObject private var listener = SpeechListener()
    @AppStorage(SettingsKey.autoSpeak) private var autoSpeak = true
    @State private var busy = false
    @State private var translation: Task<Void, Never>?
    @State private var spoken = ""
    @State private var result: TranslationEntry?
    @State private var errorText: String?

    private var sourceID: String { model.pair.source ?? "en" }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                LanguageBar(onBlue: true, allowsAuto: false)
                    .kitGlass()
                    .disabled(listener.isListening || busy)
                PackBanner(source: model.pair.source, target: model.pair.target)
                    .foregroundStyle(Color.primary)
                wave
                heard
                if let result { translated(result) }
                if let errorText { ErrorCard(message: errorText).foregroundStyle(Color.primary) }
            }
            .padding(16)
        }
        .safeAreaInset(edge: .bottom) { micButton }
        .foregroundStyle(.white)
        .background(Kit.gradient.ignoresSafeArea())
        .navigationTitle("Voice")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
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

    private var wave: some View {
        KitWaveform(levels: listener.levels.isEmpty ? Array(repeating: 0.05, count: SpeechListener.barCount) : listener.levels,
                    progress: listener.isListening ? 1 : 0)
            .frame(height: 96)
            .padding(.vertical, 8)
    }

    private var heard: some View {
        let live = listener.isListening ? listener.text : spoken
        let hint = listener.isListening ? "Listening…" : "Tap the mic and speak \(LanguageNames.name(sourceID))"
        return Text(live.isEmpty ? hint : live)
            .font(live.isEmpty ? .headline : .title3.weight(.semibold))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("heardText")
    }

    private func translated(_ entry: TranslationEntry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(entry.targetText)
                .font(.title.bold())
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityIdentifier("resultText")
            EntryActions(entry: entry, onBlue: true)
        }
        .kitGlass()
    }

    private var micButton: some View {
        Button { listener.isListening ? finish() : start() } label: {
            Group {
                if busy {
                    ProgressView().tint(Kit.blue)
                } else {
                    Image(systemName: listener.isListening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(listener.isListening ? Color.red : Kit.blue)
                }
            }
            .frame(width: 88, height: 88)
            .background(.white, in: Circle())
            .shadow(color: .black.opacity(0.2), radius: 12, y: 6)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
        .accessibilityLabel(listener.isListening ? "Stop and translate" : "Start listening")
        .accessibilityIdentifier("recordButton")
        .padding(.vertical, 12)
    }

    private func start() {
        speech.stop()
        errorText = nil
        result = nil
        spoken = ""
        let language = sourceID
        Task {
            do {
                try await listener.start(languageID: language)
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func finish() {
        guard !busy else { return }
        busy = true
        let source = sourceID
        let target = model.pair.target
        translation = Task {
            spoken = await listener.stop()
            if spoken.isEmpty {
                errorText = "Didn't catch that. Try again, closer to the microphone."
            } else {
                do {
                    let entry = try await model.translateAndSave(spoken, from: source, to: target, kind: .voice)
                    result = entry
                    if autoSpeak && !Task.isCancelled { speech.toggle(entry.targetText, languageID: target, key: "result") }
                } catch {
                    errorText = model.message(for: error)
                }
            }
            busy = false
        }
    }
}
