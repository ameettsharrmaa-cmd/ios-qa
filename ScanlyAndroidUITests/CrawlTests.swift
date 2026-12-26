import XCTest

/// Walks through the whole app by itself: on every screen it taps every button, switch, menu and field it has not
/// tapped there before, and writes down what happened. Copied into an app's UI tests by push-ci.sh (CRAWL=1).
/// It only uses the app's own sample data and never fills in anything outside the app.
final class CrawlTests: XCTestCase {
    private static let base: [String] = ["-resetData", "-mockPlans", "-sampleScan", "-skipOnboarding", "-noExternal"]
    private static let sample: [String] = ["-sampleData"]
    private static let budget: TimeInterval = 800

    func testFreeWithData() { crawl("free", Self.base + Self.sample) }
    func testFreeEmpty() { crawl("empty", Self.base) }
    func testProWithData() { crawl("pro", Self.base + Self.sample + ["-forcePro"]) }

    /// A control can go away between looking at it and tapping it (Stop, when the answer is ready). That is not a fault.
    override func record(_ issue: XCTIssue) {
        let t = issue.compactDescription
        if ["Failed to get matching snapshot", "No matches found", "has keyboard focus", "Failed to terminate", "no longer valid after interruption", "Failed to determine hittability"].contains(where: t.contains) { print("CRAWL|\(mode)|GONE \(t.prefix(150))"); return }
        super.record(issue)
    }

    // MARK: Model

    private struct Item: Hashable {
        let type: UInt, id: String, label: String, key: String
        static func == (a: Item, b: Item) -> Bool { a.key == b.key }
        func hash(into hasher: inout Hasher) { hasher.combine(key) }
    }

    private struct Screen {
        var name = "", sig = "", text = ""
        var items: [Item] = []
        var system: String?
        var keyboard = false
    }

    private var app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var mode = "", lines: [String] = [], deadline = Date(), shots = 0
    private var done: [String: Set<String>] = [:]          // screen -> tapped keys
    private var places: [String: Set<String>] = [:]        // key -> screens where it was tapped
    private var known: [String: [Item]] = [:]
    private var names: [String: String] = [:]
    private var edges: [String: [(Item, String)]] = [:]
    private var enabledEver: Set<String> = [], disabledSeen: [String: String] = [:]
    private var odd: Set<String> = []
    private var again: [String: Int] = [:]                 // key -> times it led to another page of the same screen

    private static let closers = ["cancel", "close", "done", "back", "not now", "no thanks", "maybe later", "dismiss", "skip", "ok", "xmark"]
    private static func isCloser(_ i: Item) -> Bool {
        let l = i.label.lowercased(), d = i.id.lowercased()
        return closers.contains(l) || closers.contains { d.hasPrefix($0) || d.hasSuffix($0 + "button") }
    }

    private func log(_ s: String) { lines.append(s); print("CRAWL|\(mode)|\(s)") }

