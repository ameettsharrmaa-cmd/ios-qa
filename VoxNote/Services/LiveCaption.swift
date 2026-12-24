import Foundation
import Speech

/// Live text while recording: a preview only. It listens to copies of the buffers that are being written to the
/// file, runs on the device, and simply goes quiet when something fails.
@MainActor
final class LiveCaption {
    var onText: ((String) -> Void)?
    /// Gives the recorder the request that should receive audio (nil = none).
    var onRequest: ((SFSpeechAudioBufferRecognitionRequest?) -> Void)?
    var onUnavailable: (() -> Void)?

    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var assembler = CaptionAssembler()
    private var generation = 0
    private var failures = 0

    func reset() {
        stop()
        assembler = CaptionAssembler()
    }

    func start() {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized,
              let r = SFSpeechRecognizer(locale: Transcriber.locale), r.isAvailable,
              r.supportsOnDeviceRecognition else {
            onUnavailable?()
            return
        }
        recognizer = r
        failures = 0
        begin()
    }

    func stop() {
        generation += 1
        onRequest?(nil)
        request?.endAudio()
        task?.cancel()
        task = nil
        request = nil
        assembler.commit()
    }

    private func begin() {
        guard let recognizer else { return }
        generation += 1
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        req.requiresOnDeviceRecognition = true
        req.taskHint = .dictation
        request = req
        task = recognizer.recognitionTask(with: req, resultHandler: Self.makeHandler(owner: self, generation: generation))
        onRequest?(req)
    }

    nonisolated private static func makeHandler(owner: LiveCaption, generation: Int)
        -> @Sendable (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        return { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString
            let ended = error != nil || (result?.isFinal ?? false)
            Task { @MainActor in owner?.receive(text: text, ended: ended, generation: generation) }
        }
    }

    private func receive(text: String?, ended: Bool, generation g: Int) {
        guard g == generation else { return }
        if let text, !text.isEmpty {
            failures = 0
            assembler.update(text)
            onText?(assembler.tail)
        }
        guard ended else { return }
        // The recogniser stops by itself (silence, limits). Keep the text and listen again, a bit later.
        assembler.commit()
        onRequest?(nil)
        task = nil
        request = nil
        failures += 1
        guard failures < 40 else {
            onUnavailable?()
            return
        }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard let self, self.generation == g else { return }
            self.begin()
        }
    }
}

/// Joins the recogniser's partial results. After a silence it may start again from an empty text, so a sudden
/// big shrink means "new sentence", not "the old words were wrong". Pure, tested.
struct CaptionAssembler {
    private(set) var committed = ""
    private(set) var current = ""

    var text: String { [committed, current].filter { !$0.isEmpty }.joined(separator: " ") }

    /// The last few lines, starting at a word.
    var tail: String {
        let all = text
        guard all.count > 400 else { return all }
        let cut = all.suffix(400)
        guard let space = cut.firstIndex(of: " ") else { return String(cut) }
        return "…" + String(cut[cut.index(after: space)...])
    }

    mutating func update(_ partial: String) {
        let old = Format.wordCount(current)
        if old >= 6 && Format.wordCount(partial) * 2 <= old { commit() }
        current = partial
    }

    mutating func commit() {
        committed = String(text.suffix(1200))
        current = ""
    }
}
