import Foundation
import AVFoundation
import Speech

/// Receives microphone buffers on the audio queue: writes them to one audio file, measures loudness and
/// hands the same buffers to live text when that is running. Writing never depends on live text.
final class CaptureSink: @unchecked Sendable {
    enum Failure: LocalizedError {
        case microphone
        var errorDescription: String? { "The microphone isn't available right now." }
    }

    static let sampleRate: Double = 44_100
    static let fileSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue,
    ]

    private let outFormat: AVAudioFormat
    private let lock = NSLock()
    // Everything below is only touched while holding `lock`.
    private var file: AVAudioFile?
    private var converter: AVAudioConverter?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var frames: Double = 0
    private var level: Float = 0
    private var failed = false

    init(url: URL) throws {
        let f = try AVAudioFile(forWriting: url, settings: Self.fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        file = f
        outFormat = f.processingFormat
    }

    /// Call before each run: the microphone format changes with the route (built-in, headset, USB).
    func prepare(input: AVAudioFormat) throws {
        guard input.sampleRate > 0, input.channelCount > 0,
              let c = AVAudioConverter(from: input, to: outFormat) else { throw Failure.microphone }
        lock.lock()
        converter = c
        lock.unlock()
    }

    func attach(_ newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        request = newRequest
        lock.unlock()
    }

    /// Seconds of audio written so far.
    var seconds: TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        return frames / Self.sampleRate
    }

    var currentLevel: Float {
        lock.lock()
        defer { lock.unlock() }
        return level
    }

    /// True when the file could not be written, usually because storage is full.
    var writeFailed: Bool {
        lock.lock()
        defer { lock.unlock() }
        return failed
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        write(buffer)
        request?.append(buffer)
        lock.unlock()
    }

    /// Closes the current file and goes on in a new one, without stopping the microphone.
    /// An open .m4a can't be read after a crash or an empty battery, so long recordings are kept in finished pieces.
    func roll(to next: URL) throws {
        let opened = try AVAudioFile(forWriting: next, settings: Self.fileSettings, commonFormat: .pcmFormatFloat32, interleaved: false)
        lock.lock()
        file = opened // releasing the previous file finalises it
        lock.unlock()
    }

    /// Closes the file so it can be read, even if the app is stopped right after.
    func finish() {
        lock.lock()
        file = nil // AVAudioFile finalises the file when it is released
        converter = nil
        request = nil
        level = 0
        lock.unlock()
    }

    // Separate function, so no local reference to `file` is alive once `append` releases the lock.
    private func write(_ buffer: AVAudioPCMBuffer) {
        guard !failed, let converter, file != nil, buffer.frameLength > 0 else { return }
        let ratio = outFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 1024
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        let feed = SingleBuffer(buffer)
        var conversionError: NSError?
        let status = converter.convert(to: out, error: &conversionError) { _, inputStatus in
            guard let next = feed.take() else {
                inputStatus.pointee = .noDataNow
                return nil
            }
            inputStatus.pointee = .haveData
            return next
        }
        guard status != .error, out.frameLength > 0 else { return }
        do {
            try file?.write(from: out)
            frames += Double(out.frameLength)
            level = Self.level(of: out)
        } catch {
            failed = true
        }
    }

    /// RMS of the first channel as 0…1.
    static func level(of buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        let samples = data[0]
        var sum: Float = 0
        for i in 0..<n {
            let s = samples[i]
            sum += s * s
        }
        let rms = (sum / Float(n)).squareRoot()
        return AudioEngine.normalized(power: 20 * log10(max(rms, 0.000_001)))
    }

    /// Built outside the main actor, because the audio engine calls the block on its own queue.
    static func installTap(on node: AVAudioInputNode, format: AVAudioFormat, sink: CaptureSink) {
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            sink.append(buffer)
        }
    }
}

/// Gives the converter one buffer, once.
private final class SingleBuffer: @unchecked Sendable {
    private var buffer: AVAudioPCMBuffer?
    init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
    func take() -> AVAudioPCMBuffer? {
        defer { buffer = nil }
        return buffer
    }
}

/// A recording is made of one or more finished files: a new one starts after a phone call and every
/// few minutes during a long recording. File names: "<session>_<number>.m4a".
enum RecordingParts {
    static let joinPrefix = "join-"

    static func partURL(in dir: URL, session: String, number: Int) -> URL {
        dir.appendingPathComponent("\(session)_\(String(format: "%04d", number)).m4a")
    }

    /// Parts left behind when the app was closed before the recording was saved, grouped per recording.
    static func unfinished(in dir: URL) -> [[URL]] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var groups: [String: [URL]] = [:]
        for name in names.sorted() {
            let url = dir.appendingPathComponent(name)
            if name.hasPrefix(joinPrefix) {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            guard let cut = name.lastIndex(of: "_") else { continue }
            groups[String(name[..<cut]), default: []].append(url)
        }
        return groups.keys.sorted().compactMap { groups[$0] }
    }

    static func isReadable(_ url: URL) -> Bool {
        guard let f = try? AVAudioFile(forReading: url) else { return false }
        return f.length > 0
    }

    /// Moves the parts into the library as one file. If they can't be joined, each part is kept as its own file.
    static func finish(_ parts: [URL], target: URL) -> [URL] {
        let fm = FileManager.default
        let good = parts.filter { isReadable($0) }
        guard let first = good.first else { return [] }
        if good.count == 1 {
            do { try fm.moveItem(at: first, to: target) } catch { return [] }
            return [target]
        }
        let temp = first.deletingLastPathComponent().appendingPathComponent(joinPrefix + UUID().uuidString + ".m4a")
        do {
            try join(good, to: temp)
            try fm.moveItem(at: temp, to: target)
            good.forEach { try? fm.removeItem(at: $0) }
            return [target]
        } catch {
            try? fm.removeItem(at: temp)
        }
        let base = target.deletingPathExtension().lastPathComponent
        let dir = target.deletingLastPathComponent()
        var kept: [URL] = []
        for (i, part) in good.enumerated() {
            let to = dir.appendingPathComponent("\(base)-\(i + 1).m4a")
            if (try? fm.moveItem(at: part, to: to)) != nil { kept.append(to) }
        }
        return kept
    }

    /// Every part is written by `CaptureSink`, so they all share one format.
    private static func join(_ parts: [URL], to target: URL) throws {
        let out = try AVAudioFile(forWriting: target, settings: CaptureSink.fileSettings,
                                  commonFormat: .pcmFormatFloat32, interleaved: false)
        for part in parts {
            let input = try AVAudioFile(forReading: part, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 65_536) else {
                throw CaptureSink.Failure.microphone
            }
            while input.framePosition < input.length {
                try input.read(into: buffer)
                if buffer.frameLength == 0 { break }
                try out.write(from: buffer)
            }
        }
    }
}

/// Real loudness for the small waveforms. Reads short samples across the file, so long recordings are quick too.
enum WaveformReader {
    static func levels(of url: URL, count: Int = 60) -> [Float] {
        guard count > 0, let file = try? AVAudioFile(forReading: url), file.length > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048) else { return [] }
        var result: [Float] = []
        for i in 0..<count {
            let position = file.length * AVAudioFramePosition(i) / AVAudioFramePosition(count)
            file.framePosition = position
            do { try file.read(into: buffer, frameCount: 2048) } catch { result.append(0); continue }
            result.append(CaptureSink.level(of: buffer))
        }
        return result
    }
}
