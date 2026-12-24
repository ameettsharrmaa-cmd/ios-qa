import Foundation
import AVFoundation

/// Playback. One instance for the app. Recording lives in `VoiceRecorder`.
@MainActor
final class AudioEngine: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published private(set) var playingID: UUID?
    @Published private(set) var playTime: TimeInterval = 0
    @Published private(set) var playDuration: TimeInterval = 0
    @Published var rate: Float = 1 { didSet { player?.rate = rate } }

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var wasPlaying = false

    var isPlaying: Bool { player?.isPlaying ?? false }

    /// Play/pause toggle for one recording.
    func play(_ id: UUID, url: URL) {
        if playingID == id, let p = player {
            if p.isPlaying { p.pause() } else { p.play() }
            objectWillChange.send()
            return
        }
        start(id, url: url)
    }

    /// Plays from a moment in the recording (tapping a transcript line).
    func play(_ id: UUID, url: URL, from time: TimeInterval) {
        if playingID != id || player == nil { start(id, url: url) }
        guard let p = player, playingID == id else { return }
        seek(to: time)
        if !p.isPlaying { p.play() }
    }

    private func start(_ id: UUID, url: URL) {
        clear()
        try? AVAudioSession.sharedInstance().setCategory(.playback)
        try? AVAudioSession.sharedInstance().setActive(true)
        guard let p = try? AVAudioPlayer(contentsOf: url) else { return }
        p.enableRate = true
        p.rate = rate
        p.delegate = self
        p.play()
        player = p
        playingID = id
        playDuration = p.duration
        startTimer()
    }

    func seek(to t: TimeInterval) {
        guard let p = player else { return }
        let target = min(max(0, t), max(0, p.duration - 0.05))
        p.currentTime = target
        playTime = target
    }

    func stopPlayback() {
        guard player != nil else { return }
        clear()
        // Lets music from other apps go on.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func clear() {
        player?.stop()
        player = nil
        playingID = nil
        playTime = 0
        stopTimer()
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in self.playerFinished(finished) }
    }

    private func playerFinished(_ finished: ObjectIdentifier) {
        guard let p = player, ObjectIdentifier(p) == finished else { return }
        stopPlayback()
    }

    // MARK: Timer

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        guard let p = player else { return }
        if p.isPlaying { playTime = p.currentTime }
        // A phone call pauses the player without telling us: show the play button again.
        if p.isPlaying != wasPlaying { objectWillChange.send() }
        wasPlaying = p.isPlaying
    }

    /// dBFS (-160…0) → 0…1 with a -50 dB floor. Pure, tested.
    nonisolated static func normalized(power: Float) -> Float {
        let floor: Float = -50
        guard power > floor else { return 0 }
        return min(1, (power - floor) / -floor)
    }
}
