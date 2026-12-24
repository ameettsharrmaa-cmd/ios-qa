import SwiftUI

/// Speed choices shared by the player and the small read-aloud bar.
struct SpeedOptions: View {
    @ObservedObject var speech: SpeechReader
    @AppStorage(SpeechSettings.speedKey) private var speed: Double = 1

    var body: some View {
        ForEach(SpeechSettings.speeds, id: \.self) { value in
            Button {
                speed = value
                speech.restartWithNewSettings()
            } label: {
                if value == speed {
                    Label(SpeechSettings.speedLabel(value), systemImage: "checkmark")
                } else {
                    Text(SpeechSettings.speedLabel(value))
                }
            }
        }
    }
}

/// Full-screen player for read aloud. The voice speaks sentence by sentence, so progress is counted
/// in sentences: the app doesn't know a duration and doesn't show one.
struct ListenView: View {
    @ObservedObject var speech: SpeechReader
    let title: String
    let kind: DocKind
    let url: URL
    /// "Page" or "Paragraph".
    let unitName: String
    let unitCount: Int

    @Environment(\.dismiss) private var dismiss
    @AppStorage(SpeechSettings.speedKey) private var speed: Double = 1
    @State private var showVoices = false

    private static let night = Color(red: 0.035, green: 0.075, blue: 0.20)

    private var place: String {
        guard let unit = speech.current?.unit else { return " " }
        return unitCount > 0 ? "\(unitName) \(unit + 1) of \(unitCount)" : "\(unitName) \(unit + 1)"
    }

    private var sentenceLabel: String {
        guard let current = speech.current else { return " " }
        return "Sentence \(current.index + 1) of \(speech.sentenceCount)"
    }

    private var percent: String { "\(Int((speech.progress * 100).rounded()))%" }

    var body: some View {
        VStack(spacing: 16) {
            topBar
            Spacer(minLength: 0)
            DocCover(kind: kind, ext: url.pathExtension, url: url, cornerRadius: 26)
                .aspectRatio(0.8, contentMode: .fit)
                .frame(maxWidth: 250, maxHeight: 310)
                .shadow(color: .black.opacity(0.35), radius: 22, y: 14)
            titles
            Spacer(minLength: 0)
            progressArea
            controls
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop.ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("listenPlayer")
        .sheet(isPresented: $showVoices) {
            VoicePickerView(speech: speech)
        }
    }

    private var backdrop: some View {
        LinearGradient(colors: [Kit.blue, Kit.blue, Self.night], startPoint: .top, endPoint: .bottom)
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: { KitHeroIcon(systemName: "chevron.down") }
                .accessibilityLabel("Back to the document")
                .accessibilityIdentifier("listenClose")
            Spacer(minLength: 0)
            Text(speech.isPaused ? "Paused" : "Now reading").font(.headline).lineLimit(1)
            Spacer(minLength: 0)
            Button { showVoices = true } label: { KitHeroIcon(systemName: "person.wave.2") }
                .accessibilityLabel("Voice")
                .accessibilityIdentifier("listenVoice")
        }
        .buttonStyle(.plain)
    }

    private var titles: some View {
        VStack(spacing: 6) {
            Text(title).font(.title3.bold()).lineLimit(2).minimumScaleFactor(0.8)
            Text(place).font(.subheadline).opacity(0.85).lineLimit(1)
                .accessibilityIdentifier("listenPlace")
            Text(speech.current?.text ?? " ")
                .font(.footnote)
                .opacity(0.85)
                .lineLimit(2, reservesSpace: true)
                .accessibilityIdentifier("listenSentence")
        }
        .multilineTextAlignment(.center)
        .layoutPriority(1)
    }

    private var progressArea: some View {
        VStack(spacing: 8) {
            KitWaveform(levels: KitWaveform.shape(44, seed: title.count), progress: speech.progress)
                .frame(height: 48)
            HStack {
                Text(sentenceLabel).accessibilityIdentifier("listenProgress")
                Spacer(minLength: 8)
                Text(percent)
            }
            .font(.caption.weight(.medium))
            .monospacedDigit()
            .lineLimit(1)
            .opacity(0.9)
        }
        .layoutPriority(1)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Menu { SpeedOptions(speech: speech) } label: {
                Text(SpeechSettings.speedLabel(speed))
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .frame(width: 52, height: 52)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .accessibilityLabel("Speed")
            .accessibilityIdentifier("listenSpeed")
            .frame(maxWidth: .infinity)

            Button { speech.skip(by: -1); Haptics.tap() } label: { roundIcon("backward.fill") }
                .accessibilityLabel("Previous sentence")
                .accessibilityIdentifier("listenBack")
                .frame(maxWidth: .infinity)

            Button { speech.togglePause() } label: {
                Image(systemName: speech.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(Kit.blue)
                    .frame(width: 80, height: 80)
                    .background(Color.white, in: Circle())
                    .contentShape(Circle())
            }
            .accessibilityLabel(speech.isPaused ? "Resume" : "Pause")
            .accessibilityIdentifier("listenPlay")

            Button { speech.skip(by: 1); Haptics.tap() } label: { roundIcon("forward.fill") }
                .accessibilityLabel("Next sentence")
                .accessibilityIdentifier("listenForward")
                .frame(maxWidth: .infinity)

            Button { speech.stop() } label: { roundIcon("stop.fill") }
                .accessibilityLabel("Stop reading")
                .accessibilityIdentifier("listenStop")
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .layoutPriority(1)
    }

    private func roundIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 19, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 52, height: 52)
            .background(.white.opacity(0.18), in: Circle())
            .contentShape(Circle())
    }
}
