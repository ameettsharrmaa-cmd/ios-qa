import SwiftUI
import AVFoundation

/// Floating controls shown while a document is being read aloud.
struct ReadAloudBar: View {
    @ObservedObject var speech: SpeechReader
    /// Opens the full-screen player.
    let onExpand: () -> Void
    let onVoice: () -> Void
    @AppStorage(SpeechSettings.speedKey) private var speed: Double = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "waveform").foregroundStyle(Theme.accent)
                Text(speech.isPaused ? "Paused" : "Reading aloud")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                Spacer(minLength: 0)
                Button(action: onExpand) {
                    Image(systemName: "chevron.up")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Theme.accent)
                        .frame(width: 44, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Open player")
                .accessibilityIdentifier("openPlayer")
            }
            Text(speech.current?.text ?? "")
                .font(.callout)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("speechText")
            HStack(spacing: 22) {
                Button { speech.togglePause() } label: {
                    Image(systemName: speech.isPaused ? "play.fill" : "pause.fill").font(.title3)
                }
                .accessibilityLabel(speech.isPaused ? "Resume" : "Pause")
                .accessibilityIdentifier("pauseSpeech")

                Button { speech.stop() } label: { Image(systemName: "stop.fill").font(.title3) }
                    .accessibilityLabel("Stop reading")
                    .accessibilityIdentifier("stopSpeech")

                Spacer()

                Menu {
                    SpeedOptions(speech: speech)
                } label: {
                    Text(SpeechSettings.speedLabel(speed))
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(Theme.accentSoft))
                }
                .accessibilityLabel("Speed")
                .accessibilityIdentifier("speedMenu")

                Button(action: onVoice) { Image(systemName: "person.wave.2").font(.title3) }
                    .accessibilityLabel("Voice")
                    .accessibilityIdentifier("voiceButton")
            }
            .foregroundStyle(Color.primary)
        }
        .padding(14)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("readAloudBar")
    }
}

struct VoicePickerView: View {
    /// The reading in progress. It waits while voices are tried out, then goes on with the new one.
    var speech: SpeechReader?
    @AppStorage(SpeechSettings.voiceKey) private var voiceID = ""
    @Environment(\.dismiss) private var dismiss
    @State private var previewer = AVSpeechSynthesizer()
    @State private var startingVoice = ""
    @State private var pausedReading = false

    /// Voices in the iPhone's language, or all the others by language.
    private func voices(inPhoneLanguage: Bool) -> [AVSpeechSynthesisVoice] {
        let language = SpeechSettings.languagePart(AVSpeechSynthesisVoice.currentLanguageCode())
        return AVSpeechSynthesisVoice.speechVoices()
            .filter { (SpeechSettings.languagePart($0.language) == language) == inPhoneLanguage }
            .sorted { a, b in
                if !inPhoneLanguage && a.language != b.language { return a.language < b.language }
                return a.name == b.name ? a.language < b.language : a.name < b.name
            }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { voiceID = "" } label: {
                        row(title: "Automatic", subtitle: "Matches the document's language", selected: voiceID.isEmpty)
                    }
                    .accessibilityIdentifier("voiceAutomatic")
                }
                Section {
                    voiceRows(voices(inPhoneLanguage: true))
                } header: {
                    Text("Voices")
                } footer: {
                    Text("Download more natural voices in Settings › Accessibility › Spoken Content › Voices.")
                }
                Section {
                    voiceRows(voices(inPhoneLanguage: false))
                } header: {
                    Text("Other languages")
                } footer: {
                    Text("A voice reads documents in its own language. Others are read with a voice that fits them.")
                }
            }
            .kitListBackground()
            .navigationTitle("Voice")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("voiceDone")
                }
            }
        }
        .onAppear {
            startingVoice = voiceID
            if let speech, speech.isActive, !speech.isPaused {
                speech.togglePause()
                pausedReading = true
            }
        }
        .onDisappear {
            previewer.stopSpeaking(at: .immediate)
            if voiceID != startingVoice {
                speech?.restartWithNewSettings()
            } else if pausedReading, let speech, speech.isPaused {
                speech.togglePause()
            }
        }
    }

    private func voiceRows(_ voices: [AVSpeechSynthesisVoice]) -> some View {
        ForEach(voices, id: \.identifier) { voice in
            Button {
                voiceID = voice.identifier
                preview(voice)
            } label: {
                row(title: voice.name, subtitle: "\(voice.language) · \(quality(voice))", selected: voiceID == voice.identifier)
            }
        }
    }

    private func row(title: String, subtitle: String, selected: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if selected { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
        }
    }

    private func quality(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
        case .premium: return "Premium"
        case .enhanced: return "Enhanced"
        case .default: return "Standard"
        @unknown default: return "Standard"
        }
    }

    private func preview(_ voice: AVSpeechSynthesisVoice) {
        previewer.stopSpeaking(at: .immediate)
        let utterance = AVSpeechUtterance(string: "This is how your documents will sound.")
        utterance.voice = voice
        utterance.rate = SpeechSettings.rate(forSpeed: SpeechSettings.speed)
        previewer.speak(utterance)
    }
}
