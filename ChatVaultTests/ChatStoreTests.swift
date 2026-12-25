import XCTest
@testable import ChatVault

@MainActor
final class ChatStoreTests: XCTestCase {

    /// XCTest creates a new instance per test, so each test gets its own folder.
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chatvault-tests-\(UUID().uuidString)")

    private func write(_ data: Data, name: String) throws -> URL {
        let folder = dir.appendingPathComponent("incoming", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func testSafeFileNameFlattensPaths() {
        XCTAssertEqual(ChatImporter.safeFileName("../../evil.jpg"), "evil.jpg")
        XCTAssertEqual(ChatImporter.safeFileName("media/IMG-1.jpg"), "IMG-1.jpg")
        XCTAssertEqual(ChatImporter.safeFileName("\u{200E}a:b.jpg"), "a-b.jpg")
        XCTAssertEqual(ChatImporter.safeFileName(".."), "file")
    }

    func testDecodeTextHandlesUTF16AndLatin1() {
        let utf16 = "[1/1/24, 9:00:00 AM] A: hi".data(using: .utf16)!
        XCTAssertEqual(ChatImporter.decodeText(utf16), "[1/1/24, 9:00:00 AM] A: hi")
        XCTAssertEqual(ChatImporter.decodeText(Data([0x63, 0x61, 0x66, 0xE9])), "caf\u{E9}")
    }

    func testImportZipWithMedia() async throws {
        let store = ChatStore(directory: dir.appendingPathComponent("chats"), arguments: [])
        XCTAssertTrue(store.canImport(isPro: false))
        let url = try write(fixtureZip(), name: "Messenger Chat - Alex.zip")
        let meta = try await store.importChat(from: url)

        XCTAssertEqual(meta.title, "Alex")
        XCTAssertEqual(meta.participants, ["Alex", "Sam"])
        XCTAssertEqual(meta.meName, "Sam", "In a 1:1 chat titled after Alex, the other person is me")
        XCTAssertFalse(meta.meConfirmed)
        XCTAssertEqual(meta.messageCount, 3)
        XCTAssertEqual(meta.mediaCount, 1)
        XCTAssertEqual(store.chats.count, 1)
        XCTAssertFalse(store.canImport(isPro: false), "Free plan keeps one chat")
        XCTAssertTrue(store.canImport(isPro: true))

        let messages = store.messages(for: meta.id)
        XCTAssertEqual(messages.count, 3)
        let photo = try XCTUnwrap(store.mediaURL(chat: meta.id, fileName: messages[1].attachment?.fileName))
        XCTAssertEqual(try Data(contentsOf: photo), fixturePhotoBytes())
        XCTAssertNil(store.mediaURL(chat: meta.id, fileName: "missing.jpg"))
    }

    func testImportPlainTextAndPersistence() async throws {
        let chats = dir.appendingPathComponent("chats")
        let store = ChatStore(directory: chats, arguments: [])
        let url = try write(Data(SampleChats.alexSamText.utf8), name: "Hike.txt")
        let meta = try await store.importChat(from: url, title: nil, me: nil)
        XCTAssertEqual(meta.title, "Hike")
        XCTAssertNil(meta.meName)
        XCTAssertEqual(meta.mediaCount, 0)

        store.toggleFavorite(meta.id)
        store.toggleStar(meta.id, message: 2)
        store.setMe("Sam", for: meta.id)
        store.rename(meta.id, to: "  Saturday Hike ")

        let reopened = ChatStore(directory: chats, arguments: [])
        let m = try XCTUnwrap(reopened.meta(meta.id))
        XCTAssertTrue(m.isFavorite)
        XCTAssertEqual(m.starred, [2])
        XCTAssertEqual(m.meName, "Sam")
        XCTAssertTrue(m.meConfirmed)
        XCTAssertEqual(m.title, "Saturday Hike")
        XCTAssertEqual(reopened.starredHits().map(\.message.id), [2])
        XCTAssertFalse(reopened.searchAll("trailhead").isEmpty)

        reopened.toggleStar(meta.id, message: 2)
        XCTAssertFalse(reopened.isStarred(meta.id, message: 2))
        reopened.delete(meta.id)
        XCTAssertTrue(reopened.chats.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.folder(meta.id).path))
    }

    func testImportRejectsFilesWithoutMessages() async throws {
        let chats = dir.appendingPathComponent("chats")
        let store = ChatStore(directory: chats, arguments: [])
        let url = try write(Data("just some notes\nnothing here".utf8), name: "notes.txt")
        do {
            _ = try await store.importChat(from: url)
            XCTFail("Should throw")
        } catch {
            XCTAssertEqual(error as? CVImportError, .noMessages)
        }
        let zipURL = try write(CVZipWriter.storedArchive([(name: "photo.jpg", data: Data([1, 2, 3]))]), name: "x.zip")
        do {
            _ = try await store.importChat(from: zipURL)
            XCTFail("Should throw")
        } catch {
            XCTAssertEqual(error as? CVImportError, .noChatText)
        }
        XCTAssertTrue(store.chats.isEmpty)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: chats.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "Failed imports clean up their folder")
    }

