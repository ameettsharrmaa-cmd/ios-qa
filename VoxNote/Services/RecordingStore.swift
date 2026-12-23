import Foundation
import AVFoundation

/// Audio files + JSON indexes in Documents/VoxNote. Everything stays on the device.
/// Folders have their own file, so recordings.json keeps the format of the first version.
@MainActor
final class RecordingStore: ObservableObject {
    @Published private(set) var recordings: [Recording] = []
    @Published private(set) var folders: [Folder] = []
    let dir: URL
    private var indexURL: URL { dir.appendingPathComponent("recordings.json") }
    private var foldersURL: URL { dir.appendingPathComponent("folders.json") }
    /// Unsaved parts of the running recording.
    var workDir: URL { dir.appendingPathComponent("InProgress", isDirectory: true) }
    private var didRecover = false
    /// The list couldn't be written, for example because the iPhone is full. Shown as an alert.
    @Published var saveFailed = false
    private var toldAboutSaving = false
    /// The list is there but couldn't be read (the phone was still locked).
    private var indexBlocked = false

    init(directory: URL? = nil) {
        dir = directory ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("VoxNote", isDirectory: true)
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") {
            try? FileManager.default.removeItem(at: dir)
            TranscriptQuota().reset()
            NotesQuota().reset()
            UserDefaults.standard.removeObject(forKey: SpeechLanguage.key)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
        if args.contains("-sampleData") && recordings.isEmpty { seedSamples() }
    }

    func url(for r: Recording) -> URL { dir.appendingPathComponent(r.fileName) }

    func newFileURL(ext: String = "m4a") -> URL { dir.appendingPathComponent("rec-\(UUID().uuidString).\(ext)") }

    @discardableResult
    func add(fileURL: URL, title: String? = nil, imported: Bool = false,
             folderID: UUID? = nil, createdAt: Date = Date()) -> Recording {
        let duration = (try? AVAudioPlayer(contentsOf: fileURL).duration) ?? 0
        var r = Recording(title: title ?? Format.defaultTitle(date: createdAt), fileName: fileURL.lastPathComponent,
                          createdAt: createdAt, duration: duration, imported: imported)
        r.folderID = folder(folderID)?.id
        recordings.insert(r, at: 0)
        persist()
        return r
    }

    /// Copies an external audio file into the library.
    func importFile(_ external: URL) -> Recording? {
        let target = newFileURL(ext: external.pathExtension.isEmpty ? "m4a" : external.pathExtension)
        do {
            try FileManager.default.copyItem(at: external, to: target)
            _ = try AVAudioPlayer(contentsOf: target) // a file that can't be played would be a dead entry
            return add(fileURL: target, title: external.deletingPathExtension().lastPathComponent, imported: true)
        } catch {
            try? FileManager.default.removeItem(at: target)
            return nil
        }
    }

    func update(_ r: Recording) {
        guard let i = recordings.firstIndex(where: { $0.id == r.id }) else { return }
        recordings[i] = r
        persist()
    }

    /// Changes one recording as it is now, so work that finishes late can't undo a newer edit.
    func modify(_ id: UUID, _ change: (inout Recording) -> Void) {
        guard let i = recordings.firstIndex(where: { $0.id == id }) else { return }
        change(&recordings[i])
        persist()
    }

    func delete(_ r: Recording) {
        try? FileManager.default.removeItem(at: url(for: r))
        recordings.removeAll { $0.id == r.id }
        persist()
    }

    func recording(_ id: UUID) -> Recording? { recordings.first { $0.id == id } }

    // MARK: Folders

    func folder(_ id: UUID?) -> Folder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    func items(in folderID: UUID) -> [Recording] { recordings.filter { $0.folderID == folderID } }

