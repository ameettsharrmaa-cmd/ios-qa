import Compression
import Foundation
@testable import EarPages

/// Builds small ZIP files for the tests.
enum TestZip {
    static func archive(_ files: [(name: String, text: String)], deflate: Bool = false) -> Data {
        archive(files.map { (name: $0.name, data: Data($0.text.utf8)) }, deflate: deflate)
    }

    static func archive(_ files: [(name: String, data: Data)], deflate: Bool = false) -> Data {
        var out = Data()
        var central = Data()
        for file in files {
            let name = Data(file.name.utf8)
            let packed: Data = deflate ? compress(file.data) : file.data
            let method = deflate ? 8 : 0
            let crc = Int(EPCRC32.checksum(file.data))
            let offset = out.count
            var common = Data()
            common.append(le16(20))
            common.append(le16(0x0800))
            common.append(le16(method))
            common.append(le16(0))
            common.append(le16(33))
            common.append(le32(crc))
            common.append(le32(packed.count))
            common.append(le32(file.data.count))
            common.append(le16(name.count))
            common.append(le16(0))
            out.append(le32(EPZipArchive.localSignature))
            out.append(common)
            out.append(name)
            out.append(packed)
            central.append(le32(EPZipArchive.centralSignature))
            central.append(le16(20))
            central.append(common)
            central.append(le16(0)) // comment
            central.append(le16(0)) // disk
            central.append(le16(0)) // internal attributes
            central.append(le32(0)) // external attributes
            central.append(le32(offset))
            central.append(name)
        }
        let directoryOffset = out.count
        out.append(central)
        out.append(le32(EPZipArchive.endSignature))
        out.append(le16(0))
        out.append(le16(0))
        out.append(le16(files.count))
        out.append(le16(files.count))
        out.append(le32(central.count))
        out.append(le32(directoryOffset))
        out.append(le16(0))
        return out
    }

    static func compress(_ data: Data) -> Data {
        let capacity = data.count + 256
        var output = Data(count: capacity)
        let written: Int = output.withUnsafeMutableBytes { (dst: UnsafeMutableRawBufferPointer) -> Int in
            data.withUnsafeBytes { (src: UnsafeRawBufferPointer) -> Int in
                guard let d = dst.bindMemory(to: UInt8.self).baseAddress,
                      let s = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(d, capacity, s, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        return output.prefix(written)
    }

    static func le16(_ value: Int) -> Data {
        Data([UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    static func le32(_ value: Int) -> Data {
        var out = le16(value & 0xFFFF)
        out.append(le16((value >> 16) & 0xFFFF))
        return out
    }
}
