import SwiftUI

/// The one big action: a white button on blue. Shows a red stop square while listening.
struct TalkButton: View {
    let isListening: Bool
    let isBusy: Bool
    let level: Float
    var size: CGFloat = 108
    let action: () -> Void

    private var ringScale: CGFloat { isListening ? 1 + CGFloat(level) * 0.25 : 1 }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.white.opacity(0.16))
                    .frame(width: size * 1.45, height: size * 1.45)
                    .scaleEffect(ringScale)
                Circle()
                    .fill(Color.white.opacity(0.24))
                    .frame(width: size * 1.22, height: size * 1.22)
                    .scaleEffect(ringScale)
                Circle()
                    .fill(Color.white)
                    .frame(width: size, height: size)
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 6)
                symbol
            }
            .animation(.easeOut(duration: 0.12), value: level)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .accessibilityLabel(isListening ? "Stop dictation" : "Start dictation")
        .accessibilityIdentifier("micButton")
    }

    @ViewBuilder private var symbol: some View {
        if isBusy {
            ProgressView().tint(Kit.blue)
        } else if isListening {
            RoundedRectangle(cornerRadius: size * 0.08, style: .continuous)
                .fill(Color.red)
                .frame(width: size * 0.34, height: size * 0.34)
        } else {
            Image(systemName: "mic.fill")
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(Kit.blue)
        }
    }
}

/// Fills the screen while the person talks: their words appear on a sheet of paper and the ums are
/// crossed out as they come.
struct TalkStage: View {
    @ObservedObject var dictation: DictationController
    let style: FlowStyle
    let isPro: Bool
    let onStyle: (FlowStyle) -> Void
    let onStop: () -> Void

    private var listening: Bool { dictation.phase == .listening }

    var body: some View {
        VStack(spacing: 14) {
            header
            paper
            StyleStrip(selected: style, isPro: isPro, onBlue: true, onSelect: onStyle)
                .disabled(!listening)
            TalkButton(isListening: listening, isBusy: !listening,
                       level: dictation.levels.last ?? 0, size: 76, action: onStop)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.gradient.ignoresSafeArea())
    }

    private var header: some View {
        HStack(spacing: 10) {
            if listening {
                Text("Listening").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            } else {
                Text("Polishing…").font(.title2.bold()).accessibilityIdentifier("polishingCard")
            }
            Spacer(minLength: 8)
            if let start = dictation.startedAt {
                TimelineView(.periodic(from: start, by: 0.5)) { context in
                    Text(Self.elapsed(from: start, to: context.date))
                        .font(.title3.weight(.semibold).monospacedDigit())
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 4)
    }

    private var paper: some View {
        VStack(spacing: 12) {
            ScrollView {
                LiveWords(text: dictation.liveText)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            FlowWaveform(levels: dictation.levels)
                .frame(height: 40)
                .opacity(listening ? 1 : 0.3)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Kit.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 14, y: 6)
    }

    static func elapsed(from start: Date, to now: Date) -> String {
        let total = max(0, Int(now.timeIntervalSince(start)))
        let minutes: Int = total / 60
        let seconds: Int = total % 60
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// Own view, so it is only rebuilt when the words change and not on every sound level.
private struct LiveWords: View {
    let text: String

    var body: some View {
        words
            .font(.title3.weight(.medium))
            .lineSpacing(4)
            .accessibilityIdentifier("liveText")
    }

    private var words: Text {
        if text.isEmpty { return Text("Start talking…").foregroundStyle(Color.secondary) }
        return Text(MessyText.attributed(MessyMarkup.live(text)))
    }
}
