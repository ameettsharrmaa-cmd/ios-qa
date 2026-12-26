import Foundation
import CryptoKit

enum OTPAlgorithm: String, Codable, CaseIterable, Identifiable {
    case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512"
    var id: String { rawValue }
}

/// One two-factor account. `secret` is the raw key bytes (decoded from Base32).
struct OTPAccount: Codable, Identifiable, Equatable {
    var id = UUID()
    var issuer: String
    var label: String
    var secret: Data
    var digits: Int = 6
    var period: Int = 30
    var algorithm: OTPAlgorithm = .sha1
    var createdAt = Date()
    var favorite = false

    var title: String { issuer.isEmpty ? label : issuer }
    var subtitle: String { issuer.isEmpty ? "" : label }

    func code(at date: Date) -> String {
        TOTP.code(secret: secret, time: date, digits: digits, period: period, algorithm: algorithm)
    }

    /// Seconds until the current code changes.
    func secondsLeft(at date: Date) -> Int {
        let t = Int(date.timeIntervalSince1970.rounded(.down))
        return period - (t % period)
    }
}

extension OTPAccount {
    private enum CodingKeys: String, CodingKey {
        case id, issuer, label, secret, digits, period, algorithm, createdAt, favorite
    }

    /// Accounts and backups saved before favorites existed have no `favorite` key.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        issuer = try c.decode(String.self, forKey: .issuer)
        label = try c.decode(String.self, forKey: .label)
        secret = try c.decode(Data.self, forKey: .secret)
        digits = try c.decode(Int.self, forKey: .digits)
        period = try c.decode(Int.self, forKey: .period)
        algorithm = try c.decode(OTPAlgorithm.self, forKey: .algorithm)
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        favorite = try c.decodeIfPresent(Bool.self, forKey: .favorite) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(issuer, forKey: .issuer)
        try c.encode(label, forKey: .label)
        try c.encode(secret, forKey: .secret)
        try c.encode(digits, forKey: .digits)
        try c.encode(period, forKey: .period)
        try c.encode(algorithm, forKey: .algorithm)
        try c.encode(createdAt, forKey: .createdAt)
        try c.encode(favorite, forKey: .favorite)
    }
}

enum TOTP {
    /// RFC 6238 time-based one-time password.
    static func code(secret: Data, time: Date, digits: Int, period: Int, algorithm: OTPAlgorithm) -> String {
        let counter = UInt64(max(0, time.timeIntervalSince1970) / Double(max(1, period)))
        return hotp(secret: secret, counter: counter, digits: digits, algorithm: algorithm)
    }

