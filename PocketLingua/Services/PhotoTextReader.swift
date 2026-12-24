import UIKit
import Vision

enum PhotoTextFailure: LocalizedError {
    case unreadable, noText, languageNotReadable(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: return "Couldn't open that photo."
        case .noText: return "No text found. Try a closer, sharper photo."
        case .languageNotReadable(let name): return "iOS can't read \(name) text in photos yet."
        }
    }
}

/// On-device text recognition.
enum PhotoTextReader {
    /// Lines from top to bottom. `languageID == nil` lets Vision detect the language.
    static func lines(in image: UIImage, languageID: String?) async throws -> [String] {
        guard let cgImage = image.cgImage else { throw PhotoTextFailure.unreadable }
        let orientation = cgOrientation(image.imageOrientation)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<[String], Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.usesLanguageCorrection = true
                    if let languageID {
                        let readable = try request.supportedRecognitionLanguages()
                        guard let code = LanguageMatch.best(languageID, in: readable) else {
                            throw PhotoTextFailure.languageNotReadable(LanguageNames.name(languageID))
                        }
                        request.recognitionLanguages = [code]
                    } else {
                        request.automaticallyDetectsLanguage = true
                    }
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                    try handler.perform([request])
                    let observations = request.results ?? []
                    let lines = usefulLines(observations.compactMap { $0.topCandidates(1).first?.string })
                    if lines.isEmpty { throw PhotoTextFailure.noText }
                    continuation.resume(returning: lines)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// Drops lines with nothing to translate, such as prices and page numbers.
    static func usefulLines(_ lines: [String]) -> [String] {
        lines.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { line in line.unicodeScalars.contains { CharacterSet.letters.contains($0) } }
    }

    private static func cgOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    /// A drawn shop sign for UI tests; the simulator has no camera.
    @MainActor static func sampleSign() -> UIImage {
        let size = CGSize(width: 900, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(red: 0.12, green: 0.25, blue: 0.55, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 84), .foregroundColor: UIColor.white,
            ]
            for (index, line) in ["FRESH BREAD", "OPEN DAILY", "CLOSED SUNDAY"].enumerated() {
                let y = 90 + CGFloat(index) * 150
                (line as NSString).draw(at: CGPoint(x: 90, y: y), withAttributes: attributes)
            }
        }
    }
}
