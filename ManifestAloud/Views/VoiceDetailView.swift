import SwiftUI
import UIKit

/// Playback screen for a voice affirmation: play/pause, progress, loop, a sleep timer,
/// and the transcript with Copy and Edit.
@MainActor
struct VoiceDetailView: View {
    let entryID: String
    @EnvironmentObject private var store: EntryStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var overlays: Overlays
    @EnvironmentObject private var pro: ProStore
    @StateObject private var playback = AudioPlayback()
    @State private var showSleep = false
    @State private var dragMs: Double?

    static let sleepMinutes = [5, 10, 15, 30, 45, 60]

    var body: some View {
        let entry = store.entry(id: entryID)
        return VStack(spacing: 0) {
            AppBar(title: "", back: { leave() }, trailing: {
                if let entry {
                    IconButton(symbol: "trash", label: "Delete", id: "detailDelete") {
                        askDelete(entry)
                    }
                }
            })
            if let entry {
                ScrollView {
                    VStack(spacing: 0) {
                        Text(entry.name)
                            .font(Typo.headline)
                            .foregroundStyle(Palette.onSurface)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 8)
                            .accessibilityIdentifier("detailName")
                        if let problem = playback.loadError {
                            Text("Could not load audio.\n\(problem)")
                                .font(Typo.bodyMedium)
                                .foregroundStyle(Palette.onErrorContainer)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(16)
                                .background(Palette.errorContainer, in: RoundedRectangle(cornerRadius: 12))
                                .padding(.top, 32)
                                .accessibilityIdentifier("audioError")
                        } else {
                            progress(entry)
                                .padding(.top, 32)
                            playButton
                                .padding(.top, 16)
                            loopAndSleep(entry)
                                .padding(.top, 28)
                        }
                        transcript(entry)
                            .padding(.top, 36)
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .padding(.bottom, 40)
                }
                .onAppear { playback.load(path: entry.audioPath, loop: entry.loopEnabled) }
            } else {
                Spacer()
            }
        }
        .screenFrame()
        .onDisappear { playback.stop() }
        .sheet(isPresented: $showSleep) {
            sleepSheet
                .presentationDetents([.height(470)])
                .presentationDragIndicator(.visible)
                .presentationBackground(Color.white)
        }
    }

    // MARK: Player

    /// The stored length is used when the file does not report one, so the bar never collapses to 0:00.
    private func totalMs(_ entry: Entry) -> Int {
        playback.durationMs > 0 ? playback.durationMs : entry.durationMs
    }

    private func progress(_ entry: Entry) -> some View {
        let total = totalMs(entry)
        let upper: Double = total > 0 ? Double(total) : 1
        let position: Double = min(max(0, dragMs ?? Double(playback.positionMs)), upper)
        let binding = Binding<Double>(
            get: { position },
            set: { dragMs = $0 }
        )
        return VStack(spacing: 0) {
            Slider(value: binding, in: 0...upper, onEditingChanged: { editing in
                if !editing, let target = dragMs {
                    playback.seek(toMs: Int(target))
                    dragMs = nil
                }
            })
            .tint(Palette.primary)
            .disabled(!playback.loaded || total <= 0)
            .accessibilityIdentifier("seekBar")
            HStack {
                Text(Format.duration(Int(position)))
                    .accessibilityIdentifier("positionLabel")
                Spacer()
                Text(Format.duration(total))
                    .accessibilityIdentifier("totalLabel")
            }
            .font(Typo.bodyMedium)
            .foregroundStyle(Palette.onSurface)
            .padding(.horizontal, 8)
        }
    }

    private var playButton: some View {
        Button {
            playback.toggle()
        } label: {
            Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                .font(.system(size: 38))
                .foregroundStyle(Palette.onPrimaryContainer)
                .frame(width: 88, height: 88)
                .background(Palette.primaryContainer, in: Circle())
        }
        .buttonStyle(.plain)
        .disabled(!playback.loaded)
        .accessibilityLabel(playback.playing ? "Pause" : "Play")
        .accessibilityIdentifier("playButton")
    }

