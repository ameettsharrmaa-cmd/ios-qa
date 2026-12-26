import XCTest
import UIKit
@testable import ScanlyAndroid

/// The cases of the Android `ImageFiltersTest`, plus checks on real pixels
/// (the Android tests could not compare pixels; here the filter really runs).
final class ImageFiltersTests: XCTestCase {
    private let referenceColors: [[Int]] = [
        [30, 60, 200],
        [200, 200, 120],
        [255, 0, 0],
        [90, 140, 60],
    ]

    private func signature(_ filter: ScanFilter) -> [[Int]] {
        guard let matrix = ImageFilters.colorMatrixFor(filter) else { return referenceColors } // Original: identity
        return referenceColors.map { matrix.applied(to: $0) }
    }

    func testOriginalFilterHasNoColorMatrix() {
        XCTAssertNil(ImageFilters.colorMatrixFor(.original))
    }

    func testNonOriginalFiltersHaveColorMatrix() {
        for filter in ScanFilter.allCases where filter != .original {
            XCTAssertNotNil(ImageFilters.colorMatrixFor(filter), "Expected matrix for \(filter)")
        }
    }

    func testEachFilterProducesDistinctResults() {
        let filters = ScanFilter.allCases
        var signatures: [ScanFilter: [[Int]]] = [:]
        for filter in filters { signatures[filter] = signature(filter) }

        // Non-original filters must change at least one reference colour.
        for filter in filters where filter != .original {
            XCTAssertNotEqual(signatures[filter], signatures[.original], "Filter \(filter) did not change any reference color")
        }
        // Every filter must differ from every other filter on at least one colour.
        for i in 0..<filters.count {
            for j in (i + 1)..<filters.count {
                XCTAssertNotEqual(signatures[filters[i]], signatures[filters[j]],
                                  "Filters \(filters[i]) and \(filters[j]) produced identical results")
            }
        }
    }

    func testGrayscaleProducesEqualRgbChannels() {
        for color in signature(.grayscale) {
            // A rounding tolerance of 1 between channels.
            XCTAssertLessThanOrEqual(abs(color[0] - color[1]), 1, "Expected near-equal channels, got \(color)")
            XCTAssertLessThanOrEqual(abs(color[1] - color[2]), 1, "Expected near-equal channels, got \(color)")
        }
    }

    func testRotateSwapsDimensionsFor90Degrees() {
        let source = TestSupport.solid(.white, width: 6, height: 10)
        let rotated = ImageFilters.rotate(source, degrees: 90)
        XCTAssertEqual(ImageFilters.pixelSize(of: rotated), CGSize(width: 10, height: 6))
    }

    func testRotateZeroDegreesReturnsSameInstance() {
        let source = TestSupport.solid(.white, width: 4, height: 4)
        XCTAssertTrue(ImageFilters.rotate(source, degrees: 0) === source)
        XCTAssertTrue(ImageFilters.rotate(source, degrees: 360) === source)
    }

    // MARK: The matrix maths (Android's ColorMatrix)

    func testLabelsAndOrderOfTheFilters() {
        XCTAssertEqual(ScanFilter.allCases.map { $0.label },
                       ["Original", "Grayscale", "Magic Color", "B&W Sharp", "B&W Clean"])
    }

    func testSaturationZeroUsesTheAndroidWeights() throws {
        let matrix = try XCTUnwrap(ImageFilters.colorMatrixFor(.grayscale)).array
        XCTAssertEqual(matrix[0], 0.213, accuracy: 0.0001)
        XCTAssertEqual(matrix[1], 0.715, accuracy: 0.0001)
        XCTAssertEqual(matrix[2], 0.072, accuracy: 0.0001)
        XCTAssertEqual(matrix[5], 0.213, accuracy: 0.0001)
        XCTAssertEqual(matrix[18], 1, accuracy: 0.0001)
        XCTAssertEqual(matrix[4], 0, accuracy: 0.0001)
    }

    func testContrastMatrixOffset() {
        // translate = (1 - contrast) * 127.5 + brightness
        let sharp = ScanColorMatrix.contrast(2.4, brightness: -30).array
        XCTAssertEqual(sharp[0], 2.4, accuracy: 0.0001)
        XCTAssertEqual(sharp[4], -208.5, accuracy: 0.001)
        let clean = ScanColorMatrix.contrast(1.6, brightness: 40).array
        XCTAssertEqual(clean[9], -36.5, accuracy: 0.001)
    }

    func testPostConcatAppliesTheFirstMatrixFirst() throws {
        // B&W Sharp on mid grey (128): grey stays 128, then 2.4 * 128 - 208.5 = 98.7
        let sharp = try XCTUnwrap(ImageFilters.colorMatrixFor(.bwSharp))
        XCTAssertEqual(sharp.applied(to: [128, 128, 128]), [98, 98, 98])
        // White stays white and black stays black.
        XCTAssertEqual(sharp.applied(to: [255, 255, 255]), [255, 255, 255])
        XCTAssertEqual(sharp.applied(to: [0, 0, 0]), [0, 0, 0])
        // B&W Clean lifts light grey (200) to white: 1.6 * 200 - 36.5 = 283.5
        let clean = try XCTUnwrap(ImageFilters.colorMatrixFor(.bwClean))
        XCTAssertEqual(clean.applied(to: [200, 200, 200]), [255, 255, 255])
        // Magic Color keeps grey grey and adds contrast: 1.25 * 100 - 21.875 = 103.125
        let magic = try XCTUnwrap(ImageFilters.colorMatrixFor(.magicColor))
        XCTAssertEqual(magic.applied(to: [100, 100, 100]), [103, 103, 103])
    }

