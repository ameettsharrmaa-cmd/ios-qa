import Foundation
import CryptoKit
import CommonCrypto

/// Password-protected backup file: PBKDF2-SHA256 key + AES-GCM. Without the password the file is useless.
enum Backup {
    enum Failure: Error, Equatable { case badFile, wrongPassword, shortPassword }

    static let minPasswordLength = 8
    static let iterations = 210_000

    private struct File: Codable {
        var app = "KeyGuard"
        var version = 1
        var iterations: Int
        var salt: Data
        var sealed: Data
    }

    static func export(_ accounts: [OTPAccount], password: String) throws -> Data {
        guard password.count >= minPasswordLength else { throw Failure.shortPassword }
        var salt = Data(count: 16)
        let ok = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 16, $0.baseAddress!) }
        guard ok == errSecSuccess else { throw Failure.badFile }
        let key = try deriveKey(password, salt: salt, rounds: iterations)
        let plain = try JSONEncoder().encode(accounts)
        guard let sealed = try AES.GCM.seal(plain, using: key).combined else { throw Failure.badFile }
        return try JSONEncoder().encode(File(iterations: iterations, salt: salt, sealed: sealed))
    }

    static func restore(_ data: Data, password: String) throws -> [OTPAccount] {
        guard let file = try? JSONDecoder().decode(File.self, from: data), file.app == "KeyGuard",
              (10_000...5_000_000).contains(file.iterations) else { throw Failure.badFile }
        let key = try deriveKey(password, salt: file.salt, rounds: file.iterations)
        guard let box = try? AES.GCM.SealedBox(combined: file.sealed),
              let plain = try? AES.GCM.open(box, using: key) else { throw Failure.wrongPassword }
        guard let list = try? JSONDecoder().decode([OTPAccount].self, from: plain) else { throw Failure.badFile }
        return list
    }

    private static func deriveKey(_ password: String, salt: Data, rounds: Int) throws -> SymmetricKey {
        let pw = Array(password.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { s in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                 password, pw.count,
                                 s.bindMemory(to: UInt8.self).baseAddress, salt.count,
                                 CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds),
                                 &out, out.count)
        }
        guard status == kCCSuccess else { throw Failure.badFile }
        return SymmetricKey(data: out)
    }

    static func fileName(_ date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return "KeyGuard-Backup-\(f.string(from: date)).keyguard"
    }
}