    /// RFC 4226 HMAC-based one-time password.
    static func hotp(secret: Data, counter: UInt64, digits: Int, algorithm: OTPAlgorithm) -> String {
        var big = counter.bigEndian
        let message = Data(bytes: &big, count: 8)
        let key = SymmetricKey(data: secret)
        let mac: [UInt8]
        switch algorithm {
        case .sha1: mac = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: mac = Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: mac = Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let value = (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        var mod: UInt32 = 1
        for _ in 0..<digits { mod *= 10 }
        let s = String(value % mod)
        return String(repeating: "0", count: max(0, digits - s.count)) + s
    }

    /// "123456" -> "123 456", "12345678" -> "1234 5678".
    static func grouped(_ code: String) -> String {
        guard code.count >= 6 else { return code }
        let mid = code.index(code.startIndex, offsetBy: code.count / 2)
        return String(code[..<mid]) + " " + String(code[mid...])
    }
}

enum Base32 {
    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    /// Decodes a setup key. Ignores spaces, dashes, padding and case. Returns nil on bad characters.
    static func decode(_ string: String) -> Data? {
        let cleaned = string.uppercased().filter { !" -=\n\t".contains($0) }
        guard !cleaned.isEmpty else { return nil }
        var bits = 0, value = 0
        var out = Data()
        for ch in cleaned {
            guard let idx = alphabet.firstIndex(of: ch) else { return nil }
            value = (value << 5) | idx
            bits += 5
            if bits >= 8 {
                out.append(UInt8((value >> (bits - 8)) & 0xff))
                bits -= 8
            }
        }
        return out
    }

    static func encode(_ data: Data) -> String {
        var out = "", bits = 0, value = 0
        for byte in data {
            value = (value << 8) | Int(byte)
            bits += 8
            while bits >= 5 {
                out.append(alphabet[(value >> (bits - 5)) & 31])
                bits -= 5
            }
        }
        if bits > 0 { out.append(alphabet[(value << (5 - bits)) & 31]) }
        return out
    }
}

enum OTPAuthURI {
    enum Failure: Error, Equatable {
        case notOTPAuth, notTOTP, missingSecret, badSecret, unsupported
    }

    /// Parses otpauth://totp/Issuer:account?secret=...&issuer=...&digits=...&period=...&algorithm=...
    static func parse(_ string: String) -> Result<OTPAccount, Failure> {
        guard let comps = URLComponents(string: string.trimmingCharacters(in: .whitespacesAndNewlines)),
              comps.scheme?.lowercased() == "otpauth" else { return .failure(.notOTPAuth) }
        guard comps.host?.lowercased() == "totp" else { return .failure(.notTOTP) }
        let q = Dictionary((comps.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") },
                           uniquingKeysWith: { a, _ in a })
        guard let secretText = q["secret"], !secretText.isEmpty else { return .failure(.missingSecret) }
        guard let secret = Base32.decode(secretText), !secret.isEmpty else { return .failure(.badSecret) }

        var path = comps.path
        if path.hasPrefix("/") { path.removeFirst() }
        var issuer = q["issuer"] ?? ""
        var label = path
        if let colon = path.firstIndex(of: ":") {
            let prefix = String(path[..<colon]).trimmingCharacters(in: .whitespaces)
            label = String(path[path.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            if issuer.isEmpty { issuer = prefix }
        }

        var account = OTPAccount(issuer: issuer, label: label, secret: secret)
        // A setting we can't follow must not be ignored: the codes would be wrong.
        if let text = q["digits"], !text.isEmpty {
            guard let d = Int(text), (6...8).contains(d) else { return .failure(.unsupported) }
            account.digits = d
        }
        if let text = q["period"], !text.isEmpty {
            guard let p = Int(text), (5...300).contains(p) else { return .failure(.unsupported) }
            account.period = p
        }
        if let text = q["algorithm"], !text.isEmpty {
            let name = text.uppercased().replacingOccurrences(of: "HMAC", with: "").replacingOccurrences(of: "-", with: "")
            guard let a = OTPAlgorithm(rawValue: name) else { return .failure(.unsupported) }
            account.algorithm = a
        }
        return .success(account)
    }

    static func make(_ a: OTPAccount) -> String {
        var c = URLComponents()
        c.scheme = "otpauth"
        c.host = "totp"
        c.path = "/" + (a.issuer.isEmpty ? a.label : "\(a.issuer):\(a.label)")
        c.queryItems = [
            URLQueryItem(name: "secret", value: Base32.encode(a.secret)),
            URLQueryItem(name: "issuer", value: a.issuer),
            URLQueryItem(name: "digits", value: String(a.digits)),
            URLQueryItem(name: "period", value: String(a.period)),
            URLQueryItem(name: "algorithm", value: a.algorithm.rawValue),
        ]
        return c.string ?? ""
    }
}

/// The clock the code list uses. UI tests freeze it so screenshots and codes are predictable.
enum AppClock {
    static let frozen: Date? = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-frozenClock") {
            return Date(timeIntervalSince1970: 1_797_000_010) // codes have 20s left
        }
        #endif
        return nil
    }()
    static func now(_ live: Date) -> Date { frozen ?? live }
    static var tick: TimeInterval { frozen == nil ? 1 : 3600 }
}
