import UIKit
import Vision

enum OcrError: LocalizedError {
    case notAPicture

    var errorDescription: String? { "Text recognition failed" }
}

/// One recognised line and where it is: `box` is in fractions of the picture, origin bottom left.
struct OcrLine {
    let text: String
    let box: CGRect
}

/// On-device OCR with Vision.
enum OcrService {
    /// The lines of a picture with their places. Runs on the calling thread; empty when nothing is found.
    /// `timeout`: reading is given up after this many seconds and nothing is returned, so a save never hangs.
    static func lines(_ cgImage: CGImage, timeout: TimeInterval = 12) -> [OcrLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let box = LineBox()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            var found: [OcrLine] = []
            if (try? VNImageRequestHandler(cgImage: cgImage).perform([request])) != nil {
                for observation in request.results ?? [] {
                    guard let best = observation.topCandidates(1).first else { continue }
                    found.append(OcrLine(text: best.string, box: observation.boundingBox))
                }
            }
            box.set(found)
            done.signal()
        }
        if done.wait(timeout: .now() + timeout) == .timedOut {
            request.cancel()
            return []
        }
        return box.get()
    }

    /// Carries the lines from the reading thread to the caller.
    private final class LineBox: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [OcrLine] = []
        func set(_ value: [OcrLine]) {
            lock.lock()
            lines = value
            lock.unlock()
        }
        func get() -> [OcrLine] {
            lock.lock()
            defer { lock.unlock() }
            return lines
        }
    }

    static func recognize(_ cgImage: CGImage) async throws -> String {
        try await Task.detached(priority: .userInitiated) { () throws -> String in
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
            let lines: [String] = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            return lines.joined(separator: "\n")
        }.value
    }

    static func recognize(_ image: UIImage) async throws -> String {
        guard let cg = ImageFilters.upright(image).cgImage else { throw OcrError.notAPicture }
        return try await recognize(cg)
    }

    static func recognize(data: Data) async throws -> String {
        guard let image = UIImage(data: data) else { throw OcrError.notAPicture }
        return try await recognize(image)
    }
}
