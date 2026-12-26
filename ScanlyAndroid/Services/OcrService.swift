import UIKit
import Vision

enum OcrError: LocalizedError {
    case notAPicture

    var errorDescription: String? { "Text recognition failed" }
}

/// On-device OCR with Vision.
enum OcrService {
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