    // MARK: Real pixels

    func testOriginalReturnsTheSamePicture() {
        let source = TestSupport.solid(.red, width: 4, height: 4)
        XCTAssertTrue(ImageFilters.apply(source, filter: .original) === source)
    }

    func testGrayscaleOnRealPixels() throws {
        let source = TestSupport.solid(TestSupport.rgbColor(30, 60, 200), width: 8, height: 6)
        let out = ImageFilters.apply(source, filter: .grayscale)
        XCTAssertEqual(ImageFilters.pixelSize(of: out), CGSize(width: 8, height: 6))
        let pixel = TestSupport.rgb(of: out, x: 3, y: 3)
        XCTAssertLessThanOrEqual(abs(pixel[0] - pixel[1]), 1, "\(pixel)")
        XCTAssertLessThanOrEqual(abs(pixel[1] - pixel[2]), 1, "\(pixel)")
        let expected = try XCTUnwrap(ImageFilters.colorMatrixFor(.grayscale)).applied(to: [30, 60, 200])
        XCTAssertLessThanOrEqual(abs(pixel[0] - expected[0]), 6, "got \(pixel), expected about \(expected)")
    }

    func testEveryFilterGivesItsOwnPixels() {
        let source = TestSupport.solid(TestSupport.rgbColor(90, 140, 60), width: 6, height: 6)
        var seen: [[Int]] = [TestSupport.rgb(of: source, x: 2, y: 2)]
        for filter in ScanFilter.allCases where filter != .original {
            let pixel = TestSupport.rgb(of: ImageFilters.apply(source, filter: filter), x: 2, y: 2)
            for other in seen {
                let distance: Int = abs(pixel[0] - other[0]) + abs(pixel[1] - other[1]) + abs(pixel[2] - other[2])
                XCTAssertGreaterThan(distance, 6, "\(filter) gave \(pixel), too close to \(other)")
            }
            seen.append(pixel)
        }
    }

    func testBlackAndWhiteSharpKeepsPaperWhiteAndInkBlack() {
        let paper = ImageFilters.apply(TestSupport.solid(TestSupport.rgbColor(235, 235, 230), width: 4, height: 4), filter: .bwSharp)
        let ink = ImageFilters.apply(TestSupport.solid(TestSupport.rgbColor(40, 40, 45), width: 4, height: 4), filter: .bwSharp)
        XCTAssertGreaterThanOrEqual(TestSupport.rgb(of: paper, x: 1, y: 1)[0], 250)
        XCTAssertLessThanOrEqual(TestSupport.rgb(of: ink, x: 1, y: 1)[0], 5)
    }

    func testRotateTurnsClockwise() {
        // Left half red, right half blue. Turned 90 degrees clockwise: red on top, blue below.
        let source = TestSupport.halves(left: .red, right: .blue, width: 20, height: 10)
        let rotated = ImageFilters.rotate(source, degrees: 90)
        XCTAssertEqual(ImageFilters.pixelSize(of: rotated), CGSize(width: 10, height: 20))
        let top = TestSupport.rgb(of: rotated, x: 5, y: 4)
        let bottom = TestSupport.rgb(of: rotated, x: 5, y: 15)
        XCTAssertGreaterThan(top[0], 200, "top should be red, got \(top)")
        XCTAssertLessThan(top[2], 60, "top should be red, got \(top)")
        XCTAssertGreaterThan(bottom[2], 200, "bottom should be blue, got \(bottom)")
        XCTAssertLessThan(bottom[0], 60, "bottom should be blue, got \(bottom)")
    }

    func testFiltersAndRotationRewriteTheFileAsJpeg() throws {
        let dir = TestSupport.tempDir()
        let file = dir.appendingPathComponent("page.jpg")
        try SampleContent.invoicePage().write(to: file)

        ImageFilters.applyToFile(file, filter: .bwSharp)
        let filtered = try XCTUnwrap(UIImage(contentsOfFile: file.path))
        XCTAssertEqual(ImageFilters.pixelSize(of: filtered), CGSize(width: 800, height: 1100))
        let head = try Data(contentsOf: file).prefix(2)
        XCTAssertEqual(Array(head), [0xFF, 0xD8], "the page file stays a JPEG")

        ImageFilters.rotateFile(file, degrees: 90)
        let rotated = try XCTUnwrap(UIImage(contentsOfFile: file.path))
        XCTAssertEqual(ImageFilters.pixelSize(of: rotated), CGSize(width: 1100, height: 800))
    }

    func testOtherPictureFormatsBecomeJpegAndJpegStaysAsItIs() throws {
        let png = try XCTUnwrap(TestSupport.solid(.green, width: 12, height: 9).pngData())
        let converted = try XCTUnwrap(ImageStore.jpegBytes(from: png))
        XCTAssertEqual(Array(converted.prefix(2)), [0xFF, 0xD8])
        let image = try XCTUnwrap(UIImage(data: converted))
        XCTAssertEqual(ImageFilters.pixelSize(of: image), CGSize(width: 12, height: 9))

        let jpeg = SampleContent.receiptPage()
        XCTAssertEqual(ImageStore.jpegBytes(from: jpeg), jpeg)
        XCTAssertNil(ImageStore.jpegBytes(from: Data("no picture".utf8)))
    }
}