    private func loopAndSleep(_ entry: Entry) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 16) {
                Image(systemName: "repeat")
                    .font(.system(size: 20))
                    .foregroundStyle(Palette.onSurfaceVariant)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text("Loop")
                            .font(Typo.bodyLarge)
                            .foregroundStyle(Palette.onSurface)
                        if !pro.isPro { ProTag() }
                    }
                    Text("Repeat this affirmation seamlessly")
                        .font(Typo.bodyMedium)
                        .foregroundStyle(Palette.onSurfaceVariant)
                }
                Spacer(minLength: 0)
                MaterialSwitch(isOn: entry.loopEnabled, label: "Loop", id: "loopSwitch") {
                    toggleLoop(entry)
                }
            }
            .frame(minHeight: 72)
            Button {
                if pro.isPro {
                    showSleep = true
                } else {
                    router.showPaywall = true
                }
            } label: {
                HStack(spacing: 16) {
                    Image(systemName: "moon")
                        .font(.system(size: 20))
                        .foregroundStyle(Palette.onSurfaceVariant)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 8) {
                            Text("Sleep timer")
                                .font(Typo.bodyLarge)
                                .foregroundStyle(Palette.onSurface)
                            if !pro.isPro { ProTag() }
                        }
                        Text(sleepText)
                            .font(Typo.bodyMedium)
                            .foregroundStyle(Palette.onSurfaceVariant)
                            .accessibilityIdentifier("sleepStatus")
                    }
                    Spacer(minLength: 0)
                    if playback.sleepRemaining == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(Palette.onSurfaceVariant)
                            .accessibilityHidden(true)
                    }
                }
                .frame(minHeight: 72)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sleepRow")
            .overlay(alignment: .trailing) {
                if playback.sleepRemaining != nil {
                    Button("Cancel") { playback.cancelSleep() }
                        .buttonStyle(FlatStyle())
                        .accessibilityIdentifier("sleepCancel")
                }
            }
        }
    }

    private var sleepText: String {
        guard let left = playback.sleepRemaining else { return "Off" }
        return "Stops in \(Format.duration(left * 1000))"
    }

    private var sleepSheet: some View {
        VStack(spacing: 0) {
            Text("Stop playback after")
                .font(Typo.bodyMedium)
                .foregroundStyle(Palette.onSurface)
                .padding(16)
            ForEach(VoiceDetailView.sleepMinutes, id: \.self) { minutes in
                sleepOption("\(minutes) minutes", id: "sleep-\(minutes)") {
                    playback.startSleep(seconds: minutes * 60)
                }
            }
            sleepOption("Off", id: "sleep-off") {
                playback.cancelSleep()
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private func sleepOption(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            showSleep = false
        } label: {
            Text(title)
                .font(Typo.bodyLarge)
                .foregroundStyle(Palette.onSurface)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .frame(height: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    // MARK: Transcript

    private func transcript(_ entry: Entry) -> some View {
        let words: String = (entry.transcript ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let hasText = !words.isEmpty
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text("Transcript")
                    .font(Typo.titleMedium)
                    .foregroundStyle(Palette.onSurface)
                Spacer(minLength: 0)
                IconButton(symbol: "doc.on.doc", label: "Copy", id: "transcriptCopy", size: 18) {
                    UIPasteboard.general.string = entry.transcript ?? ""
                    overlays.showSnack("Transcript copied")
                }
                .disabled(!hasText)
                IconButton(symbol: "pencil", label: "Edit", id: "transcriptEdit", size: 18) {
                    overlays.dialog = .editTranscript(text: entry.transcript ?? "", onSave: { edited in
                        store.setTranscript(entry, transcript: edited)
                    })
                }
            }
            Text(hasText ? (entry.transcript ?? "") : "No transcript yet.")
                .font(hasText ? Typo.bodyLarge : Typo.bodyLarge.italic())
                .lineHeight(1.5, size: 16)
                .foregroundStyle(hasText ? Palette.onSurface : Palette.onSurfaceVariant)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("transcriptText")
        }
    }

    // MARK: Actions

    private func toggleLoop(_ entry: Entry) {
        let enabled = !entry.loopEnabled
        // Loop is a Pro feature; switching it off is always allowed.
        if enabled && !pro.isPro {
            router.showPaywall = true
            return
        }
        playback.setLoop(enabled)
        store.setLoop(entry, enabled: enabled)
        if enabled { Analytics.shared.logLoopStarted() }
    }

    private func leave() {
        playback.stop()
        router.pop()
    }

    private func askDelete(_ entry: Entry) {
        overlays.confirmDelete(entry) {
            playback.stop()
            if store.delete(entry) {
                router.pop()
                overlays.showSnack("Deleted \"\(entry.name)\"")
            } else {
                overlays.showSnack("Could not delete \"\(entry.name)\"")
            }
        }
    }
}
