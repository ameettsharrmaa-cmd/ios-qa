import XCTest

/// Helpers shared by the UI tests.
/// What the simulator does not have is replaced: `-sampleScan` gives an invented page in place of the camera,
/// `-mockPicker` shows the app's own files in place of the system Files picker, save screen and photo library.
extension XCUIElement {
    /// True as soon as the element exists: looks at once (`waitForExistence` always costs a second, even when
    /// the element is already there), then five times a second until the time is up.
    func soon(_ timeout: TimeInterval) -> Bool {
        if exists { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            usleep(200_000)
            if exists { return true }
        }
        return false
    }
}

class UITestBase: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    static let mocks: [String] = ["-mockPicker", "-sampleScan", "-mockPlans", "-forcePro"]

    /// Starts the app from nothing, with the sample documents unless told otherwise.
    func launch(sample: Bool = true, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments: [String] = ["-resetData"]
        arguments.append(contentsOf: UITestBase.mocks)
        if sample { arguments.append("-sampleData") }
        arguments.append(contentsOf: extra)
        app.launchArguments.append(contentsOf: arguments)
        app.launch()
        return app
    }

    /// Starts the app again with what it has stored: no reset, no sample data.
    func relaunch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments.append(contentsOf: UITestBase.mocks)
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
        XCTAssertTrue(element.soon(timeout), "missing \(id)", file: file, line: line)
        return element
    }

    func tap(_ app: XCUIApplication, _ id: String, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        need(app, id, timeout: timeout, file: file, line: line).tap()
    }

    /// A button of a menu or an alert, by its title.
    func tapButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[title].firstMatch
        XCTAssertTrue(button.soon(15), "no button \"\(title)\"", file: file, line: line)
        // A menu grows out of its button: the item is tapped once it stands still, not while it still moves.
        var place = button.frame
        var looks = 0
        while looks < 10 {
            usleep(200_000)
            let now = button.frame
            if now == place { break }
            place = now
            looks += 1
        }
        button.tap()
    }

    /// Moves the page slider of the PDF viewer to one end; the page label must then show the page. The test
    /// tool's slider drag is not exact, so it is done once more when the page was not reached.
    func slidePdf(_ app: XCUIApplication, toEnd: Bool, expect label: String, file: StaticString = #filePath, line: UInt = #line) {
        // On a long file one drag of the test tool stops short of the end (the recording shows the thumb
        // itself at 50%, then 81%, with the matching page number). It is repeated while the page still changes.
        var tries = 0
        var before = ""
        while tries < 6 {
            app.sliders["pdfPageSlider"].adjust(toNormalizedSliderPosition: toEnd ? 1 : 0)
            // labelSoon gives nil when the label shows the page, else the label it saw last.
            let seen: String? = labelSoon(need(app, "pdfPageLabel", file: file, line: line), contains: label, timeout: 3)
            guard let seen else { return }
            if seen == before { break }
            before = seen
            tries += 1
        }
        // Then as a finger does it: from the thumb to past the end of the slider.
        let slider = app.sliders["pdfPageSlider"]
        let from = slider.coordinate(withNormalizedOffset: CGVector(dx: slider.normalizedSliderPosition, dy: 0.5))
        from.press(forDuration: 0.3, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: toEnd ? 1.05 : -0.05, dy: 0.5)))
        waitLabel(need(app, "pdfPageLabel", file: file, line: line), contains: label, timeout: 5, file: file, line: line)
    }

    /// Waits for the result of a conversion. Looks once a second, so that the test tool does not keep the app
    /// busy while it converts, and fails at once with the app's own message when the conversion failed.
    func converted(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 240,
                   file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        let done = el(app, "convertDone")
        let failed = el(app, "convertFailedMessage")
        var last = "(still converting)"
        while true {
            if let label = (try? done.snapshot())?.label {
                last = label
                if label.contains(words) { return }
            } else if let message = (try? failed.snapshot())?.label {
                XCTFail("the conversion failed: \(message); expected \"\(words)\"", file: file, line: line)
                return
            }
            if Date() >= deadline { break }
            usleep(1_000_000)
        }
        XCTFail("no result after \(Int(timeout)) s: expected \"\(words)\", saw \"\(last)\"", file: file, line: line)
    }

    /// Looks for the text in the element's label at once, then five times a second. Returns nil when it is
    /// there, else the last label seen.
    func labelSoon(_ element: XCUIElement, contains text: String, timeout: TimeInterval) -> String? {
        let deadline = Date().addingTimeInterval(timeout)
        var last = "(missing)"
        while true {
            let now: String? = (try? element.snapshot())?.label
            if let now {
                last = now
                if now.contains(text) { return nil }
            }
            if Date() >= deadline { return last }
            usleep(200_000)
        }
    }

    func alertButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.alerts.buttons[title].firstMatch
        XCTAssertTrue(button.soon(15), "the dialog has no \"\(title)\"", file: file, line: line)
        button.tap()
    }

    /// Waits until the element's label contains the text. Looks at once, then five times a second.
    func waitLabel(_ element: XCUIElement, contains text: String, timeout: TimeInterval = 20,
                   file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        var last = "(missing)"
        while true {
            // One snapshot per look. Reading `label` after `exists` fails the test when the element goes
            // away in between (a message that has just timed out); a snapshot that cannot be taken is only "not yet".
            let now: String? = (try? element.snapshot())?.label
            if let now {
                last = now
                if now.contains(text) { return }
            }
            if Date() >= deadline { break }
            usleep(200_000)
        }
        XCTFail("expected \"\(text)\" in \"\(last)\"", file: file, line: line)
    }

    /// Waits until the element is no longer there. Looks at once, then five times a second.
    func waitGone(_ element: XCUIElement, timeout: TimeInterval = 20, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(timeout)
        while element.exists {
            if Date() >= deadline {
                XCTFail("still on screen", file: file, line: line)
                return
            }
            usleep(200_000)
        }
    }

    /// A text on screen that contains these words.
    func text(_ app: XCUIApplication, containing words: String) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch
    }

    func expectText(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(text(app, containing: words).soon(timeout), "no text \"\(words)\" on screen", file: file, line: line)
    }

    /// The message at the bottom of the screen (snackbar / toast).
    func expectToast(_ app: XCUIApplication, _ words: String, timeout: TimeInterval = 30,
                     file: StaticString = #filePath, line: UInt = #line) {
        let toast = el(app, "toast")
        XCTAssertTrue(toast.soon(timeout), "no message; expected \"\(words)\"", file: file, line: line)
        waitLabel(toast, contains: words, timeout: timeout, file: file, line: line)
    }

    func title(_ app: XCUIApplication, _ words: String, id: String = "screenTitle", timeout: TimeInterval = 30,
               file: StaticString = #filePath, line: UInt = #line) {
        waitLabel(need(app, id, timeout: timeout, file: file, line: line), contains: words, timeout: timeout, file: file, line: line)
    }

    /// Waits for the splash screen to pass.
    func home(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "fabOpen").soon(40), "Home did not appear", file: file, line: line)
    }

    func openFromHome(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        home(app, file: file, line: line)
        tap(app, "docRow-\(name)", file: file, line: line)
    }

    /// Goes to Tools from any of the four main screens.
    func tools(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        tap(app, "nav-Tools", file: file, line: line)
        XCTAssertTrue(el(app, "tool-Scan").soon(20), "Tools did not appear", file: file, line: line)
    }

    /// Chooses a file in the list that stands in for the Files picker.
    func pick(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(el(app, "mockPicker").soon(20), "the file list did not open", file: file, line: line)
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

    /// Taps a field until it has the keyboard: a tap while the list still moves puts the keyboard away again.
    func focus(_ field: XCUIElement) {
        for _ in 0..<4 {
            field.tap()
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline {
                if (field.value(forKey: "hasKeyboardFocus") as? Bool) ?? false { return }
                usleep(200_000)
            }
        }
    }

    /// Replaces the text of a field.
    /// The field must then show exactly these words. On the test Mac typed keys sometimes do not arrive
    /// (the field keeps its text, with the cursor in it), so the typing is done again, at most three times.
    func retype(_ field: XCUIElement, _ words: String, file: StaticString = #filePath, line: UInt = #line) {
        var shown = ""
        var tries = 0
        while tries < 3 {
            focus(field)
            let old = (field.value as? String) ?? ""
            if !old.isEmpty { field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: old.count)) }
            field.typeText(words)
            // Long enough for keys that arrive late: typing again too soon adds the words twice.
            let deadline = Date().addingTimeInterval(15)
            while true {
                shown = ((try? field.snapshot())?.value as? String) ?? ""
                if shown == words { return }
                if Date() >= deadline { break }
                usleep(200_000)
            }
            tries += 1
        }
        XCTFail("typed \"\(words)\" three times, the field shows \"\(shown)\"", file: file, line: line)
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
        if !el(app, "category-PDF").exists { tap(app, "nav-Files", file: file, line: line) }
        var search = el(app, "filesSearch")
        if !(search.exists && search.isHittable) {
            // Back to the top, where the search field is.
            app.swipeDown()
            app.swipeDown()
            search = need(app, "filesSearch", file: file, line: line)
        }
        let clear = el(app, "filesSearchClear")
        if clear.exists { clear.tap() }
        focus(search)
        // Return puts the keyboard away, so the list can be scrolled.
        search.typeText((query ?? name) + "\n")
        let row = el(app, "deviceRow-\(name)")
        // The rows of the folder lie below the recent list.
        if !row.soon(3) || !row.isHittable { reveal(app, row) }
        XCTAssertTrue(row.exists, "\(name) is not in the folder list", file: file, line: line)
        return row
    }

    /// Files screen: opens the row menu of a file.
    func fileMenu(_ app: XCUIApplication, _ name: String, query: String? = nil, file: StaticString = #filePath, line: UInt = #line) {
        _ = findFile(app, name, query: query, file: file, line: line)
        reveal(app, el(app, "deviceMenu-\(name)")).tap()
    }
}
