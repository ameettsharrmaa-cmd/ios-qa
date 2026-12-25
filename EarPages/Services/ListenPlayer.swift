import AVFoundation
import Foundation
import MediaPlayer
import UIKit

/// The word being spoken. Kept apart from the player so only the reading screen redraws with every word.
@MainActor
final class WordTracker: ObservableObject {
    @Published var range: NSRange?
}

enum SleepChoice: Equatable {
    case off
    case minutes(Int)
    case endOfChapter

    static let minuteOptions = [5, 10, 15, 30, 45, 60]
}

private struct LoadedChapter: Sendable {
    let text: String
    let sentences: [NSRange]
}

/// Reads a book aloud with the iPhone's voices, one sentence at a time.
/// Pausing stops the synthesizer and remembers the word, so speed, voice and interruptions always resume cleanly.
@MainActor
final class ListenPlayer: NSObject, ObservableObject {
    @Published private(set) var bookID: UUID?
    @Published private(set) var chapterIndex = 0
    @Published private(set) var text = ""
    @Published private(set) var sentences: [NSRange] = []
    @Published private(set) var sentenceIndex = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isReady = false
    @Published private(set) var sleep: SleepChoice = .off
    @Published private(set) var sleepDate: Date?
    @Published var notice: String?

    @Published var speed: Double {
        didSet {
            UserDefaults.standard.set(speed, forKey: ListenPlayer.speedKey)
            restartIfPlaying()
        }
    }
    @Published var voiceIdentifier: String {
        didSet {
            UserDefaults.standard.set(voiceIdentifier, forKey: VoiceCatalog.voiceKey)
            restartIfPlaying()
        }
    }
    var isPro = false {
        didSet { if oldValue != isPro { restartIfPlaying() } }
    }

    static let speedKey = "listen.speed"
    let words = WordTracker()

    private weak var library: LibraryStore?
    private weak var meter: SpeedMeter?
    private var synthesizer = AVSpeechSynthesizer()
    private var current: AVSpeechUtterance?
    /// Keeps the last utterance alive so a late callback can't be mistaken for the new one.
    private var previous: AVSpeechUtterance?
    private var utteranceStart = 0
    /// Where in the chapter to go on after a pause.
    private var resumeOffset = 0
    private var loadTask: Task<Void, Never>?
    private var loadFailed = false
    /// A finished book is open but not started again: it stays "Finished" until the user plays or moves in it.
    private var staysFinished = false
    private var generation = 0
    private var sleepTask: Task<Void, Never>?
    private var pausedByInterruption = false
    private var artwork: MPMediaItemArtwork?
    private var observers: [NSObjectProtocol] = []

    override init() {
        let saved = UserDefaults.standard.double(forKey: ListenPlayer.speedKey)
        speed = saved > 0 ? saved : 1
        voiceIdentifier = UserDefaults.standard.string(forKey: VoiceCatalog.voiceKey) ?? ""
        super.init()
        synthesizer.delegate = self
        observeAudioSession()
        setUpRemoteCommands()
    }

    func attach(library: LibraryStore, meter: SpeedMeter) {
        self.library = library
        self.meter = meter
    }

    // MARK: - What is playing

    var book: EPBook? { library?.book(bookID) }

    var voice: AVSpeechSynthesisVoice? {
        VoiceCatalog.voice(identifier: voiceIdentifier, language: book?.language)
    }

    var curve: SpeedCurve { meter?.curve(for: voice) ?? .estimate }

    /// The speed really used: what the voice can do, and up to 1.5× in the free version.
    var effectiveSpeed: Double {
        curve.nearest(isPro ? speed : min(speed, LibraryLogic.freeMaxSpeed))
    }

    var sentenceRange: NSRange? { sentences.indices.contains(sentenceIndex) ? sentences[sentenceIndex] : nil }

    var position: EPPosition {
        EPPosition(chapter: chapterIndex, offset: isReady ? (sentenceRange?.location ?? 0) : resumeOffset)
    }

    /// 0...1 within the chapter.
    var chapterProgress: Double {
        let length = (text as NSString).length
        guard isReady, length > 0, let range = sentenceRange else { return 0 }
        if let book, book.isFinished { return 1 }
        return Double(range.location) / Double(length)
    }

