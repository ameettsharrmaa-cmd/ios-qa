import UIKit
import Vision

/// Reads QR codes from a picked image (works on any iPhone and the simulator).
enum QRReader {
    static func strings(in image: UIImage) async -> [String] {
        guard let cg = image.cgImage else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.qr]
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
            try? handler.perform([request])
            return (request.results ?? []).compactMap { $0.payloadStringValue }
        }.value
    }
}
