import AVFoundation
import Foundation

/// How fast a voice really talks at each AVSpeechUtterance rate. The rate scale isn't linear and differs between voices,
/// so "2×" is only honest after timing the voice. Pure, unit-tested.
struct SpeedCurve: Codable, Equatable {
    struct Point: Codable, Equatable {
        var rate: Float
        var speed: Double
    }

    /// Sorted by rate, speeds strictly rising.
    let points: [Point]
    let isMeasured: Bool

    /// The system's normal speaking rate (AVSpeechUtteranceDefaultSpeechRate).
    static let normalRate: Float = 0.5
    static let steps: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 2.5, 3]

    /// Careful guess until a voice has been timed. Stops at 2×.
    static let estimate = SpeedCurve(points: [
        Point(rate: 0.2, speed: 0.5), Point(rate: 0.36, speed: 0.75), Point(rate: 0.5, speed: 1),
        Point(rate: 0.54, speed: 1.25), Point(rate: 0.58, speed: 1.5), Point(rate: 0.66, speed: 2)
    ], isMeasured: false)

    private init(points: [Point], isMeasured: Bool) {
        self.points = points
        self.isMeasured = isMeasured
    }

    /// `durations` are seconds the same text took at each rate; must include `normalRate`.
    init?(durations: [Float: Double]) {
        guard let base = durations[Self.normalRate], base > 0.2 else { return nil }
        var list: [Point] = []
        for (rate, seconds) in durations.sorted(by: { $0.key < $1.key }) where seconds > 0 {
            let speed = base / seconds
            // Some voices stop getting faster near the end of the scale.
            if let last = list.last, speed <= last.speed + 0.01 { continue }
            list.append(Point(rate: rate, speed: speed))
        }
        guard list.count >= 3, list.contains(where: { $0.rate == Self.normalRate }) else { return nil }
        self.init(points: list, isMeasured: true)
    }

    var slowest: Double { points.first?.speed ?? 1 }
    var fastest: Double { points.last?.speed ?? 1 }

    /// The speeds this voice can really do.
    var available: [Double] {
        Self.steps.filter { $0 >= slowest * 0.96 && $0 <= fastest * 1.04 }
    }

    /// The closest speed the voice can do.
    func nearest(_ speed: Double) -> Double {
        available.min { a, b in abs(a - speed) < abs(b - speed) } ?? 1
    }

    func rate(for speed: Double) -> Float {
        guard let first = points.first, let last = points.last else { return Self.normalRate }
        if speed <= first.speed { return first.rate }
        if speed >= last.speed { return last.rate }
        for i in 1..<points.count where speed <= points[i].speed {
            let a = points[i - 1]
            let b = points[i]
            let t = Float((speed - a.speed) / (b.speed - a.speed))
            return a.rate + (b.rate - a.rate) * t
        }
        return last.rate
    }

    static func label(_ speed: Double) -> String { String(format: "%g×", speed) }
}

/// Times a voice by rendering a short text silently at several rates. Results are kept per voice.
@MainActor
final class SpeedMeter: ObservableObject {
    @Published private(set) var curves: [String: SpeedCurve] = [:]

    private static let storeKey = "speed.curves"
    /// Every voice can read numbers, whatever its language.
    private static let sampleText = "21 34 56 78 43 65 87 92 14 26 38 47"
    private static let rates: [Float] = [0.5, 0.1, 0.2, 0.3, 0.4, 0.55, 0.6, 0.65, 0.7, 0.8, 0.9, 1.0]
    private var busy = false
    private var failed: Set<String> = []

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storeKey),
           let saved = try? JSONDecoder().decode([String: SpeedCurve].self, from: data) {
            curves = saved
        }
    }

    func curve(for voice: AVSpeechSynthesisVoice?) -> SpeedCurve {
        voice.flatMap { curves[$0.identifier] } ?? .estimate
    }

    /// Call only while nothing is being read aloud.
    func measureIfNeeded(_ voice: AVSpeechSynthesisVoice?) async {
        guard let voice, !busy, curves[voice.identifier] == nil,
              !failed.contains(voice.identifier) else { return }
        busy = true
        defer { busy = false }
        var durations: [Float: Double] = [:]
        for rate in Self.rates {
            guard !Task.isCancelled else { return }
            guard let seconds = await SpeechTimer.duration(of: Self.sampleText, voice: voice, rate: rate) else {
                failed.insert(voice.identifier) // keep the estimate until the next launch
                return
            }
            durations[rate] = seconds
        }
        guard let curve = SpeedCurve(durations: durations) else {
            failed.insert(voice.identifier)
            return
        }
        curves[voice.identifier] = curve
        if let data = try? JSONEncoder().encode(curves) { UserDefaults.standard.set(data, forKey: Self.storeKey) }
    }
}

/// Renders speech to memory (nothing is heard) and adds up its length.
private final class SpeechTimer: @unchecked Sendable {
    private let lock = NSLock()
    private let synthesizer = AVSpeechSynthesizer()
    private var seconds = 0.0
    private var continuation: CheckedContinuation<Double?, Never>?

    static func duration(of text: String, voice: AVSpeechSynthesisVoice, rate: Float) async -> Double? {
        let timer = SpeechTimer()
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = voice
        utterance.rate = rate
        return await withCheckedContinuation { continuation in
            timer.run(utterance, continuation)
        }
    }

    private func run(_ utterance: AVSpeechUtterance, _ continuation: CheckedContinuation<Double?, Never>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
        synthesizer.write(utterance) { buffer in self.add(buffer) }
        // Some voices never report the end; don't wait forever.
        DispatchQueue.global().asyncAfter(deadline: .now() + 8) { self.finish(nil) }
    }

    private func add(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer, pcm.frameLength > 0 else {
            lock.lock()
            let total = seconds
            lock.unlock()
            if total > 0 { finish(total) } // an empty buffer marks the end
            return
        }
        let length = Double(pcm.frameLength) / max(pcm.format.sampleRate, 1)
        lock.lock()
        seconds += length
        lock.unlock()
    }

    private func finish(_ value: Double?) {
        lock.lock()
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}