    var secondsLeftInChapter: Double {
        let length = (text as NSString).length
        return ListenTime.seconds(characters: length - (sentenceRange?.location ?? 0), speed: effectiveSpeed)
    }

    // MARK: - Opening

    /// Shows a book in the player. Keeps going if the same book is already there.
    func open(_ id: UUID, at position: EPPosition? = nil, autoplay: Bool) {
        guard let book = library?.book(id), !book.chapters.isEmpty else { return }
        if bookID == id, position == nil {
            if autoplay, !isPlaying { play() }
            return
        }
        if bookID != id {
            stopSpeech()
            saveProgress()
            bookID = id
            artwork = nil
        }
        library?.markPlayed(id)
        var target = ReadingProgress.clamp(book.chapters, position ?? book.position)
        if position == nil, book.isFinished { target = EPPosition() }
        load(target.chapter, offset: target.offset, play: autoplay, staysFinished: position == nil && book.isFinished && !autoplay)
    }

    private func load(_ chapter: Int, offset: Int, play: Bool, atEnd: Bool = false, staysFinished: Bool = false) {
        guard let library, let book, let url = library.chapterURL(book, chapter) else { return }
        loadTask?.cancel()
        generation += 1
        let mine = generation
        stopSpeech()
        loadFailed = false
        self.staysFinished = staysFinished
        isReady = false
        isPlaying = play
        chapterIndex = chapter
        resumeOffset = offset
        text = ""
        sentences = []
        sentenceIndex = 0
        loadTask = Task { [weak self] in
            let loaded = await Task.detached(priority: .userInitiated) { () -> LoadedChapter? in
                guard let text = LibraryStore.readChapter(url) else { return nil }
                return LoadedChapter(text: text, sentences: SentenceSplitter.ranges(in: text))
            }.value
            guard let self, self.generation == mine else { return }
            self.show(loaded, offset: offset, atEnd: atEnd)
        }
    }

    private func show(_ loaded: LoadedChapter?, offset: Int, atEnd: Bool) {
        guard let loaded else {
            isPlaying = false
            loadFailed = true
            notice = "This chapter couldn't be opened."
            return
        }
        text = loaded.text
        sentences = loaded.sentences
        sentenceIndex = atEnd ? max(sentences.count - 1, 0) : SentenceSplitter.index(at: offset, in: sentences)
        resumeOffset = atEnd ? (sentenceRange?.location ?? 0) : offset
        isReady = true
        saveProgress()
        if isPlaying {
            if sentences.isEmpty { chapterEnded() } else if activateSession() { speak(from: resumeOffset) }
        }
        updateNowPlaying()
    }

    // MARK: - Transport

    func toggle() {
        if isPlaying { pause() } else { play() }
    }

    func play() {
        guard let book, !isPlaying else { return }
        pausedByInterruption = false
        library?.markPlayed(book.id)
        if book.isFinished {
            load(0, offset: 0, play: true)
            return
        }
        if loadFailed {
            load(chapterIndex, offset: resumeOffset, play: true)
            return
        }
        isPlaying = true
        guard isReady else { return } // starts as soon as the chapter has loaded
        if sentences.isEmpty {
            chapterEnded()
        } else if activateSession() {
            speak(from: resumeOffset)
            updateNowPlaying()
        }
    }

    func pause() {
        guard isPlaying else { return }
        isPlaying = false
        if let word = words.range { resumeOffset = word.location }
        stopSpeech(keepWord: true)
        saveProgress()
        library?.saveNow()
        updateNowPlaying()
    }

