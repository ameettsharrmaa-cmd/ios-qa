import Foundation

// The request and answer shapes of `BackendApiService.kt`.

struct RegisterRequest: Codable, Equatable {
    let email: String
    let password: String
    let username: String
}

struct LoginRequest: Codable, Equatable {
    let email: String
    let password: String
}

struct AuthResponse: Codable, Equatable {
    let token: String
    let userId: String
    let email: String
    var username: String? = nil
}

struct DocumentDto: Codable, Equatable {
    let id: String
    let fileName: String
    let fileType: String
    let fileSize: Int64
    let createdAt: String
    let updatedAt: String
    var isStarred: Bool? = false
}

struct ConversionRequest: Codable, Equatable {
    let documentId: String
    let targetFormat: String
}

struct ConversionResponse: Codable, Equatable {
    let jobId: String
    let status: String
    let resultPath: String?
}

/// What came back: the HTTP status and, for a 2xx answer that could be read, the body.
struct BackendResult<Body> {
    let code: Int
    let body: Body?

    var isSuccessful: Bool { code >= 200 && code < 300 }
}

/// Sends one request and returns the bytes and the HTTP status. The tests put `MockBackend` here.
protocol BackendTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int)
}

struct URLSessionTransport: BackendTransport {
    func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        return (data, code)
    }
}

/// The client of the app's backend: the same base URL and paths as the Android Retrofit interface.
struct BackendAPI {
    var baseURL: String = BackendConfig.baseURL
    var transport: BackendTransport = URLSessionTransport()

    /// The client of the running app: the real server, or the built-in answers with `-mockServer`.
    static func live() -> BackendAPI {
        if LaunchSetup.mockServer { return BackendAPI(transport: MockBackend()) }
        return BackendAPI()
    }

    // MARK: Calls

    func register(_ body: RegisterRequest) async throws -> BackendResult<AuthResponse> {
        try await sendJSON("auth/register", method: "POST", token: nil, body: try JSONEncoder().encode(body))
    }

    func login(_ body: LoginRequest) async throws -> BackendResult<AuthResponse> {
        try await sendJSON("auth/login", method: "POST", token: nil, body: try JSONEncoder().encode(body))
    }

    func getDocuments(token: String) async throws -> BackendResult<[DocumentDto]> {
        try await sendJSON("documents", method: "GET", token: token, body: nil)
    }

    func getDocument(token: String, id: String) async throws -> BackendResult<DocumentDto> {
        try await sendJSON("documents/\(id)", method: "GET", token: token, body: nil)
    }

    func uploadDocument(token: String, fileName: String, data: Data) async throws -> BackendResult<DocumentDto> {
        let boundary = "Boundary-\(UUID().uuidString)"
        var request = makeRequest("documents/upload", method: "POST", token: token)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = BackendAPI.multipartBody(boundary: boundary, fileName: fileName, data: data)
        request.timeoutInterval = 60
        return try await decode(request)
    }

    func downloadDocument(token: String, id: String) async throws -> BackendResult<Data> {
        let request = makeRequest("documents/\(id)/download", method: "GET", token: token)
        let (data, code) = try await transport.send(request)
        return BackendResult(code: code, body: code >= 200 && code < 300 ? data : nil)
    }

    func deleteDocument(token: String, id: String) async throws -> BackendResult<Data> {
        let request = makeRequest("documents/\(id)", method: "DELETE", token: token)
        let (data, code) = try await transport.send(request)
        return BackendResult(code: code, body: code >= 200 && code < 300 ? data : nil)
    }

    func searchDocuments(token: String, query: String) async throws -> BackendResult<[DocumentDto]> {
        let escaped = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? query
        return try await sendJSON("documents/search?q=\(escaped)", method: "GET", token: token, body: nil)
    }

    func convertDocument(token: String, body: ConversionRequest) async throws -> BackendResult<ConversionResponse> {
        try await sendJSON("conversion/convert", method: "POST", token: token, body: try JSONEncoder().encode(body))
    }

    // MARK: Plumbing

