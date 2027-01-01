import XCTest

/// The home screen is longer than the display: these bring a button into view the way a finger does.
extension XCTestCase {
    /// Moves the page by about a third of the screen; positive goes further down the page.
    private func scroll(_ app: XCUIApplication, down: Bool) {
        let low = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.68))
        let high = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.34))
        (down ? low : high).press(forDuration: 0.05, thenDragTo: down ? high : low, withVelocity: .slow, thenHoldForDuration: 0.3)
        Thread.sleep(forTimeInterval: 0.4)
    }

    /// The part of the screen that no bar covers.
    private func room(_ app: XCUIApplication) -> ClosedRange<CGFloat> {
        let bar = app.buttons["importButton"]
        // The Tools screen lies over the bar of the home screen, which still exists behind it.
        let covered = app.buttons["toolsClose"].exists
        let bottom = bar.exists && !covered ? bar.frame.minY - 22 : app.frame.maxY - 40
        return 100...max(101, bottom)
    }

    private func inView(_ app: XCUIApplication, _ el: XCUIElement) -> Bool {
        el.exists && el.frame.height > 1 && room(app).contains(el.frame.midY)
    }

    /// Scrolls until the element is in view. It looks further down first, then back up.
    @discardableResult
    func reveal(_ app: XCUIApplication, _ el: XCUIElement) -> Bool {
        if inView(app, el) { return true }
        _ = el.waitForExistence(timeout: 3)
        var tries = 0
        while !inView(app, el) && tries < 6 {
            if el.exists && el.frame.midY < room(app).lowerBound { break }
            scroll(app, down: true)
            tries += 1
        }
        tries = 0
        while !inView(app, el) && tries < 9 {
            scroll(app, down: false)
            tries += 1
        }
        return inView(app, el)
    }

    /// A button by its identifier, brought into view.
    func shown(_ app: XCUIApplication, _ id: String) -> Bool { reveal(app, app.buttons[id].firstMatch) }

    /// The thumbnail of a PDF in My PDFs, brought into view.
    @discardableResult
    func shownCard(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let card = app.buttons.matching(identifier: "docCard").matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        reveal(app, card)
        return card
    }
}
