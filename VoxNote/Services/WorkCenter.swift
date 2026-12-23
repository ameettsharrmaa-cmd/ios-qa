import Foundation

/// Runs transcription and note making, so the work goes on when the user leaves the recording's screen.
@MainActor
final class WorkCenter: ObservableObject {
    @Published private(set) var transcribing: Set<UUID> = [] { didSet { stayAwake() } }
    /// Progress 0…1 per recording.
    @Published private(set) var noting: [UUID: Double] = [:] { didSet { stayAwake() } }
    @Published private(set) var errors: [UUID: String] = [:]

    private let transcripts = TranscriptQuota()
    private let notes = NotesQuota()

    /// A locked phone would stop the work half way.
    private func stayAwake() { KeepAwake.set("work", !transcribing.isEmpty || !noting.isEmpty) }

    /// Work that is still running already counts against the free uses.
    func canTranscribe(isPro: Bool) -> Bool { isPro || transcripts.remaining > transcribing.count }
    func canMakeNotes(isPro: Bool) -> Bool { isPro || notes.remaining > noting.count }

    func transcribe(_ r: Recording, store: RecordingStore, isPro: Bool) {
        guard !transcribing.contains(r.id) else { return }
        transcribing.insert(r.id)
        errors[r.id] = nil
        let url = store.url(for: r)
        Task {
            do {
                let result = try await Transcriber.transcribe(url)
                if result.text.isEmpty && store.recording(r.id)?.spokenText != nil {
                    // "Transcribe again" in the wrong language must not wipe the text that is there.
                    errors[r.id] = "No words were found in this language. Your text is unchanged."
                    transcribing.remove(r.id)
                    return
                }
                store.modify(r.id) {
                    $0.transcript = result.text.isEmpty ? Recording.noSpeech : result.text
                    $0.lines = result.lines
                }
                transcripts.record(isPro: isPro)
            } catch {
                errors[r.id] = error.localizedDescription
            }
            transcribing.remove(r.id)
        }
    }

    func makeNotes(_ r: Recording, store: RecordingStore, isPro: Bool) {
        guard noting[r.id] == nil, let text = r.spokenText else { return }
        noting[r.id] = 0
        Task {
            let result = await NoteMaker.make(transcript: text) { [weak self] value in self?.noting[r.id] = value }
            store.modify(r.id) { Self.apply(result, to: &$0, startedFrom: r) }
            notes.record(isPro: isPro)
            noting[r.id] = nil
        }
    }

    /// Making notes takes a while. What the user wrote or changed in that time stays. Pure, tested.
    nonisolated static func apply(_ result: NotesResult, to now: inout Recording, startedFrom before: Recording) {
        let old = Set(before.todos ?? [])
        let mine = (now.todos ?? []).filter { !old.contains($0) }
        let new = result.todos.filter { text in !mine.contains { $0.text.caseInsensitiveCompare(text) == .orderedSame } }
        now.todos = new.map { TodoItem(text: $0) } + mine
        guard now.summary == before.summary else { return }
        now.summary = result.summary
        now.notesSource = result.source
    }
}
