import XCTest
@testable import PDFEditor

final class SaveNamesTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private let suite = "SaveNamesTests"

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    func testANumberIsAddedOnlyWhenTheNameIsTaken() {
        XCTAssertEqual(SaveNames.free("Invoice.pdf") { _ in false }, "Invoice.pdf")
        XCTAssertEqual(SaveNames.free("Invoice.pdf") { $0 == "Invoice.pdf" }, "Invoice 2.pdf")
        XCTAssertEqual(SaveNames.free("v1.2 notes.pdf") { ["v1.2 notes.pdf", "v1.2 notes 2.pdf"].contains($0) }, "v1.2 notes 3.pdf")
        XCTAssertEqual(SaveNames.free("Backup") { $0 == "Backup" }, "Backup 2")
    }

    func testSavingAgainGetsANewNameAndTheSameContents() throws {
        let file = folder.appendingPathComponent("Invoice.pdf")
        try Data("one".utf8).write(to: file)
        let saves = folder.appendingPathComponent("saves", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)

        XCTAssertEqual(SaveNames.prepared([file], defaults: defaults, folder: saves), [file], "the first time nothing changes")
        SaveNames.remember([URL(fileURLWithPath: "/somewhere/else/Invoice.pdf")], defaults: defaults)
        let second = try XCTUnwrap(SaveNames.prepared([file], defaults: defaults, folder: saves).first)
        XCTAssertEqual(second.lastPathComponent, "Invoice 2.pdf")
        XCTAssertEqual(try Data(contentsOf: second), Data("one".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path), "the export itself stays")
    }

    func testAFileThatLiesInTheFolderAlreadyIsNotReplaced() throws {
        let file = folder.appendingPathComponent("Notes.pdf")
        try Data("new".utf8).write(to: file)
        let saves = folder.appendingPathComponent("saves", isDirectory: true)
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: saves.appendingPathComponent("Notes.pdf"))
        XCTAssertEqual(SaveNames.prepared([file], defaults: defaults, folder: saves).map(\.lastPathComponent), ["Notes 2.pdf"])
    }
}