    /// Stops and clears the player, for example when its book is deleted.
    func close() {
        loadTask?.cancel()
        generation += 1
        stopSpeech()
        setSleep(.off)
        isPlaying = false
        isReady = false
        bookID = nil
        text = ""
        sentences = []
        sentenceIndex = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    func nextSentence() {
        guard isReady else { return }
        if sentenceIndex + 1 < sentences.count {
            seek(toSentence: sentenceIndex + 1)
        } else {
            goToChapter(chapterIndex + 1)
        }
    }

    func previousSentence() {
        guard isReady else { return }
        if sentenceIndex > 0 {
            seek(toSentence: sentenceIndex - 1)
        } else if chapterIndex > 0 {
            load(chapterIndex - 1, offset: 0, play: isPlaying, atEnd: true)
        }
    }

    func seek(toSentence index: Int) {
        guard isReady, sentences.indices.contains(index) else { return }
        stopSpeech()
        sentenceIndex = index
        resumeOffset = sentences[index].location
        staysFinished = false
        saveProgress()
        if isPlaying { speak(from: resumeOffset) }
        updateNowPlaying()
    }

    func seek(toOffset offset: Int) {
        seek(toSentence: SentenceSplitter.index(at: offset, in: sentences))
    }

    func seek(toFraction fraction: Double) {
        let length = Double((text as NSString).length)
        seek(toOffset: Int(length * min(max(fraction, 0), 1)))
    }

    func goToChapter(_ index: Int) {
        guard let book, book.chapters.indices.contains(index) else { return }
        load(index, offset: 0, play: isPlaying)
    }

    // MARK: - Bookmarks

    var currentBookmark: EPBookmark? { book?.bookmarks.first { $0.position == position } }

    /// Adds or removes a bookmark at this sentence. Returns true when one was added.
    func toggleBookmark() -> Bool {
        guard let book, isReady, let range = sentenceRange else { return false }
        if let existing = currentBookmark {
            library?.removeBookmark(book.id, existing.id)
            return false
        }
        let snippet = String((text as NSString).substring(with: range).prefix(160))
        library?.addBookmark(book.id, at: position, snippet: snippet)
        return true
    }

    // MARK: - Sleep timer

    func setSleep(_ choice: SleepChoice) {
        sleepTask?.cancel()
        sleepTask = nil
        sleepDate = nil
        sleep = choice
        guard case .minutes(let minutes) = choice else { return }
        let seconds = Double(minutes) * 60
        sleepDate = Date().addingTimeInterval(seconds)
        sleepTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pause()
            self.setSleep(.off)
        }
    }

    // MARK: - Speaking

