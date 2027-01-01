import XCTest
import PDFKit
@testable import PDFEditor

/// The file outside the app: changed only with the user's consent, never when someone else changed it.
@MainActor
final class OriginalFilesTests: XCTestCase {
    private var folder: URL!
    private var original: URL!
    private var library: LibraryStore!
    private var document: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        original = folder.appendingPathComponent("Letter.pdf")
        try contents("First").write(to: original)
        library = LibraryStore(directory: folder.appendingPathComponent("Library", isDirectory: true))
        document = try XCTUnwrap(library.importFile(original, isOriginal: true))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func contents(_ text: String) throws -> Data {
        UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 300, height: 400)).pdfData { page in
            page.beginPage()
            (text as NSString).draw(at: CGPoint(x: 20, y: 20), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
    }

    private func edit(_ text: String) throws {
        XCTAssertTrue(library.overwrite(document, with: try contents(text)))
    }

    func testNothingIsAskedBeforeAnEdit() {
        XCTAssertEqual(library.originals.link(for: document)?.name, "Letter.pdf")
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

    func testRenameWhileAnUpdateIsWaiting() async throws {
        library.originals.setConsent(.yes, for: document)
        try edit("Second")
        let old = try XCTUnwrap(document), originals = library.originals
        let waiting = Task { @MainActor in await originals.update(old) }
        await Task.yield() // the update has started, but not ended
        library.rename(try XCTUnwrap(library.docs.first), to: "Renamed")
        let first = await waiting.value
        document = try XCTUnwrap(library.docs.first).url
        // Whether it still ran under the old name or not, the next change must get through.
        try edit("Third")
        let second = await library.originals.update(document)
        XCTAssertNotEqual(first, .changedElsewhere)
        XCTAssertEqual(second, .updated)
        XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: document))
    }

    func testPasswordChangeAsksAgain() async throws {
        library.originals.setConsent(.yes, for: document)
        let before = try Data(contentsOf: original)
        try edit("Locked")
        library.originals.passwordChanged(document, .added)
        XCTAssertTrue(library.originals.needsAnswer(document))
        let outcome = await library.originals.update(document)
        XCTAssertNil(outcome)
        XCTAssertEqual(try Data(contentsOf: original), before)
        // A no keeps the warning for later; a yes settles it.
        library.originals.setConsent(.no, for: document)
        XCTAssertEqual(library.originals.link(for: document)?.passwordChange, .added)
        library.originals.setConsent(.yes, for: document)
        XCTAssertNil(library.originals.link(for: document)?.passwordChange)
        XCTAssertTrue(library.originals.updateDue(document))
    }

    func testMissedUpdateStaysDue() async throws {
        library.originals.setConsent(.yes, for: document)
        // The original and its folder can be read but not written, like a full or read-only drive.
        // (Moving the file away would not do: the app follows a moved original.)
        let fm = FileManager.default
        try fm.setAttributes([.posixPermissions: 0o444], ofItemAtPath: original.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let before = try Data(contentsOf: original)
        try edit("Second")
        var outcome = await library.originals.update(document)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try fm.setAttributes([.posixPermissions: 0o644], ofItemAtPath: original.path)
        XCTAssertEqual(outcome, .unavailable)
        XCTAssertEqual(try Data(contentsOf: original), before)
        XCTAssertTrue(library.originals.updateDue(document))
        outcome = await library.originals.update(document)
        XCTAssertEqual(outcome, .updated)
        XCTAssertFalse(library.originals.updateDue(document))
        XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: document))
    }

    func testRetriedSaveReachesTheOriginal() async throws {
        library.originals.setConsent(.yes, for: document)
        let changed = try contents("Second")
        library.keepUnsaved(changed, for: document)
        library.retrySave()
        for _ in 0..<50 where try Data(contentsOf: original) != changed { try await Task.sleep(nanoseconds: 100_000_000) }
        XCTAssertEqual(try Data(contentsOf: original), changed)
    }

    /// Folders that refuse a safe write: the original must never be left half written.
    func testWritingInPlace() throws {
        let old = try contents("First"), new = try contents("Second")
        let journal = folder.appendingPathComponent("journal.pdf")
        XCTAssertTrue(OriginalFiles.writeInPlace(new, to: original, current: old, journal: journal))
        XCTAssertEqual(try Data(contentsOf: original), new)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        // No room for the journal: the original isn't touched.
        let nowhere = folder.appendingPathComponent("missing/journal.pdf")
        XCTAssertFalse(OriginalFiles.writeInPlace(old, to: original, current: new, journal: nowhere))
        XCTAssertEqual(try Data(contentsOf: original), new)
    }

    func testInterruptedWriteIsRepaired() async throws {
        library.originals.setConsent(.yes, for: document)
        let half = try contents("Second")
        let link = try XCTUnwrap(library.originals.link(for: document))
        try half.write(to: OriginalFiles.journal(of: link))
        try half.prefix(half.count / 2).write(to: original)
        try edit("Third")
        let outcome = await library.originals.update(document)
        XCTAssertEqual(outcome, .updated)
        XCTAssertEqual(try Data(contentsOf: original), try Data(contentsOf: document))
        XCTAssertFalse(FileManager.default.fileExists(atPath: OriginalFiles.journal(of: link).path))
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
