import XCTest

@MainActor
final class DemoModeUITests: XCTestCase {
    func testDemoRequiresDisclaimerPersistsAndSharesSampleWithoutHardware() throws {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment["MSIGN_QA_NO_HARDWARE"] = "1"
        app.launchEnvironment["MSIGN_DEMO_PREFERENCES_SUITE"] = "md.esemnbun.qa.user-demo.\(UUID().uuidString)"
        app.launchArguments = ["-AppleLanguages", "(en)", "-appLanguage", "en"]
        app.launch()
        navigate("Settings", in: app)
        let toggle = demoToggle(in: app)
        XCTAssertEqual(toggle.value as? String, "0")
        XCTAssertTrue(toggle.isEnabled)
        print("DEMO_SWITCH_FRAME \(toggle.frame)")
        tapSwitch(toggle)
        let accept = app.buttons["Use demo mode"]
        if !accept.waitForPresence(timeout: 3), toggle.value as? String == "0" {
            tapSwitch(toggle)
        }
        XCTAssertTrue(accept.waitForPresence(timeout: 5), "A disclaimer must precede activation")
        attach(app, "01-enable-disclaimer")
        accept.tapWhenReady()
        waitForValue("1", on: toggle)
        navigate("Sign", in: app)
        XCTAssertTrue(app.buttons["sign.submit"].waitForPresence(timeout: 10))
        let expand = app.buttons["sign.expandBatch"]
        if expand.exists && !app.buttons["sign.options.contract.pdf"].exists { expand.tap() }
        XCTAssertTrue(app.buttons["sign.options.contract.pdf"].waitForPresence(timeout: 5))
        attach(app, "02-demo-ready")
        app.buttons["sign.submit"].tap()
        XCTAssertTrue(app.staticTexts["Sample created"].firstMatch.waitForPresence(timeout: 10))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists, "Simulation must not request a real PIN")
        XCTAssertFalse(app.staticTexts["Sample document — not a valid electronic signature"].exists)
        attach(app, "03-demo-completed")
        let share = app.buttons["Share"].firstMatch
        XCTAssertTrue(share.exists)
        share.tap()
        let nativeShare = app.otherElements["ActivityListView"].firstMatch
        let shareList = nativeShare.waitForPresence(timeout: 8)
        let shareMarker = shareList ? nativeShare : app.buttons.matching(
            NSPredicate(format: "label IN %@", ["Copy", "Save to Files"])).firstMatch
        XCTAssertTrue(shareMarker.exists, "The native share sheet must actually appear before capturing it")
        attach(app, "04-share-sample")
        // Relaunching under the remote share sheet stalled XCTest's termination of the app on CI.
        dismissShareSheet(shareMarker, in: app)
        navigate("Verify", in: app)
        app.buttons["verify.sample"].tapWhenReady()
        XCTAssertTrue(app.staticTexts["Demo verification — simulated result"].waitForPresence(timeout: 8))
        XCTAssertTrue(app.staticTexts["No document or signature was verified."].exists)
        navigate("Browser", in: app)
        let offline = NSPredicate(format: "label CONTAINS %@", "Browser unavailable")
        XCTAssertTrue(app.descendants(matching: .any).matching(offline).firstMatch.waitForPresence(timeout: 8))
        // XCTest restarts the app on launch, preserving the fixture's preferences.
        app.launch()
        XCTAssertTrue(app.buttons["sign.submit"].waitForPresence(timeout: 10))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        attach(app, "05-persisted-demo")
        navigate("Settings", in: app)
        let persisted = demoToggle(in: app)
        XCTAssertEqual(persisted.value as? String, "1")
        attach(app, "05a-before-demo-disable")
        tapSwitch(persisted)
        let disabled = NSPredicate(format: "value == %@", "0")
        if XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: disabled, object: persisted)], timeout: 3) != .completed,
           persisted.value as? String == "1" {
            tapSwitch(persisted)
        }
        waitForValue("0", on: persisted)
        navigate("Sign", in: app)
        XCTAssertTrue(app.buttons["sign.pickFiles"].waitForPresence(timeout: 5))
        XCTAssertFalse(app.buttons["sign.submit"].exists)
        assertNoDemoWording(in: app)
        attach(app, "06-return-to-live-mock")
        navigate("Verify", in: app)
        XCTAssertTrue(app.buttons["verify.pickFiles"].waitForPresence(timeout: 8))
        assertNoDemoWording(in: app)
        navigate("Browser", in: app)
        assertNoDemoWording(in: app)
        // The simulated output stayed in the demo library; the live documents never list it.
        navigate("Documents", in: app)
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'DEMO-result'")).firstMatch
            .waitForPresence(timeout: 2))
        assertNoDemoWording(in: app)
        attach(app, "07-live-documents")
    }

    private func dismissShareSheet(_ marker: XCUIElement, in app: XCUIApplication) {
        // A compact share sheet can expose both Close and PopoverDismissRegion.
        // Its thin uncovered strip may be entirely inside the system status bar.
        let closeButtons = app.buttons.matching(NSPredicate(format: "label == %@", "Close"))
        if let close = closeButtons.allElementsBoundByIndex.first(where: { $0.isHittable }) {
            close.tapWhenReady()
        } else {
            let sheet = app.otherElements["ActivityListView"].firstMatch
            let outside = app.otherElements["PopoverDismissRegion"].firstMatch
            if sheet.exists, outside.exists {
                let region = outside.frame
                let panel = sheet.frame.insetBy(dx: -12, dy: -12)
                let safe = app.frame.insetBy(dx: 24, dy: 76)
                let offsets = [CGVector(dx: 0.10, dy: 0.5), CGVector(dx: 0.90, dy: 0.5),
                               CGVector(dx: 0.5, dy: 0.16), CGVector(dx: 0.5, dy: 0.84)]
                if let point = offsets.first(where: { offset in
                    let target = CGPoint(x: region.minX + region.width * offset.dx,
                                         y: region.minY + region.height * offset.dy)
                    return safe.contains(target) && !panel.contains(target)
                }) {
                    outside.coordinate(withNormalizedOffset: point).tap()
                }
            }
            if !marker.waitForNonExistence(timeout: 2), sheet.exists { sheet.swipeDown() }
        }
        XCTAssertTrue(marker.waitForNonExistence(timeout: 10), "The native share sheet must close before navigating")
    }

    /// Simulated results and the offline browser must disappear on returning to live mode.
    private func assertNoDemoWording(in app: XCUIApplication) {
        let demoOnly = NSPredicate(format: "label CONTAINS[c] 'fictional' OR label CONTAINS[c] 'Sample document' OR label CONTAINS[c] 'Demo signing' OR label CONTAINS[c] 'Demo mode' OR label CONTAINS[c] 'Sample created' OR label CONTAINS[c] 'Browser unavailable' OR label CONTAINS[c] 'Demo verification'")
        XCTAssertFalse(app.descendants(matching: .any).matching(demoOnly).firstMatch.exists, app.debugDescription)
    }

    private func navigate(_ title: String, in app: XCUIApplication) {
        app.selectMainTab(title)
    }

    private func demoToggle(in app: XCUIApplication) -> XCUIElement {
        let toggle = app.switches["settings.demoMode"]
        let form = app.collectionViews.firstMatch
        XCTAssertTrue(form.waitForPresence(timeout: 10))
        for _ in 0..<6 where !toggle.exists || !toggle.isHittable {
            form.swipeUp()
        }
        XCTAssertTrue(toggle.waitForPresence(timeout: 5), app.debugDescription)
        XCTAssertTrue(toggle.isHittable)
        return toggle
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