    /// Trimmed name, or nil if it is empty or another folder already has it.
    func validName(_ name: String, for id: UUID? = nil) -> String? {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return nil }
        let taken = folders.contains { $0.id != id && $0.name.caseInsensitiveCompare(n) == .orderedSame }
        return taken ? nil : n
    }

    @discardableResult
    func addFolder(_ name: String) -> Folder? {
        guard let n = validName(name) else { return nil }
        let f = Folder(name: n)
        folders.append(f)
        persistFolders()
        return f
    }

    func renameFolder(_ id: UUID, to name: String) {
        guard let i = folders.firstIndex(where: { $0.id == id }), let n = validName(name, for: id) else { return }
        folders[i].name = n
        persistFolders()
    }

    /// Removes the folder only. Its recordings stay in the library.
    func deleteFolder(_ id: UUID) {
        for i in recordings.indices where recordings[i].folderID == id { recordings[i].folderID = nil }
        persist()
        folders.removeAll { $0.id == id }
        persistFolders()
    }

    func move(_ recordingID: UUID, to folderID: UUID?) {
        let target = folder(folderID)?.id
        modify(recordingID) { $0.folderID = target }
    }

    // MARK: Background work

    /// Saves recordings that were cut off because the app was closed. Runs once, at launch.
    func recoverUnfinished() async {
        guard !didRecover else { return }
        didRecover = true
        addLostFiles()
        for parts in RecordingParts.unfinished(in: workDir) {
            guard let first = parts.first else { continue }
            let attributes = try? FileManager.default.attributesOfItem(atPath: first.path)
            let date = attributes?[.creationDate] as? Date ?? Date()
            let target = newFileURL()
            let saved = await Task.detached { RecordingParts.finish(parts, target: target) }.value
            for url in saved { add(fileURL: url, title: "Recovered recording", createdAt: date) }
            // What is left can't be opened: a file that was still being written when the app died.
            for part in parts where !RecordingParts.isReadable(part) { try? FileManager.default.removeItem(at: part) }
            recordings.sort { $0.createdAt > $1.createdAt }
            persist()
        }
    }

    /// Audio files that are missing from the list, because the list couldn't be saved when they were recorded.
    private func addLostFiles() {
        guard !indexBlocked else { return }
        let known = Set(recordings.map(\.fileName))
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        for name in names.sorted() where name.hasPrefix("rec-") && !known.contains(name) {
            let url = dir.appendingPathComponent(name)
            guard RecordingParts.isReadable(url) else { continue }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            add(fileURL: url, title: "Recovered recording", createdAt: attributes?[.creationDate] as? Date ?? Date())
        }
        recordings.sort { $0.createdAt > $1.createdAt }
    }

    /// Reads real loudness for the small waveforms of recordings that don't have it yet.
    func measureLevels() async {
        for r in recordings where r.levels == nil {
            let file = url(for: r)
            let levels = await Task.detached(priority: .utility) { WaveformReader.levels(of: file) }.value
            modify(r.id) { $0.levels = levels }
        }
    }

    /// Bytes used by the audio files.
    func storageUsed() -> Int64 {
        var total: Int64 = 0
        for r in recordings {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url(for: r).path)
            total += (attributes?[.size] as? NSNumber)?.int64Value ?? 0
        }
        return total
    }

    private func load() {
        if let data = try? Data(contentsOf: foldersURL),
           let list = try? JSONDecoder().decode([Folder].self, from: data) { folders = list }
        guard let data = try? Data(contentsOf: indexURL) else {
            indexBlocked = FileManager.default.fileExists(atPath: indexURL.path)
            return
        }
        indexBlocked = false
        guard let list = try? JSONDecoder().decode([Recording].self, from: data) else {
            // Keep an index we can't read instead of overwriting it with the next save.
            try? data.write(to: dir.appendingPathComponent("recordings-unreadable.json"), options: .atomic)
            return
        }
        // Drop entries whose audio file is gone.
        recordings = list.filter { FileManager.default.fileExists(atPath: url(for: $0).path) }
            .sorted { $0.createdAt > $1.createdAt }
        for i in recordings.indices where folder(recordings[i].folderID) == nil { recordings[i].folderID = nil }
    }

    /// The phone was locked when the list was read. Reads it now and adds what was recorded since. Until that works
    /// nothing is written, because a new list would replace all titles and transcripts.
    func openIfBlocked() {
        guard indexBlocked else { return }
        let new = recordings
        load()
        guard !indexBlocked else { return }
        let known = Set(recordings.map(\.id))
        recordings = (recordings + new.filter { !known.contains($0.id) }).sorted { $0.createdAt > $1.createdAt }
        if !new.isEmpty { persist() }
    }

    private func persistFolders() {
        guard !indexBlocked else { return }
        write(try? JSONEncoder().encode(folders), to: foldersURL)
    }

    private func persist() {
        guard !indexBlocked else { return openIfBlocked() }
        write(try? JSONEncoder().encode(recordings), to: indexURL)
    }

    private func write(_ data: Data?, to url: URL) {
        guard let data else { return }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUnlessOpen])
            toldAboutSaving = false
        } catch {
            guard !toldAboutSaving else { return }
            toldAboutSaving = true
            Task { [weak self] in
                // The recording screen may be closing right now, and an alert can't open during that.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                self?.saveFailed = true
            }
        }
    }

    /// Short tone files with ready transcripts, for first-run QA and screenshots.
    private func seedSamples() {
        let meetings = addFolder("Meetings")
        let lectures = addFolder("Lectures")
        let samples: [(String, Double, String?)] = [
            ("Team standup", 9, "Quick update from the design team. The onboarding screens are done and handed off. Next we're testing the checkout flow with five customers on Thursday. Blocker: we still need final copy for the pricing page."),
            ("Lecture — Intro to Economics", 14, "Today we'll cover supply and demand. When the price of a good rises, the quantity demanded usually falls. Keep that relationship in mind for Friday's quiz."),
            ("Grocery idea", 4, nil),
        ]
        for (i, s) in samples.enumerated() {
            let url = newFileURL(ext: "caf")
            Self.writeTone(to: url, seconds: s.1, frequency: 220 + Double(i) * 110)
            var r = add(fileURL: url, title: s.0)
            r.createdAt = Date().addingTimeInterval(-Double(i + 1) * 3600 * 5)
            r.transcript = s.2
            if i == 0 {
                r.folderID = meetings?.id
                r.lines = Self.sampleLines(s.2 ?? "", seconds: s.1)
            }
            if i == 1 { r.folderID = lectures?.id }
            update(r)
        }
        recordings.sort { $0.createdAt > $1.createdAt }
        persist()
    }

    private static func sampleLines(_ text: String, seconds: Double) -> [TranscriptLine] {
        let sentences = TextSplit.sentences(text)
        return sentences.enumerated().map { i, s in
            TranscriptLine(start: seconds * Double(i) / Double(max(sentences.count, 1)), text: s)
        }
    }

    nonisolated static func writeTone(to url: URL, seconds: Double, frequency: Double) {
        let rate = 16_000.0
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let file = try? AVAudioFile(forWriting: url, settings: format.settings),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * seconds)) else { return }
        buffer.frameLength = buffer.frameCapacity
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(buffer.frameLength) {
            let t = Double(i) / rate
            data[i] = Float(0.2 * sin(2 * .pi * frequency * t) * (0.6 + 0.4 * sin(2 * .pi * 0.5 * t)))
        }
        try? file.write(from: buffer)
    }
}
