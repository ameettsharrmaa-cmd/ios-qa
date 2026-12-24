import XCTest

/// Opens documents people really made in the app and takes pictures of them. The files are added on CI only
/// (see RealDocs in the unit tests); without them these tests are skipped.
final class RealDocumentUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ files: [String]) throws -> XCUIApplication {
        let paths = files.compactMap { file -> String? in
            let name = file as NSString
            return Bundle(for: Self.self).path(forResource: name.deletingPathExtension, ofType: name.pathExtension)
        }
        guard paths.count == files.count else { throw XCTSkip("Real documents are only added on CI") }
        let app = XCUIApplication()
        app.launchArguments += ["-resetData", "-mockPlans", "-forcePro"]
        app.launchEnvironment["QA_FILES"] = paths.joined(separator: "\n")
        app.launch()
        return app
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func open(_ file: String, wait: UInt32) throws {
        let app = try launch([file])
        let name = (file as NSString).deletingPathExtension
        let row = app.buttons.matching(NSPredicate(format: "identifier == 'itemRow' AND label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "\(name) is not in the library")
        snap(app, "real \(name) 1 library")
        row.tap()
        XCTAssertTrue(app.buttons["moreMenu"].waitForExistence(timeout: 20), "\(name) did not open")
        sleep(wait)
        snap(app, "real \(name) 2 top")
        app.swipeUp()
        sleep(1)
        snap(app, "real \(name) 3 scrolled")
    }

    func testRailwayNotice() throws { try open("Railway notice 99 pages.pdf", wait: 2) }
    func testDatasheet() throws { try open("Product datasheet.pdf", wait: 2) }
    func testTenPeople() throws { try open("Ten people.docx", wait: 4) }
    func testCouponsTable() throws { try open("Coupons table.docx", wait: 4) }
    func testHindi() throws { try open("Hindi sample.docx", wait: 4) }
    func testLockedPDF() throws { try open("Locked.pdf", wait: 2) }
}
