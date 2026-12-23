import SwiftUI

/// Repeat the sentence, then its new words. Words are checked only where iOS can recognise the language offline.
@MainActor
struct SayItView: View {
    let result: MixResult
    @EnvironmentObject var learn: LearnModel
    @EnvironmentObject var speech: SpeechOutput
    @Environment(\.dismiss) private var dismiss
    @StateObject private var listener = SpeechListener()
    @State private var active: String?
    @State private var busy = false
    @State private var grades: [String: Outcome] = [:]
    @State private var errorText: String?

    private struct Outcome {
        let grade: SpeechMatch.Grade
        let heard: String
    }

    private var canCheck: Bool { SpeechListener.canListen(learn.learnID) }
    private var canHear: Bool { speech.hasVoice(learn.learnID) }

    private var swaps: [MixSwap] {
        var seen: Set<String> = []
        return result.swaps.filter { seen.insert($0.conceptID).inserted }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    sentence
                    if !canHear { NoVoiceNote(languageID: learn.learnID) }
                    if !canCheck {
                        Label("\(LanguageNames.name(learn.learnID)) can't be checked on this iPhone. \(canHear ? "Listen and repeat." : "Read it aloud.")",
                              systemImage: "mic.slash.fill")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("noCheck")
                    }
                    if let errorText { ErrorCard(message: errorText) }
                    ForEach(swaps, id: \.conceptID) { swap in row(swap) }
                }
                .padding(16)
            }
            .background(Kit.page)
            .navigationTitle("Say it")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("sayItDone")
                }
            }
        }
        .onDisappear {
            listener.cancel()
            speech.stop()
        }
        .onChange(of: listener.ended) { _, ended in
            if ended && listener.isListening { finish() }
        }
    }

    private var sentence: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(result.text)
                .font(.title2.bold())
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("sayItSentence")
            if canHear && speech.hasVoice(learn.speakID) {
                Button {
                    speech.toggle(parts: result.spokenParts(speak: learn.speakID, learn: learn.learnID), key: "say")
                } label: { ActionIcon(systemName: speech.speakingKey == "say" ? "stop.fill" : "speaker.wave.2.fill", onBlue: true) }
                    .buttonStyle(.plain)
                    .disabled(listener.isListening)
                    .accessibilityLabel("Listen to the sentence")
            }
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func row(_ swap: MixSwap) -> some View {
        let word = learn.word(swap.conceptID, learn.learnID)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(swap.shown).font(.headline)
                    if let roman = word?.roman { Text(roman).font(.subheadline).foregroundStyle(.secondary) }
                    Text(swap.original).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if canHear {
                    SpeakButton(text: swap.shown, languageID: learn.learnID, key: swap.conceptID).disabled(listener.isListening)
                }
                if canCheck { mic(swap) }
            }
            if let outcome = grades[swap.conceptID] { feedback(outcome) }
        }
        .kitCard()
    }

    private func mic(_ swap: MixSwap) -> some View {
        let listening = active == swap.conceptID
        return Button { listening ? finish() : start(swap) } label: {
            Group {
                if listening && busy {
                    ProgressView().frame(width: 44, height: 44)
                } else {
                    Image(systemName: listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(listening ? Color.red : Color.white)
                        .frame(width: 44, height: 44)
                        .background(listening ? AnyShapeStyle(Kit.tint) : AnyShapeStyle(Kit.gradient), in: Circle())
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(busy || (active != nil && !listening))
        .accessibilityLabel(listening ? "Stop" : "Say \(swap.shown)")
        .accessibilityIdentifier("say-\(swap.conceptID)")
    }

    private func feedback(_ outcome: Outcome) -> some View {
        let title: String
        let icon: String
        switch outcome.grade {
        case .good:
            title = "iPhone understood you"
            icon = "checkmark.circle.fill"
        case .close:
            title = "Almost"
            icon = "circle.lefthalf.filled"
        case .different:
            title = "Try again"
            icon = "arrow.counterclockwise.circle.fill"
        }
        return HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(Kit.blue).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
            Text("Heard: \(outcome.heard)").font(.subheadline).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sayFeedback")
    }

    private func start(_ swap: MixSwap) {
        speech.stop()
        errorText = nil
        active = swap.conceptID
        let language = learn.learnID
        Task {
            do {
                try await listener.start(languageID: language, mockText: swap.shown)
            } catch {
                errorText = error.localizedDescription
                active = nil
            }
        }
    }

    private func finish() {
        guard let id = active, listener.isListening, !busy, let swap = swaps.first(where: { $0.conceptID == id }) else { return }
        busy = true
        Task {
            let heard = await listener.stop()
            if heard.isEmpty {
                errorText = "Didn't catch that. Try again."
            } else {
                grades[id] = Outcome(grade: SpeechMatch.grade(expected: swap.shown, heard: heard), heard: heard)
            }
            active = nil
            busy = false
        }
    }
}