    func makeRequest(_ path: String, method: String, token: String?) -> URLRequest {
        // The base URL is a constant of the app, so this cannot fail.
        let url = URL(string: baseURL + path) ?? URL(fileURLWithPath: "/")
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = BackendConfig.timeout
        if let token { request.setValue(token, forHTTPHeaderField: "Authorization") }
        return request
    }

    private func sendJSON<Body: Decodable>(_ path: String, method: String, token: String?, body: Data?) async throws -> BackendResult<Body> {
        var request = makeRequest(path, method: method, token: token)
        if let body {
            request.httpBody = body
            request.setValue("application/json; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }
        return try await decode(request)
    }

    private func decode<Body: Decodable>(_ request: URLRequest) async throws -> BackendResult<Body> {
        let (data, code) = try await transport.send(request)
        guard code >= 200 && code < 300 else { return BackendResult(code: code, body: nil) }
        return BackendResult(code: code, body: try? JSONDecoder().decode(Body.self, from: data))
    }

    static func multipartBody(boundary: String, fileName: String, data: Data) -> Data {
        var body = Data()
        let safeName = fileName.replacingOccurrences(of: "\"", with: "%22")
        let head = "--\(boundary)\r\n"
            + "Content-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\n"
            + "Content-Type: application/octet-stream\r\n\r\n"
        body.append(Data(head.utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}

/// Answers the backend calls inside the app, for the tests (`-mockServer`). No network is used.
/// - `auth/login`: any email works, except `wrong@example.com` (401).
/// - `auth/register`: any email works, except `taken@example.com` (400).
/// - `documents`: three invented documents. `documents/upload`: accepted.
struct MockBackend: BackendTransport {
    static let token = "mock-token"

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        try? await Task.sleep(nanoseconds: 300_000_000)
        let path = request.url?.path ?? ""
        let method = request.httpMethod ?? "GET"
        if path.hasSuffix("/auth/login") {
            let body = try? JSONDecoder().decode(LoginRequest.self, from: request.httpBody ?? Data())
            let email = body?.email ?? ""
            if email == "wrong@example.com" { return (Data(), 401) }
            return (try auth(email: email, username: nil), 200)
        }
        if path.hasSuffix("/auth/register") {
            let body = try? JSONDecoder().decode(RegisterRequest.self, from: request.httpBody ?? Data())
            let email = body?.email ?? ""
            if email == "taken@example.com" { return (Data(), 400) }
            return (try auth(email: email, username: body?.username), 200)
        }
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer " + MockBackend.token else {
            return (Data(), 403)
        }
        if path.hasSuffix("/documents/upload") {
            let uploaded = DocumentDto(id: "d-upload", fileName: "upload", fileType: "UNKNOWN", fileSize: Int64(request.httpBody?.count ?? 0),
                                       createdAt: "2026-01-05T09:00:00", updatedAt: "2026-01-05T09:00:00", isStarred: false)
            return (try JSONEncoder().encode(uploaded), 200)
        }
        if path.hasSuffix("/documents") && method == "GET" {
            return (try JSONEncoder().encode(MockBackend.documents), 200)
        }
        return (Data(), 404)
    }

    private func auth(email: String, username: String?) throws -> Data {
        try JSONEncoder().encode(AuthResponse(token: MockBackend.token, userId: "user-1", email: email, username: username))
    }

    static let documents: [DocumentDto] = [
        DocumentDto(id: "d-1", fileName: "Meeting notes.docx", fileType: "DOCX", fileSize: 18_432,
                    createdAt: "2026-01-02T10:00:00", updatedAt: "2026-01-03T08:30:00", isStarred: false),
        DocumentDto(id: "d-2", fileName: "Budget.xlsx", fileType: "XLSX", fileSize: 10_240,
                    createdAt: "2026-01-02T11:00:00", updatedAt: "2026-01-02T11:00:00", isStarred: true),
        DocumentDto(id: "d-3", fileName: "Guide.pdf", fileType: "PDF", fileSize: 52_000,
                    createdAt: "2026-01-04T16:45:00", updatedAt: "2026-01-04T16:45:00", isStarred: false),
    ]
}
