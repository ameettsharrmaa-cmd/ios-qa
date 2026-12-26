import Foundation

/// Launch arguments used by the tests.
/// (`-mockPlans` and `-forcePro` are accepted and do nothing: this app has no purchases.)
enum LaunchSetup {
    private static let arguments = ProcessInfo.processInfo.arguments

    static let resetData = arguments.contains("-resetData")
    static let sampleData = arguments.contains("-sampleData")
    /// The simulator has no usable microphone: a generated tone takes the place of the recording.
    static let mockRecorder = arguments.contains("-mockRecorder")
    /// A fixed sentence takes the place of speech recognition.
    static let mockSpeech = arguments.contains("-mockSpeech")
    /// Shows the "microphone access is needed" screens.
    static let denyMic = arguments.contains("-denyMic")

    static var documents: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Empties the store and the one saved preference.
    @MainActor
    static func wipe(_ folder: URL) {
        let files = FileManager.default
        for name in ["affirmations.db", "affirmations.db-journal", "affirmations.db-wal", "affirmations.db-shm", "audio"] {
            try? files.removeItem(at: folder.appendingPathComponent(name))
        }
        UserDefaults.standard.removeObject(forKey: Analytics.firstEntryFlagKey)
    }
}

/// Five invented entries for the tests and screenshots.
enum SampleData {
    @MainActor
    static func fill(_ store: EntryStore) {
        let now = store.clock()
        let day = 86_400_000
        let hour = 3_600_000
        store.saveDump(name: Format.date(now - 4 * day),
                       text: "Slept badly, a lot on my mind. The move, the budget, the call with the bank on Friday. Writing it down so it stops circling.",
                       createdAt: now - 4 * day)
        store.saveWritten(name: "Health goal",
                          text: "I move every day, I eat with care, and I rest without guilt.",
                          createdAt: now - 3 * day)
        if let tone = writeTone(seconds: 8) {
            store.saveVoice(name: "Evening calm", source: tone, durationMs: 8000, createdAt: now - 2 * day)
        }
        store.saveWritten(name: "I am becoming",
                          text: "I am calm, capable and ready for what today brings.",
                          createdAt: now - day)
        if let tone = writeTone(seconds: 12) {
            store.saveVoice(name: "Morning money affirmation", source: tone, durationMs: 12000,
                            transcript: "Money flows to me easily, and I welcome it with open hands.",
                            createdAt: now - 2 * hour)
        }
    }

    private static func writeTone(seconds: Double) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        do {
            try ToneWriter.wav(seconds: seconds).write(to: url)
            return url
        } catch {
            return nil
        }
    }
}

/// A soft sine tone as a WAV file (mono, 16 bit, 8 kHz). Only for sample entries and the mock recorder.
enum ToneWriter {
    static let sampleRate = 8000

    static func wav(seconds: Double, frequency: Double = 220) -> Data {
        let count: Int = max(1, Int(seconds * Double(sampleRate)))
        let dataSize: Int = count * 2
        var data = Data(capacity: 44 + dataSize)
        data.append(contentsOf: Array("RIFF".utf8))
        data.append(contentsOf: littleEndian32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8))
        data.append(contentsOf: littleEndian32(16))
        data.append(contentsOf: littleEndian16(1))
        data.append(contentsOf: littleEndian16(1))
        data.append(contentsOf: littleEndian32(sampleRate))
        data.append(contentsOf: littleEndian32(sampleRate * 2))
        data.append(contentsOf: littleEndian16(2))
        data.append(contentsOf: littleEndian16(16))
        data.append(contentsOf: Array("data".utf8))
        data.append(contentsOf: littleEndian32(dataSize))
        let step: Double = 2 * Double.pi * frequency / Double(sampleRate)
        var samples = [UInt8]()
        samples.reserveCapacity(dataSize)
        for index in 0..<count {
            let wave: Double = sin(Double(index) * step) * 5000
            let sample = Int16(wave)
            let bits = UInt16(bitPattern: sample)
            let low = UInt8(bits & 0xFF)
            let high = UInt8(bits >> 8)
            samples.append(low)
            samples.append(high)
        }
        data.append(contentsOf: samples)
        return data
    }

    private static func littleEndian32(_ value: Int) -> [UInt8] {
        let v = UInt32(value)
        let b0 = UInt8(v & 0xFF)
        let b1 = UInt8((v >> 8) & 0xFF)
        let b2 = UInt8((v >> 16) & 0xFF)
        let b3 = UInt8((v >> 24) & 0xFF)
        return [b0, b1, b2, b3]
    }

    private static func littleEndian16(_ value: Int) -> [UInt8] {
        let v = UInt16(value)
        let b0 = UInt8(v & 0xFF)
        let b1 = UInt8(v >> 8)
        return [b0, b1]
    }
}