    private func activateSession() -> Bool {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .spokenAudio)
            try session.setActive(true)
            return true
        } catch {
            isPlaying = false
            notice = "Another app is using the sound. Try again in a moment."
            return false
        }
    }

    private func speak(from offset: Int) {
        guard let sentence = sentenceRange else { return }
        let ns = text as NSString
        let end = NSMaxRange(sentence)
        let inside = offset > sentence.location && offset < end
        let start = inside ? offset : sentence.location
        let utterance = AVSpeechUtterance(string: ns.substring(with: NSRange(location: start, length: end - start)))
        utterance.voice = voice
        utterance.rate = curve.rate(for: effectiveSpeed)
        utterance.postUtteranceDelay = endsParagraph(end, ns) ? 0.35 / effectiveSpeed : 0
        utteranceStart = start
        previous = current ?? previous
        current = utterance
        synthesizer.speak(utterance)
    }

    private func endsParagraph(_ end: Int, _ ns: NSString) -> Bool {
        guard sentences.indices.contains(sentenceIndex + 1) else { return true }
        let next = sentences[sentenceIndex + 1].location
        guard next > end else { return false }
        return ns.range(of: "\n", options: [], range: NSRange(location: end, length: next - end)).location != NSNotFound
    }

    private func stopSpeech(keepWord: Bool = false) {
        previous = current ?? previous
        current = nil
        if !keepWord { words.range = nil }
        if synthesizer.isSpeaking || synthesizer.isPaused { synthesizer.stopSpeaking(at: .immediate) }
    }

    private func restartIfPlaying() {
        guard isPlaying, isReady else { return }
        if let word = words.range { resumeOffset = word.location }
        stopSpeech(keepWord: true)
        speak(from: resumeOffset)
        updateNowPlaying()
    }

    private func isCurrent(_ id: ObjectIdentifier) -> Bool {
        guard let current else { return false }
        return ObjectIdentifier(current) == id
    }

    private func willSpeak(_ range: NSRange, _ id: ObjectIdentifier) {
        guard isCurrent(id), range.location != NSNotFound else { return }
        let word = NSRange(location: utteranceStart + range.location, length: range.length)
        guard NSMaxRange(word) <= (text as NSString).length else { return }
        words.range = word
    }

    private func finished(_ id: ObjectIdentifier) {
        guard isCurrent(id), isPlaying else { return }
        words.range = nil
        previous = current
        current = nil
        if sentenceIndex + 1 < sentences.count {
            sentenceIndex += 1
            resumeOffset = sentences[sentenceIndex].location
            saveProgress()
            speak(from: resumeOffset)
            updateNowPlaying()
        } else {
            chapterEnded()
        }
    }

    private func chapterEnded() {
        guard let book else { return }
        let next = chapterIndex + 1
        if next < book.chapters.count {
            let stopHere = sleep == .endOfChapter
            if stopHere { setSleep(.off) }
            load(next, offset: 0, play: !stopHere)
            if stopHere { library?.saveNow() }
        } else {
            isPlaying = false
            if sleep == .endOfChapter { setSleep(.off) }
            staysFinished = true
            library?.savePosition(book.id, ReadingProgress.end(book.chapters))
            library?.saveNow()
            updateNowPlaying()
        }
    }

    private func saveProgress() {
        guard let bookID, isReady, !staysFinished else { return }
        library?.savePosition(bookID, position)
    }

    // MARK: - Lock screen

    private func updateNowPlaying() {
        guard let book else { return }
        if artwork == nil, let image = CoverImages.image(for: book, url: library?.coverURL(book)) {
            artwork = Self.makeArtwork(image)
        }
        let length = (text as NSString).length
        let speed = effectiveSpeed
        // Times are estimates; the lock screen needs them to draw its progress bar.
        let info: [String: Any] = [
            MPMediaItemPropertyTitle: book.chapterTitleOrTitle(chapterIndex),
            MPMediaItemPropertyAlbumTitle: book.title,
            MPMediaItemPropertyArtist: book.author.isEmpty ? book.title : book.author,
            MPMediaItemPropertyPlaybackDuration: ListenTime.seconds(characters: length, speed: speed),
            MPNowPlayingInfoPropertyElapsedPlaybackTime:
                ListenTime.seconds(characters: sentenceRange?.location ?? 0, speed: speed),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        var full = info
        if let artwork { full[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = full
    }

    /// The system asks for the picture on its own thread, so the closure must not belong to the main actor.
    private nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func setUpRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        add(center.playCommand) { $0.play() }
        add(center.pauseCommand) { $0.pause() }
        add(center.togglePlayPauseCommand) { $0.toggle() }
        add(center.nextTrackCommand) { $0.nextSentence() }
        add(center.previousTrackCommand) { $0.previousSentence() }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let seconds = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else { return .commandFailed }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.seek(toOffset: Int(seconds * ListenTime.charactersPerSecond * self.effectiveSpeed))
            }
            return .success
        }
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (ListenPlayer) -> Void) {
        command.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in
                if let self { action(self) }
            }
            return .success
        }
    }

    // MARK: - Calls, alarms and headphones

    private func observeAudioSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: session,
                                            queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in self?.interrupted(type, options) }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session,
                                            queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor [weak self] in self?.pause() } // headphones were unplugged
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session,
                                            queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.rebuildSynthesizer() }
        })
    }

    private func interrupted(_ rawType: UInt?, _ rawOptions: UInt) {
        guard let rawType, let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        switch type {
        case .began:
            let wasPlaying = isPlaying
            pause()
            pausedByInterruption = wasPlaying
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            if pausedByInterruption, options.contains(.shouldResume) { play() }
            pausedByInterruption = false
        @unknown default:
            break
        }
    }

    private func rebuildSynthesizer() {
        pause()
        synthesizer = AVSpeechSynthesizer()
        synthesizer.delegate = self
    }
}

extension ListenPlayer: AVSpeechSynthesizerDelegate {
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer,
                                       willSpeakRangeOfSpeechString characterRange: NSRange,
                                       utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.willSpeak(characterRange, id) }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let id = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in self?.finished(id) }
    }
}

extension EPBook {
    func chapterTitleOrTitle(_ index: Int) -> String {
        chapters.indices.contains(index) ? chapters[index].title : title
    }
}
