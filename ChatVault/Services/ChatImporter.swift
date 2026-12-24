import Foundation

enum CVImportError: LocalizedError, Equatable {
    case unreadable
    case noChatText
    case noMessages

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This file couldn't be read."
        case .noChatText: return "No exported chat text was found in this file."
        case .noMessages: return "No messages were found. Make sure this is an exported chat."
        }
    }
}

/// Turns an exported .zip or .txt into a chat folder: meta.json, messages.json and media/.
/// Runs off the main thread; everything stays on the device.
enum ChatImporter {

    static func decodeText(_ data: Data) -> String? {
        if data.count >= 2 {
            let b0 = data[data.startIndex]
            let b1 = data[data.startIndex + 1]
            if (b0 == 0xFF && b1 == 0xFE) || (b0 == 0xFE && b1 == 0xFF) {
                return String(data: data, encoding: .utf16)
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        return String(data: data, encoding: .isoLatin1)
    }

    /// File names are flattened to their last path component, so an archive can't write outside media/.
    static func safeFileName(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        let cleaned = ChatParser.removeMarks(last)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:")).joined(separator: "-")
            .trimmingCharacters(in: .whitespaces)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." { return "file" }
        return cleaned
    }

    /// Picks the chat text inside an archive: `_chat.txt`, else the largest .txt file that has messages in it
    /// (someone can have sent a longer text file in the chat).
    static func chatTextEntry(in archive: CVZipArchive) -> CVZipEntry? {
        let files = archive.entries.filter { !$0.isDirectory && !$0.name.hasPrefix("__MACOSX") }
        if let exact = files.first(where: { $0.fileName == "_chat.txt" }) { return exact }
        var texts = files.filter { $0.fileName.lowercased().hasSuffix(".txt") }
        if texts.count > 1 {
            let chats = texts.filter { entry in
                guard let data = try? archive.extract(entry), let text = decodeText(data) else { return false }
                return text.prefix(20_000).split(whereSeparator: \.isNewline).contains { ChatParser.header(in: String($0)) != nil }
            }
            if !chats.isEmpty { texts = chats }
        }
        return texts.max(by: { $0.uncompressedSize < $1.uncompressedSize })
    }

    static func importFile(at url: URL, chatsRoot: URL, id: UUID = UUID(),
                           titleOverride: String? = nil, meOverride: String? = nil) throws -> CVChatMeta {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url, options: [.alwaysMapped]) else { throw CVImportError.unreadable }

        let fm = FileManager.default
        let folder = chatsRoot.appendingPathComponent(id.uuidString, isDirectory: true)
        let mediaDir = folder.appendingPathComponent("media", isDirectory: true)
        try fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        do {
            let text: String
            var mediaNames = Set<String>()
            var failedFiles = 0
            if CVZipArchive.looksLikeZip(data) {
                let archive = try CVZipArchive(data: data)
                guard let entry = chatTextEntry(in: archive) else { throw CVImportError.noChatText }
                guard let decoded = decodeText(try archive.extract(entry)) else { throw CVImportError.unreadable }
                text = decoded
                for e in archive.entries where !e.isDirectory && e != entry && !e.name.hasPrefix("__MACOSX") {
                    let name = safeFileName(e.name)
                    if name.hasPrefix(".") { continue }
                    // One pool per entry: copies cut from the mapped archive are autoreleased, so without it
                    // every photo/video of the export stayed in memory until the whole import finished.
                    let written: Bool = autoreleasepool {
                        guard let bytes = try? archive.extract(e) else { return false }
                        let target = mediaDir.appendingPathComponent(name)
                        return (try? bytes.write(to: target, options: [.atomic, .completeFileProtection])) != nil
                    }
                    if written { mediaNames.insert(name) } else { failedFiles += 1 }
                }
            } else {
                guard let decoded = decodeText(data) else { throw CVImportError.unreadable }
                text = decoded
            }

            var result = ChatParser.parse(text)
            guard result.messages.contains(where: { !$0.isSystem }) else {
                throw CVImportError.noMessages
            }
            // Store attachment names the same way the files were written.
            for i in result.messages.indices {
                if let name = result.messages[i].attachment?.fileName {
                    result.messages[i].attachment?.fileName = safeFileName(name)
                }
            }

            let title = titleOverride ?? ChatParser.title(fromFileName: url.lastPathComponent)
            let guess = meOverride ?? ChatParser.guessMe(participants: result.participants, title: title)
            let mediaCount = result.messages.filter { m in
                guard let name = m.attachment?.fileName else { return false }
                return mediaNames.contains(name)
            }.count
            let lastReal = result.messages.last(where: { !$0.isSystem }) ?? result.messages.last
            let meta = CVChatMeta(id: id, title: title, importedAt: Date(),
                                  participants: result.participants,
                                  messageCount: result.messages.lazy.filter { !$0.isSystem }.count, // no array copy
                                  mediaCount: mediaCount,
                                  firstDate: result.messages.first?.date,
                                  lastDate: result.messages.last?.date,
                                  meName: guess,
                                  meConfirmed: meOverride != nil,
                                  isFavorite: false,
                                  starred: [],
                                  lastPreview: lastReal?.preview ?? "",
                                  sourceFileName: url.lastPathComponent,
                                  photoCount: mediaNames.filter { CVMediaKind.from(fileName: $0) == .photo }.count,
                                  failedFiles: failedFiles)
            try ChatFiles.writeArray(result.messages, to: folder.appendingPathComponent("messages.json"))
            try ChatFiles.write(meta, to: folder.appendingPathComponent("meta.json"))
            return meta
        } catch {
            try? fm.removeItem(at: folder)
            throw error
        }
    }
}

enum ChatFiles {
    static func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
    }

    /// Same JSON array as `write`, encoded in slices so the encoder never holds a tree of every message
    /// at once (a 300,000-message chat otherwise peaks at hundreds of MB while saving).
    static func writeArray<T: Encodable>(_ values: [T], to url: URL, sliceSize: Int = 5_000) throws {
        let encoder = JSONEncoder()
        var out = Data()
        out.append(UInt8(ascii: "["))
        var start = 0
        while start < values.count {
            let end = min(start + sliceSize, values.count)
            let piece: Data = try autoreleasepool { try encoder.encode(Array(values[start..<end])) }
            if start > 0 { out.append(UInt8(ascii: ",")) }
            out.append(piece.dropFirst().dropLast()) // strip this slice's own [ ]
            start = end
        }
        out.append(UInt8(ascii: "]"))
        try out.write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func read<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
