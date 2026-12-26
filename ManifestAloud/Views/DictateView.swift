import SwiftUI

/// Speak-to-text capture. Stop with some text opens the Write screen with it; the audio is not kept.
@MainActor
struct DictateView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @StateObject private var dictation = DictationController()

    var body: some View {
        VStack(spacing: 0) {
            AppBar(title: "Dictate", back: close)
            switch dictation.stage {
            case .preparing:
                ProgressView()
                    .tint(Palette.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .denied:
                DeniedView(
                    message: "Dictation listens to your voice on this device to turn it into text. Enable microphone access to dictate.",
                    permanentlyDenied: dictation.permanentlyDenied,
                    onNotNow: close,
                    onRetry: { Task { await dictation.retry() } }
                )
            case .unavailable:
                unavailable
            case .idle, .listening:
                capture
            }
        }
        .screenFrame()
        .task { await dictation.setup() }
        .onDisappear { dictation.cancel() }
    }

    private var capture: some View {
        let listening = dictation.stage == .listening
        let text = dictation.display
        return VStack(spacing: 0) {
            ScrollView {
                Text(text.isEmpty ? (listening ? "Listening… speak now." : "Tap the mic and speak. Your words appear here.") : text)
                    .font(text.isEmpty ? Typo.headline.italic() : Typo.headline)
                    .lineHeight(1.4, size: 24)
                    .foregroundStyle(text.isEmpty ? Palette.onSurfaceVariant : Palette.onSurface)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("dictateText")
            }
            .defaultScrollAnchor(.bottom)
            Button {
                if listening {
                    stop()
                } else {
                    dictation.start()
                }
            } label: {
                Image(systemName: listening ? "stop.fill" : "mic.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(listening ? Palette.onErrorContainer : Palette.onPrimaryContainer)
                    .frame(width: 96, height: 96)
                    .background(listening ? Palette.errorContainer : Palette.primaryContainer, in: Circle())
            }
            .buttonStyle(.plain)
            .padding(.top, 24)
            .accessibilityLabel(listening ? "Stop" : "Start")
            .accessibilityIdentifier("dictateButton")
            Text(listening ? "Tap to stop" : "Tap to start")
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurfaceVariant)
                .padding(.top, 16)
                .accessibilityIdentifier("dictateHint")
        }
        .padding(.horizontal, 24)
        .padding(.top, 16)
        .padding(.bottom, 24)
    }

    private var unavailable: some View {
        VStack(spacing: 0) {
            Image(systemName: "mic.slash.fill")
                .font(.system(size: 48))
                .foregroundStyle(Palette.error)
                .accessibilityHidden(true)
            Text("Speech recognition is unavailable")
                .font(Typo.titleMedium)
                .foregroundStyle(Palette.onSurface)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
                .accessibilityIdentifier("unavailableTitle")
            Text("This device has no on-device speech recogniser available. You can still write an affirmation by hand.")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            Button("Close", action: close)
                .buttonStyle(FilledStyle())
                .padding(.top, 24)
                .accessibilityIdentifier("unavailableClose")
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func close() {
        dictation.cancel()
        router.popToRoot()
    }

    private func stop() {
        let text = dictation.stop()
        if text.isEmpty {
            overlays.showSnack("Didn't catch anything — tap the mic and try again.")
            return
        }
        Analytics.shared.logDictationCompleted()
        // The Write screen takes this screen's place: Back from it goes to Home.
        router.path = [.write(kind: .written, existingID: nil, initialText: text)]
    }
}
