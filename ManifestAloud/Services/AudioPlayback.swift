import AVFoundation
import Foundation

/// Plays one voice affirmation: play, pause, seek, loop and a sleep timer that pauses playback.
@MainActor
final class AudioPlayback: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var loaded = false
    @Published private(set) var loadError: String?
    @Published private(set) var playing = false
    @Published var positionMs = 0
    /// Length read from the file, 0 when unknown.
    @Published private(set) var durationMs = 0
    /// Seconds left on the sleep timer, nil when off.
    @Published private(set) var sleepRemaining: Int?

    private var player: AVAudioPlayer?
    private var ticker: Timer?
    private var sleepTicker: Timer?
    private var loadStarted = false

    deinit {
        ticker?.invalidate()
        sleepTicker?.invalidate()
        player?.stop()
    }

    func load(path: String?, loop: Bool) {
        guard !loadStarted else { return }
        loadStarted = true
        guard let path else {
            loadError = "The recording is missing."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try? session.setCategory(.playback, mode: .default)
            try? session.setActive(true)
            let made = try AVAudioPlayer(contentsOf: URL(fileURLWithPath: path))
            made.delegate = self
            made.numberOfLoops = loop ? -1 : 0
            made.prepareToPlay()
            player = made
            durationMs = Int(made.duration * 1000)
            loaded = true
        } catch {
            loadError = error.localizedDescription
        }
    }

    func toggle() {
        guard loaded, let player else { return }
        if player.isPlaying {
            pause()
        } else {
            playing = player.play()
            startTicker()
        }
    }

    func pause() {
        player?.pause()
        playing = false
        stopTicker()
        refreshPosition()
    }

    func stop() {
        player?.stop()
        playing = false
        stopTicker()
        cancelSleep()
    }

    func seek(toMs ms: Int) {
        guard loaded, let player else { return }
        let seconds: Double = Double(ms) / 1000
        player.currentTime = min(max(0, seconds), player.duration)
        positionMs = ms
    }

    func setLoop(_ enabled: Bool) {
        player?.numberOfLoops = enabled ? -1 : 0
    }

    // MARK: Sleep timer

    func startSleep(seconds: Int) {
        sleepTicker?.invalidate()
        sleepRemaining = seconds
        sleepTicker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tickSleep() }
        }
    }

    func cancelSleep() {
        sleepTicker?.invalidate()
        sleepTicker = nil
        sleepRemaining = nil
    }

    /// One second of the sleep timer. At zero playback pauses and the timer switches off.
    func tickSleep() {
        guard let left = sleepRemaining else { return }
        let next = left - 1
        if next <= 0 {
            cancelSleep()
            pause()
        } else {
            sleepRemaining = next
        }
    }

    // MARK: Position

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.refreshPosition() }
        }
    }

    private func stopTicker() {
        ticker?.invalidate()
        ticker = nil
    }

    private func refreshPosition() {
        guard let player else { return }
        positionMs = Int(player.currentTime * 1000)
    }

    private func finished() {
        playing = false
        stopTicker()
        // The player rewinds itself: the next tap on play starts from the beginning.
        positionMs = 0
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in self?.finished() }
    }
}
