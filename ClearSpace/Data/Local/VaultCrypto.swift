import Foundation
import CryptoKit

/// Encrypts files piece by piece, so a long video never has to fit in memory.
///
/// Format: 8 bytes magic, 16 random bytes, then sealed pieces of 1 MB (the last one can be shorter).
/// Every piece is tied to its file, its position and "is this the last one", so a cut or
/// mixed-up file is noticed. Files without the magic are from the first version: one sealed block.
enum VaultCrypto {
    static let magic = Data("CSVAULT2".utf8)
    static let pieceSize = 1 << 20
    private static let idSize = 16
    /// AES-GCM adds a 12-byte nonce and a 16-byte tag to each piece.
    private static let overhead = 28

    enum Failure: Error { case damaged }

    static func encrypt(_ source: URL, to target: URL, key: SymmetricKey, pieceSize: Int = VaultCrypto.pieceSize) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }

        let header = magic + SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) }
        try output.write(contentsOf: header)
        var piece = try input.read(upToCount: pieceSize) ?? Data()
        var index: UInt64 = 0
        var done = false
        while !done {
            try autoreleasepool {
                let next = try input.read(upToCount: pieceSize) ?? Data()
                guard let sealed = try AES.GCM.seal(piece, using: key,
                                                      authenticating: context(header, index, isLast: next.isEmpty)).combined else { throw Failure.damaged }
                try output.write(contentsOf: sealed)
                done = next.isEmpty
                piece = next
                index += 1
            }
        }
        try output.synchronize()
    }

    /// Opens files of both formats. With no target it only checks that the file can be opened.
    static func decrypt(_ source: URL, to target: URL?, key: SymmetricKey, pieceSize: Int = VaultCrypto.pieceSize) throws {
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        let output = try target.map { try FileHandle(forWritingTo: $0) }
        defer { try? output?.close() }

        let headerSize = magic.count + idSize
        let header = try input.read(upToCount: headerSize) ?? Data()
        guard header.count == headerSize, header.prefix(magic.count) == magic else {
            let whole = try AES.GCM.SealedBox(combined: Data(contentsOf: source, options: .mappedIfSafe))
            try output?.write(contentsOf: AES.GCM.open(whole, using: key))
            return
        }
        var piece = try input.read(upToCount: pieceSize + overhead) ?? Data()
        var index: UInt64 = 0
        var done = false
        while !done {
            try autoreleasepool {
                let next = try input.read(upToCount: pieceSize + overhead) ?? Data()
                let box = try AES.GCM.SealedBox(combined: piece)
                let plain = try AES.GCM.open(box, using: key, authenticating: context(header, index, isLast: next.isEmpty))
                try output?.write(contentsOf: plain)
                done = next.isEmpty
                piece = next
                index += 1
            }
        }
    }

    private static func context(_ header: Data, _ index: UInt64, isLast: Bool) -> Data {
        header + withUnsafeBytes(of: index.bigEndian) { Data($0) } + Data([isLast ? 1 : 0])
    }
}
