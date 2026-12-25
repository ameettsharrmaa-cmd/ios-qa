import XCTest
@testable import PDFConverter

/// The home panel must only ever offer conversions the app can do.
final class FormatPairTests: XCTestCase {

    func testStartsWithPhotosToPDF() {
        let pair = FormatPair()
        XCTAssertEqual(pair.from, .image)
        XCTAssertEqual(pair.to, .pdf)
        XCTAssertEqual(pair.kind, .photosToPDF)
    }

    func testEveryChoiceProducesWhatItShows() {
        for source in FormatPair.sources {
            for target in FormatPair.targets(for: source) {
                var pair = FormatPair(from: source)
                pair.setTo(target)
                XCTAssertEqual(pair.to, target)
                XCTAssertEqual(pair.kind.output, target, "\(source) to \(target)")
                XCTAssertTrue(pair.kind.inputs.contains(source), "\(source) to \(target)")
            }
        }
    }

    func testChangingSourceKeepsTargetValid() {
        var pair = FormatPair(from: .pdf)
        pair.setTo(.text)
        pair.setFrom(.web)
        XCTAssertEqual(pair.to, .pdf)
        XCTAssertEqual(pair.kind, .webToPDF)
        pair.setFrom(.pdf)
        XCTAssertNotEqual(pair.to, .pdf)
    }

    func testUnsupportedChoicesAreIgnored() {
        var pair = FormatPair(from: .excel)
        pair.setTo(.word)
        XCTAssertEqual(pair.to, .pdf)
        pair.setFrom(.longImage)
        XCTAssertEqual(pair.from, .excel)
    }

    func testReverse() {
        var pair = FormatPair(from: .word)
        pair.reverse()
        XCTAssertEqual(pair.kind, .pdfToWord)
        pair.reverse()
        XCTAssertEqual(pair.from, .word)
        XCTAssertEqual(pair.to, .pdf)
        // Every start stays on a supported pair, even when the exact reverse doesn't exist.
        for source in FormatPair.sources {
            for target in FormatPair.targets(for: source) {
                var pair = FormatPair(from: source)
                pair.setTo(target)
                pair.reverse()
                XCTAssertTrue(FormatPair.sources.contains(pair.from))
                XCTAssertTrue(FormatPair.targets(for: pair.from).contains(pair.to))
            }
        }
    }

    func testFormatForExtension() {
        XCTAssertEqual(FileFormat.forExtension("PDF"), .pdf)
        XCTAssertEqual(FileFormat.forExtension("docx"), .word)
        XCTAssertEqual(FileFormat.forExtension("numbers"), .excel)
        XCTAssertEqual(FileFormat.forExtension("png"), .image)
        XCTAssertNil(FileFormat.forExtension("zip"))
    }

    @MainActor
    func testBatchProgressCountsFinishedFiles() {
        let progress = JobProgress()
        progress.begin(3)
        XCTAssertEqual(progress.done, 0)
        XCTAssertEqual(progress.total, 3)
        for _ in 0..<5 { progress.step() }
        XCTAssertEqual(progress.done, 3)
        progress.begin(0)
        XCTAssertEqual(progress.total, 1)
        XCTAssertEqual(progress.done, 0)
    }
}
