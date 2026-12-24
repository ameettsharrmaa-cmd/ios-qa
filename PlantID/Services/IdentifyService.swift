import Foundation
import UIKit

enum IdentifyError: LocalizedError, Equatable {
    case noImages
    case notAPlant
    case rateLimited
    case unauthorized
    case server(Int)
    case offline
    case unreachable
    case badResponse

    var errorDescription: String? {
        switch self {
        case .noImages: return "Add at least one photo first."
        case .notAPlant: return "No plant was recognised. Try a closer, sharper photo of a leaf or flower."
        case .rateLimited: return "The identification service is busy. Please try again later."
        case .unauthorized: return "This version of Plant ID can't reach the identification service. Please update the app."
        case .server(let code): return "The identification service had a problem (error \(code)). Please try again."
        case .offline: return "You appear to be offline. Connect to the internet and try again."
        case .unreachable: return "The identification service didn't answer. Check your internet connection and try again."
        case .badResponse: return "The identification service sent an unexpected answer. Please try again."
        }
    }

    /// Maps an HTTP status from the proxy to an error (nil for success).
    static func from(status: Int) -> IdentifyError? {
        switch status {
        case 200..<300: return nil
        case 401, 403: return .unauthorized
        case 404: return .notAPlant
        case 429: return .rateLimited
        default: return .server(status)
        }
    }
}

/// Anything that can turn photos into ranked species matches.
protocol PlantIdentifying {
    func identify(images: [Data], organ: PlantOrgan) async throws -> [PlantMatch]
}

enum Identifier {
    /// The mock is used for UI tests and simulator QA (`-mockAPI`); CI has no server.
    static func make() -> PlantIdentifying {
        LaunchArgs.mockAPI ? MockIdentifier() : RemoteIdentifier()
    }
}

/// Talks to our own proxy (server/), which holds the Pl@ntNet API key.
struct RemoteIdentifier: PlantIdentifying {
    var baseURL: URL = Config.apiBaseURL
    var token: String = Config.appToken
    var session: URLSession = RemoteIdentifier.limited

    /// Gives up after a minute in all, also when the answer trickles in slowly.
    static let limited: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForResource = 60
        return URLSession(configuration: configuration)
    }()

    func makeRequest(images: [Data], organ: PlantOrgan) -> URLRequest {
        var form = MultipartForm()
        for (i, data) in images.enumerated() {
            form.addFile(name: "images", filename: "plant\(i + 1).jpg", mimeType: "image/jpeg", data: data)
        }
        form.addField(name: "organ", value: organ.rawValue)

        var request = URLRequest(url: baseURL.appendingPathComponent("v1").appendingPathComponent("identify"))
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
        request.setValue(token, forHTTPHeaderField: "X-App-Token")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = form.finished
        return request
    }

    func identify(images: [Data], organ: PlantOrgan) async throws -> [PlantMatch] {
        guard !images.isEmpty else { throw IdentifyError.noImages }
        let request = makeRequest(images: Array(images.prefix(3)), organ: organ)
        let result: (Data, URLResponse)
        do {
            result = try await session.data(for: request)
        } catch let error as URLError {
            switch error.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                throw IdentifyError.offline
            case .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                throw IdentifyError.unreachable
            case .cancelled:
                throw CancellationError()
            default:
                throw IdentifyError.server(error.errorCode)
            }
        }
        let (data, response) = result
        guard let http = response as? HTTPURLResponse else { throw IdentifyError.badResponse }
        if let failure = IdentifyError.from(status: http.statusCode) { throw failure }
        guard let list = try? PlantMatch.decodeList(data) else { throw IdentifyError.badResponse }
        guard !list.isEmpty else { throw IdentifyError.notAPlant }
        return list
    }
}

/// Returns the bundled sample results after a short pause.
struct MockIdentifier: PlantIdentifying {
    func identify(images: [Data], organ: PlantOrgan) async throws -> [PlantMatch] {
        guard !images.isEmpty else { throw IdentifyError.noImages }
        try? await Task.sleep(nanoseconds: 700_000_000)
        return Self.sampleResults()
    }

    static func sampleResults(bundle: Bundle = .main) -> [PlantMatch] {
        guard let url = bundle.url(forResource: "sample_results", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let list = try? PlantMatch.decodeList(data) else { return [] }
        return list
    }
}

/// Builds a multipart/form-data body.
struct MultipartForm {
    let boundary: String
    private(set) var body = Data()

    init(boundary: String = "PlantID-\(UUID().uuidString)") {
        self.boundary = boundary
    }

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func addField(name: String, value: String) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n")
        append("\(value)\r\n")
    }

    mutating func addFile(name: String, filename: String, mimeType: String, data: Data) {
        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"\(name)\"; filename=\"\(filename)\"\r\n")
        append("Content-Type: \(mimeType)\r\n\r\n")
        body.append(data)
        append("\r\n")
    }

    /// The finished body, with the closing boundary.
    var finished: Data {
        var copy = body
        copy.append(Data("--\(boundary)--\r\n".utf8))
        return copy
    }

    private mutating func append(_ s: String) { body.append(Data(s.utf8)) }
}

/// Image preparation before upload: crop and downscale so uploads stay small.
enum ImagePrep {
    /// Largest side in pixels. Pl@ntNet resizes to 1280 on the short side anyway.
    static let maxSide: CGFloat = 1600

    static func scaledSize(for size: CGSize, maxSide: CGFloat = ImagePrep.maxSide) -> CGSize {
        let longest = max(size.width, size.height)
        guard longest > maxSide, longest > 0 else { return size }
        let factor = maxSide / longest
        return CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
    }

    /// Square crop around the centre (helps the service focus on the plant).
    static func centerSquareRect(for size: CGSize) -> CGRect {
        let side = min(size.width, size.height)
        return CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
    }

    static func cropCenterSquare(_ image: UIImage) -> UIImage {
        let rect = centerSquareRect(for: image.size)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: rect.size, format: format).image { _ in
            image.draw(at: CGPoint(x: -rect.minX, y: -rect.minY))
        }
    }

    static func jpegForUpload(_ image: UIImage) -> Data? {
        let pixelSize = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let target = scaledSize(for: pixelSize)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let resized = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.85)
    }
}
