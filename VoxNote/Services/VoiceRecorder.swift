import Foundation
import AVFoundation
import Speech
import UIKit

/// Recording. One pipeline: AVAudioEngine microphone tap → `CaptureSink` → audio file + live text.
/// (AVAudioRecorder can't share its audio, and running it beside AVAudioEngine means two owners of one microphone.)
/// Recording goes on while the phone is locked or another app is open (`UIBackgroundModes: audio`).
/// The file is closed on every interruption and every few minutes, so what was recorded is safe.
@MainActor
final class VoiceRecorder: ObservableObject {
    enum Phase: Equatable { case idle, recording, paused, saving }
    enum LiveText: Equatable { case off, listening, unavailable }

    static let barCount = 40
    /// A long recording is written in finished pieces of this length and joined when it is saved.
    static let partSeconds: TimeInterval = 600

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var elapsed: TimeInterval = 0
    /// Recent microphone levels, 0…1.
    @Published private(set) var levels: [Float] = []
    @Published private(set) var liveText = ""
    @Published private(set) var liveState: LiveText = .off
    /// Why the recording paused by itself.
    @Published private(set) var notice: String?

    let isMock: Bool
    private let captions = LiveCaption()
    private var wantsLiveText = false
    private var engine: AVAudioEngine?
    private var sink: CaptureSink?
    private var finishedSeconds: TimeInterval = 0
    private var partStart: TimeInterval = 0
    private var parts: [URL] = []
    private var workDir = FileManager.default.temporaryDirectory
    private var session = ""
    private var resumeAfterInterruption = false
    private var timer: Timer?
    private var mockTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    /// `-mockRecorder` feeds a generated tone through the same file pipeline (the simulator has no usable microphone).
    static var launchMock: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-mockRecorder")
        #else
        return false
        #endif
    }

    init(mock: Bool = false) {
        isMock = mock
        captions.onText = { [weak self] text in self?.liveText = text }
        captions.onRequest = { [weak self] request in self?.sink?.attach(request) }
        captions.onUnavailable = { [weak self] in self?.liveState = .unavailable }
        observe()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
    }

    static func requestMicrophone() async -> Bool {
        await AVAudioApplication.requestRecordPermission()
    }

    // MARK: Controls

    func start(in directory: URL, liveText wanted: Bool) throws {
        guard phase == .idle else { return }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        workDir = directory
        session = UUID().uuidString
        parts = []
        finishedSeconds = 0
        partStart = 0
        elapsed = 0
        levels = []
        liveText = ""
        notice = nil
        resumeAfterInterruption = false
        wantsLiveText = wanted
        liveState = wanted ? .listening : .off
        captions.reset()
        do {
            try run(activateSession: true)
        } catch {
            closeFile()
            discardParts()
            throw error
        }
        phase = .recording
        startCaptions()
        startTimer()
        KeepAwake.set("recording", true)
    }

    func pause() {
        guard phase == .recording else { return }
        stopRun()
        phase = .paused
        notice = nil
        KeepAwake.set("recording", false)
    }

    func resume() {
        guard phase == .paused else { return }
        resumeAfterInterruption = false
        do {
            try run(activateSession: true)
        } catch {
            stopRun()
            notice = "The microphone is busy. Your recording so far is safe."
            return
        }
        phase = .recording
        notice = nil
        startCaptions()
        KeepAwake.set("recording", true)
    }

    /// Saves the recording at `target`. Returns one file, several if the parts couldn't be joined, or none if nothing was recorded.
    func stop(target: URL) async -> [URL] {
        guard phase == .recording || phase == .paused else { return [] }
        closeFile()
        phase = .saving
        endSession()
        let files = parts
        let extraTime = ExtraTime()
        defer { extraTime.end() }
        let saved = await Task.detached(priority: .userInitiated) { RecordingParts.finish(files, target: target) }.value
        parts = []
        phase = .idle
        return saved
    }

    func cancel() {
        guard phase == .recording || phase == .paused else { return }
        closeFile()
        endSession()
        discardParts()
        phase = .idle
    }

    // MARK: Pipeline

    /// Starts the microphone. Continues the open file after a pause, or opens the next part.
    private func run(activateSession: Bool) throws {
        if sink == nil {
            let url = RecordingParts.partURL(in: workDir, session: session, number: parts.count + 1)
            sink = try CaptureSink(url: url)
            parts.append(url)
            partStart = finishedSeconds
        }
        guard let sink else { return }
        if isMock {
            try startMock(sink)
            return
        }
        if activateSession {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try audioSession.setActive(true)
        }
        let newEngine = AVAudioEngine()
        let input = newEngine.inputNode
        let format = input.outputFormat(forBus: 0)
        try sink.prepare(input: format)
        CaptureSink.installTap(on: input, format: format, sink: sink)
        newEngine.prepare()
        do {
            try newEngine.start()
        } catch {
            input.removeTap(onBus: 0)
            throw error
        }
        engine = newEngine
    }

    private func stopRun() {
        captions.stop()
        mockTask?.cancel()
        mockTask = nil
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        engine = nil
        if let sink { elapsed = finishedSeconds + sink.seconds }
    }

    /// Stops the microphone and finalises the current file, so it survives even if the app is closed.
    private func closeFile() {
        stopRun()
        guard let sink else { return }
        finishedSeconds += sink.seconds
        elapsed = finishedSeconds
        sink.finish()
        self.sink = nil
    }

    /// Finishes the current file and goes on in the next one. If that fails, recording simply stays in the current file.
    func startNextPart() {
        guard phase == .recording, let sink else { return }
        partStart = finishedSeconds + sink.seconds
        let url = RecordingParts.partURL(in: workDir, session: session, number: parts.count + 1)
        do {
            try sink.roll(to: url)
            parts.append(url)
        } catch {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func endSession() {
        stopTimer()
        KeepAwake.set("recording", false)
        if !isMock { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }

    private func discardParts() {
        parts.forEach { try? FileManager.default.removeItem(at: $0) }
        parts = []
    }

    private func startCaptions() {
        guard wantsLiveText else { return }
        if isMock { return }
        liveState = .listening
        captions.start()
    }

    // MARK: Interruptions

    private func observe() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let began = type == AVAudioSession.InterruptionType.began.rawValue
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume)
            Task { @MainActor in
                if began { self?.interruptionBegan() } else { self?.interruptionEnded(shouldResume: shouldResume) }
            }
        })
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.routeChanged() }
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.interruptionBegan() }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.enteredBackground() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.enteredForeground() }
        })
        // The app is about to be closed, so there is no time for a Task: finish the file right here.
        observers.append(center.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeFile() }
        })
    }

    /// Phone call, alarm, Siri or another app took the microphone.
    func interruptionBegan() {
        guard phase == .recording || phase == .paused else { return }
        let wasRecording = phase == .recording
        closeFile()
        phase = .paused
        if wasRecording {
            resumeAfterInterruption = true
            notice = "Paused by another app or a call. Everything so far is saved."
        }
        KeepAwake.set("recording", false)
    }

    func interruptionEnded(shouldResume: Bool) {
        guard phase == .paused, resumeAfterInterruption, shouldResume else { return }
        resume()
    }

    /// Phone locked or another app opened. Recording goes on; only the live text rests, because nobody sees it.
    /// A paused recording is closed, because iOS may stop the app at any time then.
    func enteredBackground() {
        switch phase {
        case .recording: captions.stop()
        case .paused: closeFile()
        case .idle, .saving: break
        }
    }

    func enteredForeground() {
        guard phase == .recording else { return }
        startCaptions()
    }

    /// Headset plugged in or removed: the engine stopped by itself. Go on in the same file with the new microphone.
    private func routeChanged() {
        guard phase == .recording, let engine, !engine.isRunning else { return }
        stopRun()
        do {
            try run(activateSession: false)
            startCaptions()
        } catch {
            stopRun()
            phase = .paused
            notice = "The microphone changed. Tap resume to go on."
            KeepAwake.set("recording", false)
        }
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
        guard phase == .recording, let sink else { return }
        if sink.writeFailed {
            closeFile()
            phase = .paused
            notice = "Couldn't write more audio. Check free storage. Everything so far is saved."
            KeepAwake.set("recording", false)
            return
        }
        elapsed = finishedSeconds + sink.seconds
        if elapsed - partStart >= Self.partSeconds { startNextPart() }
        levels.append(sink.currentLevel)
        if levels.count > Self.barCount { levels.removeFirst(levels.count - Self.barCount) }
    }

    // MARK: Mock

    static let mockWords = "We're testing the checkout flow with five customers on Thursday".split(separator: " ").map(String.init)

    private func startMock(_ sink: CaptureSink) throws {
        guard let format = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1) else { throw CaptureSink.Failure.microphone }
        try sink.prepare(input: format)
        let showWords = wantsLiveText
        mockTask = Task { [weak self] in
            var step = 0
            while !Task.isCancelled {
                if let buffer = Self.mockBuffer(format: format, step: step) { sink.append(buffer) }
                step += 1
                if showWords { self?.liveText = Self.mockWords.prefix(step / 2).joined(separator: " ") }
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
    }

    /// 0.1 s of tone whose loudness changes with each step.
    private static func mockBuffer(format: AVAudioFormat, step: Int) -> AVAudioPCMBuffer? {
        let count = 4_800
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)),
              let data = buffer.floatChannelData else { return nil }
        buffer.frameLength = AVAudioFrameCount(count)
        let loudness = Float(0.01 + 0.4 * abs(sin(Double(step) * 0.9)))
        for i in 0..<count {
            data[0][i] = loudness * Float(sin(2 * Double.pi * 220 * Double(i) / 48_000))
        }
        return buffer
    }
}