    private func plain(_ s: String) -> String {
        String(s.replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression).prefix(60))
            .replacingOccurrences(of: "\n", with: " ")
    }

    // MARK: Reading the screen

    private func read() -> Screen? {
        guard app.state == .runningForeground, let root = try? app.snapshot() else { return nil }
        var s = Screen(), titles: [String] = [], perID: [String: Int] = [:], seen: Set<String> = [], text = ""
        let window = root.frame
        func walk(_ e: XCUIElementSnapshot) {
            if e.elementType == .keyboard { s.keyboard = true; return }
            if e.elementType == .statusBar { return }
            let f = e.frame
            text += "\(e.elementType.rawValue)|\(e.identifier)|\(e.label)|\(e.value ?? "")|\(e.isSelected)|\(e.isEnabled)|\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width)),\(Int(f.height))\n"
            if e.elementType == .navigationBar, !e.identifier.isEmpty { titles.append(e.identifier) }
            if ["ActivityListView", "FullDocumentManagerViewControllerNavigationBar", "PXGGridLayout-Group"].contains(e.identifier)
                || e.identifier.hasPrefix("SFSafari") || e.identifier.hasPrefix("com.apple.") { s.system = s.system ?? e.identifier }
            switch e.elementType {
            case .button, .switch, .toggle, .textField, .secureTextField, .textView, .searchField, .slider, .menuItem, .segmentedControl, .link, .stepper:
                guard e.elementType != .segmentedControl, e.elementType != .stepper, f.width > 1, f.height > 1 else { break }
                let field = [.textField, .secureTextField, .textView, .searchField].contains(e.elementType)
                let label = field ? (e.placeholderValue ?? e.label) : e.label
                let key = "\(e.elementType.rawValue)|\(e.identifier)|\(plain(label))"
                let onScreen = window.contains(CGPoint(x: f.midX, y: f.midY))
                if e.label.isEmpty && e.identifier.isEmpty && !field && onScreen { note("NO NAME", "a control of \(Int(f.width))x\(Int(f.height)) has no name for VoiceOver", titles.last ?? "") }
                if e.elementType == .button && onScreen && (f.width < 28 || f.height < 24) { note("SMALL", "\(e.identifier) \(plain(e.label)) \(Int(f.width))x\(Int(f.height))", "") }
                if onScreen && (f.minX < -2 || f.maxX > window.maxX + 2) && f.width < window.width { note("CUT OFF", "\(e.identifier) \(plain(e.label)) x \(Int(f.minX))-\(Int(f.maxX))", "") }
                if e.isEnabled { enabledEver.insert(key) } else { disabledSeen[key] = titles.last ?? ""; break }
                guard seen.insert(key).inserted else { break }
                let group = e.identifier.isEmpty ? "-" : e.identifier
                perID[group, default: 0] += 1
                if perID[group]! > (e.identifier.isEmpty ? 30 : 6) { break }
                s.items.append(Item(type: e.elementType.rawValue, id: e.identifier, label: e.label, key: key))
            default: break
            }
            for c in e.children { walk(c) }
        }
        walk(root)
        s.text = text
        s.name = titles.last ?? s.items.first(where: { !$0.id.isEmpty })?.id ?? "?"
        // Rows, dates and toasts change by themselves, so a screen is known by its title and its named controls.
        var parts = Set(s.items.filter { !$0.id.isEmpty }.map(\.id))
        if parts.count < 3 { parts.formUnion(s.items.prefix(12).map(\.key)) }
        s.sig = titles.joined(separator: ">") + "#" + parts.sorted().joined(separator: ",")
        return s
    }

    private func note(_ kind: String, _ what: String, _ place: String) {
        if odd.insert(kind + what).inserted { log("\(kind) \(what)\(place.isEmpty ? "" : " on \(place)")") }
    }

    /// Small grey picture without the status bar, to see changes the element tree does not show.
    private func look() -> [UInt8] {
        guard let cg = app.screenshot().image.cgImage else { return [] }
        let w = 48, h = 100
        var px = [UInt8](repeating: 0, count: w * h)
        px.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            c?.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return Array(px.dropFirst(w * 7))
    }

    private func differs(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        a.count != b.count || zip(a, b).contains { abs(Int($0) - Int($1)) > 6 }
    }

    private func pause(_ t: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(t)) }

    // MARK: Acting

    private func element(_ i: Item) -> XCUIElement {
        let q = app.descendants(matching: XCUIElement.ElementType(rawValue: i.type) ?? .any)
        let field = [XCUIElement.ElementType.textField, .secureTextField, .textView, .searchField].contains { $0.rawValue == i.type }
        if field && !i.id.isEmpty { return q.matching(NSPredicate(format: "identifier == %@", i.id)).firstMatch }
        return q.matching(NSPredicate(format: "identifier == %@ AND label == %@", i.id, i.label)).firstMatch
    }

    /// Permission questions belong to iOS. Allowing is what a user who wants the feature does.
    private func answerSystemAlert() {
        let alert = springboard.alerts.firstMatch
        guard alert.exists else { return }
        let buttons = alert.buttons.allElementsBoundByIndex.map(\.label)
        log("IOS ASKS \(plain(alert.label)) \(buttons)")
        let secret = alert.secureTextFields.firstMatch.exists || alert.textFields.firstMatch.exists
        let wanted = secret ? ["Cancel", "Not Now"] : ["Allow While Using App", "Allow Full Access", "Allow", "OK", "Continue"]
        // The keyboard's own dictation belongs to iOS: turning it on leads into iOS screens.
        let hit = buttons.contains("Enable Dictation") ? "Not Now" : wanted.first { buttons.contains($0) } ?? buttons.last
        if let hit { alert.buttons[hit].tap() }
        pause(0.8)
    }

    /// XCTest reports a failure when asked about something without a place on the screen, so that is checked first.
    private func canTap(_ e: XCUIElement) -> Bool {
        guard e.exists else { return false }
        let f = e.frame
        return f.width > 1 && f.height > 1 && f.minX.isFinite && f.minY.isFinite && f.intersects(app.frame) && e.isHittable
    }

    /// Taps one thing. false = it could not be reached on this screen.
    private func act(_ i: Item) -> Bool {
        let e = element(i)
        guard e.exists else { return false }
        var tries = 0
        while !canTap(e) && tries < 7 {
            let f = e.frame, w = app.frame
            if f.midY > w.height * 0.8 { app.swipeUp(velocity: .slow) }
            else if f.midY < w.height * 0.15 { app.swipeDown(velocity: .slow) }
            else if f.midX > w.width { drag(from: 0.8, to: 0.2, y: f.midY) }
            else if f.midX < 0 { drag(from: 0.2, to: 0.8, y: f.midY) }
            else { break }
            tries += 1
            guard e.exists else { return false }
        }
        guard canTap(e) else { return false }
        switch e.elementType {
        case .switch, .toggle: e.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
        case .slider: e.adjust(toNormalizedSliderPosition: 0.7)
        case .textField, .secureTextField, .textView, .searchField:
            e.tap()
            if app.keyboards.firstMatch.waitForExistence(timeout: 2) { app.typeText("Test 12") }
            else { note("NO KEYBOARD", i.key, "") }
        default: e.tap()
        }
        return true
    }

    private func drag(from a: CGFloat, to b: CGFloat, y: CGFloat) {
        let o = app.coordinate(withNormalizedOffset: .zero), w = app.frame.width
        o.withOffset(CGVector(dx: w * a, dy: y)).press(forDuration: 0.05, thenDragTo: o.withOffset(CGVector(dx: w * b, dy: y)))
    }

    private func hideKeyboard() {
        for n in ["Done", "Hide Keyboard", "hideKeyboard", "Dismiss Keyboard", "Hide keyboard"] {
            let b = app.toolbars.buttons[n].firstMatch
            if canTap(b) { b.tap(); return }
        }
        let k = app.keyboards.buttons
        for n in ["Return", "return", "Done", "done", "Search", "search", "Go", "Next"] where k[n].exists { k[n].tap(); break }
        if app.keyboards.firstMatch.exists { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9))) }
    }

    /// Leaves a share sheet or a file or photo picker.
    private func leaveSystemScreen() {
        for n in ["header.closeButton", "Close", "Cancel", "Done"] {
            let b = app.buttons[n].firstMatch
            if canTap(b) { b.tap(); pause(0.8); return }
        }
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.98)))
        pause(0.8)
    }

    private func start() {
        app.terminate(); app.launch(); pause(1.2); answerSystemAlert()
        // A slow machine can still show the launch picture: wait until there is something to tap.
        let limit = Date().addingTimeInterval(30)
        while Date() < limit, read()?.items.isEmpty != false { pause(1); answerSystemAlert() }
    }

    private func snap(_ name: String) {
        guard shots < 60 else { return }
        shots += 1
        let a = XCTAttachment(screenshot: app.screenshot(), quality: .medium)
        a.name = "\(mode)-\(String(format: "%02d", shots))-\(name.prefix(30).replacingOccurrences(of: "/", with: "-"))"
        a.lifetime = .keepAlways
        add(a)
    }

    // MARK: Walking

    private func todo(_ sig: String) -> Item? {
        let open = (known[sig] ?? []).filter { i in
            if done[sig]?.contains(i.key) == true { return false }
            return Self.isCloser(i) || (places[i.key]?.count ?? 0) < 2
        }
        // Things that lead away come last, things never tried anywhere come first.
        return open.first { !Self.isCloser($0) && places[$0.key] == nil } ?? open.first { !Self.isCloser($0) } ?? open.first
    }

    private func route(from sig: String) -> [(Item, String)]? {
        var queue: [(String, [(Item, String)])] = [(sig, [])], seen: Set<String> = [sig]
        while !queue.isEmpty {
            let (at, path) = queue.removeFirst()
            if !path.isEmpty, todo(at) != nil { return path }
            for e in edges[at] ?? [] where seen.insert(e.1).inserted { queue.append((e.1, path + [e])) }
        }
        return nil
    }

    private func settle() -> Screen? {
        answerSystemAlert()
        if app.state == .notRunning { return nil }
        if app.state != .runningForeground { app.activate(); pause(1) }
        guard var s = read() else { return nil }
        if s.keyboard { hideKeyboard(); pause(0.5); s = read() ?? s }
        if let sys = s.system {
            snap("ios-\(sys.prefix(18))")
            for _ in 0..<3 where s.system != nil { leaveSystemScreen(); s = read() ?? s }
            if s.system != nil { start(); guard let again = read() else { return nil }; s = again }
        }
        if names[s.sig] == nil { names[s.sig] = s.name; snap(s.name); log("SCREEN \(names.count) \(s.name) (\(s.items.count) controls)") }
        // Lists load while scrolling, so later visits can add controls.
        var list = known[s.sig] ?? []
        for i in s.items where !list.contains(i) { list.append(i) }
        known[s.sig] = list
        return s
    }

    private func crawl(_ mode: String, _ args: [String]) {
        self.mode = mode
        continueAfterFailure = true
        executionTimeAllowance = 1200 // the walk plus its last steps; the usual limit is 15 minutes
        app = XCUIApplication()
        app.launchArguments += args
        deadline = Date().addingTimeInterval(Self.budget)
        start()
        var here = settle(), restarts = 0, taps = 0, dead = 0, crashes = 0, follow = 0, finished = false
        while Date() < deadline {
            guard let s = here else {
                if restarts > 40 { break }
                restarts += 1; start(); here = settle(); continue
            }
            var step = todo(s.sig), expected: String?
            if step == nil {
                if let path = route(from: s.sig) { step = path[0].0; expected = path[0].1 }
                else {
                    // Nothing left from here. From the first screen that means the app is done.
                    if restarts > 40 { break }
                    restarts += 1; start(); here = settle()
                    if let h = here, todo(h.sig) == nil, route(from: h.sig) == nil { finished = true; break }
                    continue
                }
            }
            guard let i = step else { continue }
            let before = read()?.text ?? s.text, picture = look()
            let from = Date()
            let reached = act(i)
            let took = Date().timeIntervalSince(from)
            done[s.sig, default: []].insert(i.key)
            guard reached else {
                edges[s.sig]?.removeAll { $0.0 == i }
                if expected == nil { log("NOT REACHABLE \(i.key) on \(s.name)") }
                here = settle(); continue
            }
            if expected == nil { places[i.key, default: []].insert(s.sig); taps += 1 }
            pause(0.5)
            if app.state == .notRunning || app.state == .unknown {
                crashes += 1
                log("CRASH after \(i.key) on \(s.name)")
                XCTFail("The app closed after tapping \(i.key) on \(s.name)")
                edges[s.sig]?.removeAll { $0.0 == i }
                here = nil; continue
            }
            if app.state != .runningForeground {
                log("LEFT THE APP after \(i.key) on \(s.name)")
                app.activate(); pause(1); here = settle(); continue
            }
            var after = read()
            if after?.text == before && !differs(picture, look()) && !springboard.alerts.firstMatch.exists {
                pause(2)
                after = read()
                if after?.text == before && !differs(picture, look()) && !springboard.alerts.firstMatch.exists {
                    if expected == nil {
                        dead += 1
                        log("NOTHING HAPPENED \(i.key) on \(s.name)")
                        if dead <= 12 { snap("dead-\(i.id.isEmpty ? i.label : i.id)") }
                    }
                } else { log("LATE more than 0.5 s: \(i.key) on \(s.name)") }
            }
            if took > 6 { log("SLOW \(String(format: "%.1f", took)) s \(i.key) on \(s.name)") }
            here = settle()
            if let h = here {
                // Welcome pages share one "Next" button: the screen looks the same but its text changed. Press on.
                let next = ["next", "continue", "get started"].contains { i.id.lowercased().contains($0) || i.label.lowercased().contains($0) }
                let turned = next && h.sig == s.sig && h.text != s.text
                if turned && expected == nil && again[i.key, default: 0] < 10 { again[i.key, default: 0] += 1; done[s.sig]?.remove(i.key) }
                if turned && expected != nil { follow += 1 } else { follow = 0 }
                if let expected, h.sig != expected, !turned || follow > 10 { edges[s.sig]?.removeAll { $0.0 == i } }
                if h.sig != s.sig, !(edges[s.sig] ?? []).contains(where: { $0.0 == i }) { edges[s.sig, default: []].append((i, h.sig)) }
            }
        }
        for (k, place) in disabledSeen.sorted(by: { $0.key < $1.key }) where !enabledEver.contains(k) { log("ALWAYS GREY \(k) on \(place)") }
        for (sig, list) in known {
            for i in list where done[sig]?.contains(i.key) != true && places[i.key] == nil { log("NOT TRIED \(i.key) on \(names[sig] ?? "?")") }
        }
        log("END \(finished ? "everything tried" : "time is up"): \(names.count) screens, \(taps) controls, \(dead) without effect, \(crashes) crashes, \(restarts) restarts")
        let report = XCTAttachment(string: lines.joined(separator: "\n"))
        report.name = "crawl-\(mode)"
        report.lifetime = .keepAlways
        add(report)
        XCTAssertGreaterThan(names.count, 1, "The walk never left the first screen")
    }
}
