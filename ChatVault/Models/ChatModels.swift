import Foundation

/// What kind of file an exported message refers to.
enum CVMediaKind: String, Codable, CaseIterable {
    case photo, video, audio, sticker, document, contact, other

    static func from(fileName: String) -> CVMediaKind {
        let ext = (fileName as NSString).pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "bmp", "tif", "tiff": return .photo
        case "webp": return .sticker
        case "mp4", "mov", "m4v", "3gp", "avi", "mkv": return .video
        case "opus", "ogg", "m4a", "mp3", "aac", "wav", "amr", "caf": return .audio
        case "vcf": return .contact
        case "": return .other
        default: return .document
        }
    }

    var label: String {
        switch self {
        case .photo: return "Photo"
        case .video: return "Video"
        case .audio: return "Audio"
        case .sticker: return "Sticker"
        case .document: return "Document"
        case .contact: return "Contact card"
        case .other: return "Media"
        }
    }

    var symbol: String {
        switch self {
        case .photo: return "photo"
        case .video: return "video"
        case .audio: return "waveform"
        case .sticker: return "face.smiling"
        case .document: return "doc"
        case .contact: return "person.crop.square"
        case .other: return "paperclip"
        }
    }

    /// Media the app can show inline (and that Pro unlocks).
    var isViewable: Bool { self == .photo || self == .sticker || self == .video || self == .audio }
}

struct CVAttachment: Codable, Hashable {
    /// The file name inside the export, or nil when the export left the media out ("image omitted").
    var fileName: String?
    var kind: CVMediaKind

    var isOmitted: Bool { fileName == nil }
}

struct CVMessage: Codable, Hashable, Identifiable {
    var id: Int
    var date: Date
    /// nil for system messages ("Alex created group", "Messages are end-to-end…" and so on).
    var sender: String?
    var text: String
    var attachment: CVAttachment?

    var isSystem: Bool { sender == nil }

    /// Short one-line text for lists and search results.
    var preview: String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed.replacingOccurrences(of: "\n", with: " ") }
        if let a = attachment { return a.kind.label }
        return ""
    }
}

/// Library entry. Saved as meta.json next to messages.json inside the chat's folder.
struct CVChatMeta: Codable, Hashable, Identifiable {
    var id: UUID
    var title: String
    var importedAt: Date
    var participants: [String]
    var messageCount: Int
    var mediaCount: Int
    var firstDate: Date?
    var lastDate: Date?
    var meName: String?
    var meConfirmed: Bool
    var isFavorite: Bool
    var starred: [Int]
    var lastPreview: String
    var sourceFileName: String
    /// Photos kept in the chat's media folder. nil in files saved before this field existed; ChatStore fills it in.
    var photoCount: Int? = nil
    /// Files of the export that could not be copied, for example because the iPhone was full.
    var failedFiles: Int? = nil

    /// Told after the import when files are missing.
    var missingFilesNote: String? {
        guard let n = failedFiles, n > 0 else { return nil }
        return "The messages are here, but \(n == 1 ? "1 file" : "\(n) files") (photos, videos or voice notes) couldn't be copied. "
            + "Check the free space on your iPhone, delete this chat and import it again."
    }

    var isGroup: Bool { participants.count > 2 }

    var initials: String {
        let words = title.split(separator: " ").filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        let letters = words.prefix(2).compactMap { $0.first }.map { String($0) }
        let joined = letters.joined().uppercased()
        return joined.isEmpty ? "#" : joined
    }
}

enum CVRoute: Hashable {
    case chat(UUID, Int?)
    case stats(UUID)
    case media(UUID)
}

struct CVSearchHit: Identifiable, Hashable {
    let chatID: UUID
    let chatTitle: String
    let message: CVMessage
    var id: String { "\(chatID.uuidString)-\(message.id)" }
}