    func testSampleDataAndReset() {
        let chats = dir.appendingPathComponent("chats")
        let store = ChatStore(directory: chats, arguments: ["-sampleData"])
        XCTAssertEqual(store.chats.map(\.title), ["Book Club", "Alex & Sam"])
        let book = store.chats[0]
        XCTAssertEqual(book.meName, "Jordan")
        XCTAssertTrue(book.meConfirmed)
        XCTAssertEqual(book.mediaCount, 1)
        XCTAssertNotNil(store.mediaURL(chat: book.id, fileName: SampleChats.photoName))

        let reset = ChatStore(directory: chats, arguments: ["-resetData"])
        XCTAssertTrue(reset.chats.isEmpty)
    }

    func testPhotoCountIsAddedToChatsSavedByOlderVersions() throws {
        let chats = dir.appendingPathComponent("chats")
        let store = ChatStore(directory: chats, arguments: ["-sampleData"])
        let book = store.chats[0]
        XCTAssertEqual(book.photoCount, 1)
        XCTAssertEqual(store.chats[1].photoCount, 0)

        let file = store.folder(book.id).appendingPathComponent("meta.json")
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertNotNil(json.removeValue(forKey: "photoCount"))
        try JSONSerialization.data(withJSONObject: json).write(to: file)

        let reopened = ChatStore(directory: chats, arguments: [])
        XCTAssertEqual(reopened.meta(book.id)?.title, book.title)
        XCTAssertEqual(reopened.meta(book.id)?.photoCount, 1)
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        XCTAssertEqual(saved["photoCount"] as? Int, 1)
    }

    func testBackgroundLoadingMatchesDirectLoading() async throws {
        let chats = dir.appendingPathComponent("chats")
        _ = ChatStore(directory: chats, arguments: ["-sampleData"])
        let store = ChatStore(directory: chats, arguments: [])
        let direct = ChatStore(directory: chats, arguments: [])
        let book = store.chats[0]
        let loaded = await store.loadMessages(for: book.id)
        XCTAssertEqual(loaded, direct.messages(for: book.id))
        let hits = await store.searchAllInBackground("pizza")
        XCTAssertEqual(hits, direct.searchAll("pizza"))
        XCTAssertFalse(hits.isEmpty)
        store.toggleStar(book.id, message: 3)
        let starred = await store.loadStarredHits()
        XCTAssertEqual(starred.map(\.message.id), [3])
    }

    func testChatTextEntryPrefersUnderscoreChat() throws {
        let zip = CVZipWriter.storedArchive([
            (name: "notes.txt", data: Data(repeating: 65, count: 500)),
            (name: "_chat.txt", data: Data("x".utf8)),
        ])
        let archive = try CVZipArchive(data: zip)
        XCTAssertEqual(ChatImporter.chatTextEntry(in: archive)?.name, "_chat.txt")
        let other = try CVZipArchive(data: CVZipWriter.storedArchive([
            (name: "a.txt", data: Data("small".utf8)),
            (name: "Chat with Alex.txt", data: Data(repeating: 66, count: 300)),
        ]))
        XCTAssertEqual(ChatImporter.chatTextEntry(in: other)?.name, "Chat with Alex.txt")
        let withLongNotes = try CVZipArchive(data: CVZipWriter.storedArchive([
            (name: "Chat with Alex.txt", data: Data("1/1/24, 09:00 - Alex: hi".utf8)),
            (name: "book.txt", data: Data(repeating: 66, count: 900)),
        ]))
        XCTAssertEqual(ChatImporter.chatTextEntry(in: withLongNotes)?.name, "Chat with Alex.txt")
    }

    func testMissingFilesAreTold() throws {
        // Chats saved by older versions don't have the field.
        var meta = try JSONDecoder().decode(CVChatMeta.self, from: Data("""
        {"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","title":"A","importedAt":0,"participants":[],"messageCount":1,
        "mediaCount":0,"meConfirmed":false,"isFavorite":false,"starred":[],"lastPreview":"","sourceFileName":"a.zip"}
        """.utf8))
        XCTAssertNil(meta.missingFilesNote)
        meta.failedFiles = 0
        XCTAssertNil(meta.missingFilesNote)
        meta.failedFiles = 2
        XCTAssertTrue(meta.missingFilesNote?.contains("2 files") == true)
    }
}
