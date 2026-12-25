import XCTest
@testable import DocxEditor

/// The file outside the app: changed only with the user's consent, never when someone else changed it.
@MainActor
final class OriginalFilesTests: XCTestCase {
    private var folder: URL!
    private var original: URL!
    private var library: DocumentLibrary!
    private var document: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        original = folder.appendingPathComponent("Letter.docx")
        try contents("First").write(to: original)
        library = DocumentLibrary(directory: folder.appendingPathComponent("Library", isDirectory: true))
        document = try XCTUnwrap(library.importFile(original, isOriginal: true))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func contents(_ text: String) throws -> Data { DocxWriter.write(DocBuilder.plain(text)) }

    private func edit(_ text: String) throws {
        XCTAssertTrue(library.save(DocxAttributed.attributedString(from: DocBuilder.plain(text)), to: document))
    }

    func testNothingIsAskedBeforeAnEdit() {
        XCTAssertEqual(library.originals.link(for: document)?.name, "Letter.docx")
        XCTAssertFalse(library.originals.needsAnswer(document))
    }

    func testOriginalStaysUntouchedWithoutConsent() async throws {
        let before = try Data(contentsOf: original)
        try edit("Second")
        XCTAssertTrue(library.originals.needsAnswer(document))
        var outcome = await library.originals.update(document)
        XCTAssertNil(outcome)
        library.originals.setConsent(.no, for: document)
        XCTAssertFalse(library.originals.needsAnswer(document))
        outcome = await library.originals.update(document)
        XCTAssertNil(outcome)
        XCTAssertEqual(try Data(contentsOf: original), before)
    }

    func testOriginalFollowsEveryChangeAfterConsent() async throws {
        library.originals.setConsent(.yes, for: document)
        for text in ["Second", "Third"] {
            try edit(text)
            let outcome = await library.originals.update(document)
            XCTAssertEqual(outcome, .updated)
            XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: document))
        }
    }

    func testChangesMadeElsewhereAreNotOverwritten() async throws {
        library.originals.setConsent(.yes, for: document)
        let theirs = try contents("Changed on the computer")
        try theirs.write(to: original)
        try edit("Second")
        let outcome = await library.originals.update(document)
        XCTAssertEqual(outcome, .changedElsewhere)
        XCTAssertEqual(try Data(contentsOf: original), theirs)
    }

    func testMissingOriginalIsReported() async throws {
        library.originals.setConsent(.yes, for: document)
        try FileManager.default.removeItem(at: original)
        try edit("Second")
        let outcome = await library.originals.update(document)
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertFalse(FileManager.default.fileExists(atPath: original.path))
    }

    func testOpeningTheSameFileAgain() async throws {
        XCTAssertEqual(library.existing(original)?.lastPathComponent, document.lastPathComponent)
        // Edited here only: the two differ, so the original opens as its own document.
        try edit("Second")
        XCTAssertNil(library.existing(original))
        library.originals.setConsent(.yes, for: document)
        _ = await library.originals.update(document)
        XCTAssertEqual(library.existing(original)?.lastPathComponent, document.lastPathComponent)
    }

    func testRenameKeepsAndDeleteForgetsTheOriginal() async throws {
        library.originals.setConsent(.yes, for: document)
        library.rename(try XCTUnwrap(library.docs.first), to: "Renamed")
        document = try XCTUnwrap(library.docs.first).url
        try edit("Second")
        let outcome = await library.originals.update(document)
        XCTAssertEqual(outcome, .updated)
        library.delete(try XCTUnwrap(library.docs.first))
        XCTAssertNil(library.originals.link(for: document))
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path), "deleting in the app must not delete the original")
    }
}
