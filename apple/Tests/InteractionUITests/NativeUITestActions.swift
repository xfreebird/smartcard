import XCTest
import Network

extension XCUIElement {
    /// Avoid XCTest's first polling delay when the control is already present.
    @MainActor
    func waitForPresence(timeout: TimeInterval) -> Bool {
        exists || waitForExistence(timeout: timeout)
    }

    @MainActor
    func activateControl() {
        #if os(macOS)
        click()
        #else
        tap()
        #endif
    }
}

@MainActor
extension XCUIApplication {
    // On iOS, launch restarts the app for the next scenario. CI shuts down the dedicated simulator.
    func finishMockScenario() {
        #if os(macOS)
        terminate()
        #endif
    }

    func workspaceScreenshot() -> XCUIScreenshot {
        #if os(macOS)
        // A menu-bar application's root has no display bounds. Capture its native window.
        return windows.firstMatch.screenshot()
        #else
        return screenshot()
        #endif
    }

    // iOS 26 presents Files at Recents with a location-specific root. The root
    // changes as the user navigates. iOS 27 exposes a stable named container.
    var filePicker: XCUIElement {
        otherElements.matching(NSPredicate(
            format: "identifier == %@ OR label == %@ OR identifier BEGINSWITH %@",
            "Browse View (Picker)", "Browse View (Picker)", "DOC.browsingRoot"
        )).firstMatch
    }
    private var toolbarOverflow: XCUIElement {
        buttons.matching(NSPredicate(format: "identifier IN %@",
            ["TopOverflowBarButtonItem", "OverflowBarButtonItem"])).firstMatch
    }

    func cancelFilePicker() throws {
        try NativeFilePicker(app: self).cancel()
    }

    func openProtection() {
        let direct = buttons["documents.protectFiles"].firstMatch
        if direct.waitForPresence(timeout: 3), direct.isHittable {
            direct.tapWhenReady()
            return
        }
        let overflow = toolbarOverflow
        XCTAssertTrue(overflow.waitForPresence(timeout: 5))
        overflow.tapWhenReady()
        // iPad's native overflow may expose the action title without its identifier.
        // This is the protection action itself, not a submenu.
        let protect = descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "documents.protectFiles", "Protect files")).firstMatch
        protect.tapWhenReady()
    }

    func openHistoryClear() {
        let direct = buttons["documents.clear"].firstMatch
        if direct.waitForPresence(timeout: 3) {
            XCTAssertTrue(direct.isEnabled)
            direct.activateControl()
            return
        }
        #if os(macOS)
        buttons["documents.menu"].firstMatch.tapWhenReady()
        #endif
        #if os(iOS)
        // iPad can move primary toolbar actions into its native overflow menu.
        let overflow = toolbarOverflow
        XCTAssertTrue(overflow.waitForPresence(timeout: 5))
        overflow.activateControl()
        #endif
        let clear = descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR label == %@", "documents.clear", "Clear list")).firstMatch
        XCTAssertTrue(clear.waitForPresence(timeout: 5))
        XCTAssertTrue(clear.isEnabled)
        clear.activateControl()
    }
}

extension XCUIElement {
    @MainActor
    func tapWhenReady(file: StaticString = #filePath, line: UInt = #line) {
        guard waitUntilReady(file: file, line: line) else { return }
        activateControl()
    }

    @MainActor
    func waitUntilReady(file: StaticString = #filePath, line: UInt = #line) -> Bool {
        var previous = CGRect.null
        let ready = NSPredicate { _, _ in
            guard self.exists, self.isEnabled, self.isHittable else { previous = .null; return false }
            // Read geometry once per poll. Each property access crosses the simulator's
            // accessibility service; redundant reads can exhaust the wait on a busy runner.
            let current = self.frame
            guard !current.isEmpty else { previous = .null; return false }
            let stable = current == previous
            previous = current
            return stable
        }
        // Passing the element as the expectation object makes XCTest fetch its full debug
        // description on every poll. The predicate already closes over the element.
        // Take the first observation now instead of waiting for the first one-second
        // XCTest poll. The expectation still requires a second matching visible frame.
        _ = ready.evaluate(with: nil)
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: ready, object: nil)], timeout: 10)
        XCTAssertEqual(result, .completed, "Control must be visible and stable before tapping: \(self)", file: file, line: line)
        return result == .completed
    }
}

