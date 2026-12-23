import SwiftUI

/// Full-screen recording. Starts on appear.
struct RecorderView: View {
    /// New recordings go into the folder that is open on Home.
    let folderID: UUID?
    let onDone: (UUID?) -> Void
    @EnvironmentObject var store: RecordingStore
    @EnvironmentObject var recorder: VoiceRecorder
    @AppStorage("liveText") private var liveText = true
    @State private var error: String?
    @State private var started = false
    @State private var confirmDiscard = false

    private var paused: Bool { recorder.phase == .paused }
    private var active: Bool { recorder.phase == .recording || recorder.phase == .paused }

    private var title: String {
        switch recorder.phase {
        case .idle: return error == nil ? "Starting" : "Not recording"
        case .recording: return "Recording"
        case .paused: return "Paused"
        case .saving: return "Saving"
        }
    }

    /// Levels fill up from the right.
    private var bars: [CGFloat] {
        let missing = max(0, VoiceRecorder.barCount - recorder.levels.count)
        return Array(repeating: CGFloat(0), count: missing) + recorder.levels.map { CGFloat($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.headline)
                .frame(minHeight: 44)
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recordStatus")
            Spacer(minLength: 8)
            Text(Format.duration(recorder.elapsed))
                .font(.system(size: 60, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityIdentifier("recordTimer")
            message
            KitWaveform(levels: bars, progress: paused ? 0 : 1)
                .frame(minHeight: 60, maxHeight: 160)
                .padding(.vertical, 20)
            if recorder.liveState != .off { livePanel }
            Spacer(minLength: 12)
            controls
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { backdrop }
        .onAppear(perform: begin)
        .confirmationDialog("Discard this recording?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard", role: .destructive) { discard() }
            Button("Keep recording", role: .cancel) {}
        }
    }

    private var backdrop: some View {
        LinearGradient(colors: [Kit.sky, Kit.blue, Color(red: 0.05, green: 0.10, blue: 0.27)],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }

    private var message: some View {
        Text(error ?? recorder.notice ?? (paused ? "Tap resume to go on" : "Speak clearly, near the phone"))
            .font(.subheadline)
            .opacity(0.9)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("recordMessage")
    }

    private var livePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("LIVE TEXT").font(.caption2.weight(.heavy)).opacity(0.85)
            ScrollView {
                Text(liveMessage)
                    .font(.body)
                    .opacity(recorder.liveText.isEmpty ? 0.8 : 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("liveText")
            }
            .defaultScrollAnchor(.bottom)
            .frame(height: 78)
        }
        .kitGlass()
    }

    private var liveMessage: String {
        if !recorder.liveText.isEmpty { return recorder.liveText }
        if recorder.liveState == .unavailable { return "Not available right now. The audio is being recorded." }
        return "Listening…"
    }

    private var controls: some View {
        HStack {
            Button { discardTapped() } label: { round(active ? "trash" : "xmark") }
                .accessibilityLabel(active ? "Discard" : "Close")
                .accessibilityIdentifier("cancelRecording")
                .disabled(recorder.phase == .saving)
            Spacer()
            Button { stop() } label: { stopLabel }
                .accessibilityLabel("Stop and save")
                .accessibilityIdentifier("stopButton")
                .disabled(!active)
            Spacer()
            Button { paused ? recorder.resume() : recorder.pause() } label: { round(paused ? "mic.fill" : "pause.fill") }
                .accessibilityLabel(paused ? "Resume" : "Pause")
                .accessibilityIdentifier("pauseButton")
                .disabled(!active)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
    }

    private func round(_ icon: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 21, weight: .semibold))
            .frame(width: 60, height: 60)
            .background(.white.opacity(0.18), in: Circle())
            .contentShape(Circle())
    }

    private var stopLabel: some View {
        ZStack {
            Circle().fill(.white)
            if recorder.phase == .saving {
                ProgressView().tint(Kit.blue)
            } else {
                RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.red).frame(width: 32, height: 32)
            }
        }
        .frame(width: 88, height: 88)
        .contentShape(Circle())
    }

    private func begin() {
        guard !started else { return }
        started = true
        do {
            try recorder.start(in: store.workDir, liveText: liveText)
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func stop() {
        Task {
            let files = await recorder.stop(target: store.newFileURL())
            guard !files.isEmpty else {
                // Unsaved parts stay on disk and are picked up at the next launch.
                error = recorder.elapsed > 0.5 ? "Couldn't save yet. VoxNote tries again the next time it opens." : "Nothing was recorded."
                return
            }
            var newID: UUID?
            for (i, file) in files.enumerated() {
                let title = files.count > 1 ? "\(Format.defaultTitle()) (part \(i + 1))" : nil
                let r = store.add(fileURL: file, title: title, folderID: folderID)
                if newID == nil { newID = r.id }
            }
            onDone(newID)
            await store.measureLevels()
        }
    }

    private func discardTapped() {
        if active && recorder.elapsed > 2 { confirmDiscard = true } else { discard() }
    }

    private func discard() {
        recorder.cancel()
        onDone(nil)
    }
}
