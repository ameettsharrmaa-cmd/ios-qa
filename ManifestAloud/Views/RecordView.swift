import SwiftUI

/// A calm recording screen: no time limit, pause and resume, one large stop button.
@MainActor
struct RecordView: View {
    @EnvironmentObject private var router: AppRouter
    @StateObject private var recorder = VoiceRecorder()

    var body: some View {
        VStack(spacing: 0) {
            AppBar(back: { router.popToRoot() })
            switch recorder.stage {
            case .denied:
                DeniedView(
                    message: "Manifest Aloud records your voice only on this device. Enable microphone access to record.",
                    permanentlyDenied: recorder.permanentlyDenied,
                    onNotNow: { router.popToRoot() },
                    onRetry: { Task { await recorder.retry() } }
                )
            case .preparing:
                ProgressView()
                    .tint(Palette.primary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .recording, .finishing:
                recording
            }
        }
        .screenFrame()
        .task { await recorder.setup() }
        // Coming back from the Save screen without saving leaves this screen too.
        .onChange(of: router.path) { _, path in
            if path.last == .record && recorder.stage == .finishing { router.popToRoot() }
        }
    }

    private var recording: some View {
        let finishing = recorder.stage == .finishing
        return VStack(spacing: 0) {
            Spacer()
            Text(Format.duration(recorder.elapsedMs))
                .font(Typo.display)
                .monospacedDigit()
                .foregroundStyle(Palette.onSurface)
                .accessibilityIdentifier("recordTimer")
            Text(recorder.paused ? "Paused" : "Speak freely. No limit.")
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurfaceVariant)
                .padding(.top, 12)
                .accessibilityIdentifier("recordStatus")
            Spacer()
            HStack(spacing: 32) {
                Button {
                    recorder.togglePause()
                } label: {
                    Image(systemName: recorder.paused ? "play.fill" : "pause.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(Palette.onSecondaryContainer.opacity(finishing ? 0.38 : 1))
                        .frame(width: 60, height: 60)
                        .background(Palette.secondaryContainer.opacity(finishing ? 0.5 : 1), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(finishing)
                .accessibilityLabel(recorder.paused ? "Resume" : "Pause")
                .accessibilityIdentifier("recordPause")

                Button(action: stop) {
                    ZStack {
                        Circle().fill(Palette.errorContainer)
                        if finishing {
                            ProgressView().tint(Palette.primary)
                        } else {
                            Image(systemName: "stop.fill")
                                .font(.system(size: 36))
                                .foregroundStyle(Palette.onErrorContainer)
                        }
                    }
                    .frame(width: 96, height: 96)
                }
                .buttonStyle(.plain)
                .disabled(finishing)
                .accessibilityLabel("Stop")
                .accessibilityIdentifier("recordStop")

                // Balances the row around the stop button.
                Color.clear.frame(width: 56, height: 1)
            }
            .padding(.bottom, 64)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stop() {
        guard let result = recorder.stop() else { return }
        router.push(.saveRecording(url: result.url, durationMs: result.durationMs))
    }
}

/// Shown after stopping a recording: name it, then save or discard.
@MainActor
struct SaveRecordingView: View {
    let audioURL: URL
    let durationMs: Int
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @State private var name = ""
    @State private var saving = false

    var body: some View {
        VStack(spacing: 0) {
            AppBar(back: discard)
            VStack(spacing: 0) {
                Spacer()
                IconAvatar(symbol: "checkmark", diameter: 72, iconSize: 32,
                           background: Palette.primaryContainer, foreground: Palette.onPrimaryContainer)
                Text("Recorded")
                    .font(Typo.titleLarge)
                    .foregroundStyle(Palette.onSurface)
                    .padding(.top, 16)
                    .accessibilityIdentifier("recordedTitle")
                Text(Format.duration(durationMs))
                    .font(Typo.bodyLarge)
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .padding(.top, 4)
                    .accessibilityIdentifier("recordedLength")
                OutlinedField(label: "Name", hint: "Give this affirmation a name", text: $name, id: "recordingName", onSubmit: save)
                    .padding(.top, 32)
                Spacer()
                HStack(spacing: 12) {
                    Button(action: discard) {
                        Text("Discard").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(OutlinedStyle())
                    .disabled(saving)
                    .accessibilityIdentifier("recordingDiscard")
                    Button(action: save) {
                        Text("Save").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(FilledStyle(extraVertical: 12))
                    .disabled(saving)
                    .accessibilityIdentifier("recordingSave")
                }
                .padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
        }
        .screenFrame()
    }

    private func discard() {
        try? FileManager.default.removeItem(at: audioURL)
        router.popToRoot()
    }

    private func save() {
        guard !saving else { return }
        saving = true
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = store.saveVoice(name: trimmed.isEmpty ? "Affirmation" : trimmed, source: audioURL, durationMs: durationMs)
        guard saved else {
            saving = false
            overlays.showSnack("Could not save the recording.")
            return
        }
        Analytics.shared.logRecordingSaved(durationMs: durationMs)
        Analytics.shared.logFirstEntrySaved()
        router.finishSaved()
    }
}