#if os(iOS)
@MainActor
extension XCTestCase {
    func waitForValue(_ value: String, on element: XCUIElement) {
        let expected = NSPredicate(format: "value == %@", value)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: expected, object: element)], timeout: 10), .completed)
    }

    func tapSwitch(_ element: XCUIElement) {
        guard element.waitUntilReady() else { return }
        // SwiftUI exposes the entire row. Target the thumb in its current position.
        let inset: CGFloat = element.value as? String == "1" ? 35 : 65
        element.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
            .withOffset(CGVector(dx: -inset, dy: 0)).tap()
    }
}

@MainActor
extension XCUIApplication {
    func selectMainTab(_ title: String) {
        // iPad switches from tab buttons to sidebar cells in wide layouts.
        let choices = descendants(matching: .any).matching(NSPredicate(format: "label == %@", title))
        for _ in 0..<3 {
            if let visible = choices.allElementsBoundByIndex.first(where: { $0.isHittable }) {
                visible.tapWhenReady()
                return
            }
            // Narrow iPads page the native tab strip; Settings can be on its next page.
            let next = buttons["Next Page"]
            let previous = buttons["Previous Page"]
            if next.isHittable { next.tapWhenReady() }
            else if previous.isHittable { previous.tapWhenReady() }
            else {
                // A dismissed sheet briefly hides the native tab strip from accessibility.
                let available = NSPredicate { _, _ in
                    choices.allElementsBoundByIndex.contains { $0.isHittable }
                        || next.isHittable || previous.isHittable
                }
                let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: available, object: self)], timeout: 5)
                if result != .completed { break }
            }
        }
        XCTFail("No visible tab for " + title + "\n" + debugDescription)
    }

    func selectSigningMethod(_ method: String) {
        buttons["signing.method"].tapWhenReady()
        buttons["signing.method." + method].tapWhenReady()
    }

    func openCardDetailsFromGuide() {
        XCTAssertFalse(buttons["sign.cardDetails"].exists)
        buttons["signing.nfc.help"].tapWhenReady()
        let details = buttons["help.cardDetails"]
        for _ in 0..<3 where !details.isHittable { swipeUp() }
        XCTAssertTrue(staticTexts["signing.help.cardProblems"].exists)
        details.tapWhenReady()
    }

    func selectSettingsSigningMethod(_ method: String) {
        let picker = buttons["settings.signingMethod"]
        for _ in 0..<3 where !picker.isHittable { swipeUp() }
        picker.tapWhenReady()
        // Native picker menus may expose the localized option label alone.
        let labels = method == "reader" ? ["Card reader or USB token", "Cititor de carduri sau token USB"] : ["NFC"]
        buttons.matching(NSPredicate(format: "identifier == %@ OR label IN %@",
                                     "settings.method." + method, labels)).firstMatch.tapWhenReady()
    }
}
#endif

extension XCTestCase {
    func localBookmarkFixtureURL() throws -> String {
        // Serve one local document so CI exercises a real WKWebView without contacting a portal.
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: parameters)
        let ready = expectation(description: "Local bookmark fixture is ready")
        let queue = DispatchQueue(label: "md.esemnbun.qa.bookmark-page")
        listener.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        listener.newConnectionHandler = { connection in
            connection.start(queue: queue)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { _, _, _, _ in
                let html = "<html><title>Bookmark fixture</title><body><h1>Local bookmark fixture</h1></body></html>"
                let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(html.utf8.count)\r\nConnection: close\r\n\r\n" + html
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: queue)
        wait(for: [ready], timeout: 10)
        addTeardownBlock { listener.cancel() }
        return "http://127.0.0.1:\(try XCTUnwrap(listener.port).rawValue)/saved-page"
    }
}
