import XCTest

/// Helpers shared by the UI tests.
/// What the simulator does not have is replaced: `-sampleScan` gives an invented page in place of the camera,
/// `-mockPicker` shows the app's own files in place of the system Files picker, save screen and photo library.
class UITestBase: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    static let mocks: [String] = ["-mockPicker", "-sampleScan", "-mockPlans"]

    /// Starts the app from nothing, with the sample documents unless told otherwise.
    func launch(sample: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-resetData"] + UITestBase.mocks + (sample ? ["-sampleData"] : []) + extra
        app.launch()
        return app
    }

    /// Starts the app again with what it has stored: no reset, no sample data.
    func relaunch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += UITestBase.mocks
        app.launch()
        return app
    }

    func snap(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Any element with this identifier.
    func el(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @discardableResult
    func need(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20,
              file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let element = el(app, id)
        XCTAssertTrue(element.waitForExistence(timeout: timeout), "missing \(id)", file: file, line: line)
        return element
    }

    func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        need(app, id, timeout: timeout, file: file, line: line).tap()
    }

    /// A button of a menu or an alert, by its title.
    func tapButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "no button \"\(title)\"", file: file, line: line)
        button.tap()
    }

    func alertButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.alerts.buttons[title].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 15), "the dialog has no \"\(title)\"", file: file, line: line)
        button.tap()
    }

    func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                   file: StaticString = #filePath, line: UInt = #line) {
        let found = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", text), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [found], timeout: timeout), .completed,
                       "expected \"\(text)\" in \"\(element.exists ? element.label : "(missing)")\"", file: file, line: line)
    }

    func waitGone(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        XCTAssertEqual(XCTWaiter.wait(for: [gone], timeout: timeout), .completed, "still on screen", file: file, line: line)
    }

    /// A text on screen that contains these words.
    func text(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch
    }

    func expectText(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text(app, containing: words).waitForExistence(timeout: timeout), "no text \"\(words)\" on screen", file: file, line: line)
    }

    /// The message at the bottom of the screen (snackbar / toast).
    func expectToast(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 30,
                     file: StaticString = #filePath, line: UInt = #line) {
        let toast = el(app, "toast")
        XCTAssertTrue(toast.waitForExistence(timeout: timeout), "no message; expected \"\(words)\"", file: file, line: line)
        waitLabel(toast, contains: words, timeout: timeout, file: file, line: line)
    }

    func title(_ app: XCUIApplication, _ words: String, id: String = "screenTitle", timeout: TimeInterval = 30,
               file: StaticString = #filePath, line: UInt = #line) {
        waitLabel(need(app, id, timeout: timeout, file: file, line: line), contains: words, timeout: timeout, file: file, line: line)
    }

    /// Waits for the splash screen to pass.
    func home(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "fabOpen").waitForExistence(timeout: 40), "Home did not appear", file: file, line: line)
    }

    func openFromHome(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        home(app, file: file, line: line)
        tap(app, "docRow-\(name)", file: file, line: line)
    }

    /// Goes to Tools from any of the four main screens.
    func tools(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "nav-Tools", file: file, line: line)
        XCTAssertTrue(el(app, "tool-Scan").waitForExistence(timeout: 20), "Tools did not appear", file: file, line: line)
    }

    /// Chooses a file in the list that stands in for the Files picker.
    func pick(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "mockPicker").waitForExistence(timeout: 20), "the file list did not open", file: file, line: line)
        let row = el(app, "mockPick-\(name)")
        var swipes = 0
        while !(row.exists && row.isHittable) && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        XCTAssertTrue(row.exists, "the file list has no \(name)", file: file, line: line)
        row.tap()
        waitGone(el(app, "mockPicker"), file: file, line: line)
    }

    func typeInto(_ element: XCUIElement, _ words: String) {
        element.tap()
        element.typeText(words)
    }

    /// Replaces the text of a field.
    func retype(_ field: XCUIElement, _ words: String) {
        field.tap()
        let old = (field.value as? String) ?? ""
        if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
        field.typeText(words)
    }

    /// Swipes up until the element can be tapped.
    @discardableResult
    func reveal(_ app: XCUIApplication, _ element: XCUIElement) -> XCUIElement {
        var swipes = 0
        while !(element.exists && element.isHittable) && swipes < 10 {
            app.swipeUp()
            swipes += 1
        }
        return element
    }

    func drawSignature(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let canvas = need(app, "signatureCanvas", file: file, line: line)
        let a = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.45))
        let b = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.25))
        let c = canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.55))
        a.press(forDuration: 0.1, thenDragTo: b)
        b.press(forDuration: 0.1, thenDragTo: c)
    }

    /// Files screen: shows only the rows whose name contains the words, and returns the row of this file.
    func findFile(_ app: XCUIApplication, _ name: String, query: String? = nil,
                  file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        if !el(app, "nav-Files").exists || !el(app, "category-PDF").exists {
            tap(app, "nav-Files", file: file, line: line)
        }
        // Back to the top, where the search field is.
        app.swipeDown()
        app.swipeDown()
        let search = need(app, "filesSearch", file: file, line: line)
        if el(app, "filesSearchClear").exists { el(app, "filesSearchClear").tap() }
        typeInto(search, query ?? name)
        let row = el(app, "deviceRow-\(name)")
        _ = row.waitForExistence(timeout: 5)
        // The rows of the folder lie below the recent list; swiping also puts the keyboard away.
        reveal(app, row)
        XCTAssertTrue(row.exists, "\(name) is not in the folder list", file: file, line: line)
        return row
    }

    /// Files screen: opens the row menu of a file.
    func fileMenu(_ app: XCUIApplication, _ name: String, query: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        _ = findFile(app, name, query: query, file: file, line: line)
        reveal(app, el(app, "deviceMenu-\(name)")).tap()
    }
}
