import XCTest

/// Each swipe assertion follows one native finger gesture across the card.
@MainActor
final class CardCarouselUITests: XCTestCase {
    private var app: XCUIApplication!
    private let holders = ["Popescu Ion", "Rusu Ana", "Mîndru Ștefan"]
    private var pager: XCUIElement { app.scrollViews["home.card.pager"] }

    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app = XCUIApplication(bundleIdentifier: "md.esemnbun.ios")
        app.launchEnvironment["MSIGN_QA_NO_HARDWARE"] = "1"
        app.launchEnvironment["MSIGN_SCREENSHOT_CAPTURE"] = "1"
        app.launchEnvironment["MSIGN_DEMO_CARDS"] = "3"
        app.launchEnvironment["MSIGN_DEMO_SELECTED"] = "0"
        app.launchEnvironment["MSIGN_DEMO_PREFERENCES_SUITE"] = "md.esemnbun.qa.native-touch.\(UUID())"
        app.launchArguments = ["-appTheme", "light", "-appLanguage", "ro", "-AppleLanguages", "(ro)"]
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    func testNativeSwipeSelectsCenteredCards() throws {
        app.launch()
        selectReader()
        let first = card(0)
        XCTAssertTrue(first.waitForPresence(timeout: 20))
        let center = pager.frame.midX
        XCTAssertEqual(first.frame.midX, center, accuracy: 2)
        attach("01-before-card-1")
        for index in 1...2 {
            swipeCard(forward: true)
            assertPage(index + 1, holder: holders[index])
            let selected = card(index)
            XCTAssertTrue(selected.waitForPresence(timeout: 5))
            XCTAssertTrue(selected.isHittable)
            XCTAssertTrue(selected.isSelected)
            XCTAssertEqual(selected.frame.midX, center, accuracy: 2)
            XCTAssertGreaterThanOrEqual(selected.frame.minX, app.frame.minX)
            XCTAssertLessThanOrEqual(selected.frame.maxX, app.frame.maxX)
            attach("0\(index + 1)-after-card-\(index + 1)")
            proof(index: index + 1, holder: holders[index], frame: selected.frame, initialCenter: center)
        }
    }

    func testSavedCardNeedsInsertionOnlyInReaderMode() {
        app.launchEnvironment["MSIGN_DEMO_CARDS"] = "1"
        app.launchEnvironment["MSIGN_DEMO_SHARED_PINS"] = "1"
        app.launchEnvironment["MSIGN_CAPTURE_METHOD"] = "reader"
        app.launch()
        XCTAssertTrue(pager.waitForPresence(timeout: 20))
        let insert = app.staticTexts["home.card.insert"]
        let options = app.buttons["reader.options"]
        assertPage(1, holder: holders[0])
        XCTAssertTrue(options.waitForPresence(timeout: 5))
        XCTAssertFalse(insert.exists)
        attach("reader-before-swipe-ion-connected")

        swipeCard(forward: true)
        assertPage(2, holder: holders[1])
        XCTAssertTrue(insert.waitForPresence(timeout: 5))
        XCTAssertTrue(insert.isHittable)
        XCTAssertTrue(options.waitForNonExistence(timeout: 5))
        attach("reader-after-swipe-ana-insert-card")

        swipeCard(forward: false)
        assertPage(1, holder: holders[0])
        XCTAssertTrue(options.waitForPresence(timeout: 5))
        XCTAssertTrue(insert.waitForNonExistence(timeout: 5))
        attach("reader-returned-ion-connected")

        app.selectSigningMethod("nfc")
        XCTAssertTrue(options.waitForNonExistence(timeout: 5))
        // NFC starts with “another card” ahead of the two known cards. Reset
        // to that page whether the reader choice carried over or not.
        app.buttons["home.card.page.1"].tapWhenReady()
        assertPage(1)
        attach("nfc-before-swipe-another-card")
        swipeCard(forward: true)
        assertPage(2, holder: holders[0])
        swipeCard(forward: true)
        assertPage(3, holder: holders[1])
        XCTAssertFalse(insert.exists)
        XCTAssertFalse(app.buttons["reader.changePIN"].exists)
        attach("nfc-after-swipe-ana")
    }

    func testInitialSecondCardIsCenteredWithoutGesture() {
        app.launchEnvironment["MSIGN_DEMO_SELECTED"] = "1"
        app.launch()
        selectReader()
        let second = card(1)
        XCTAssertTrue(second.waitForPresence(timeout: 20))
        assertPage(2, holder: holders[1])
        XCTAssertTrue(second.isHittable)
        XCTAssertTrue(second.isSelected)
        XCTAssertEqual(second.frame.midX, pager.frame.midX, accuracy: 2)
        attach("initial-selected-card-2")
    }

    private func selectReader() {
        app.selectSigningMethod("reader")
        XCTAssertTrue(pager.waitForPresence(timeout: 10))
    }

    private func swipeCard(forward: Bool) {
        // Keep the gesture on the card face, clear of the arrows on wide displays.
        let left = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.4))
        let right = pager.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.4))
        (forward ? right : left).press(forDuration: 0.05, thenDragTo: forward ? left : right)
    }

    private func assertPage(_ number: Int, holder: String? = nil) {
        let page = app.buttons["home.card.page.\(number)"]
        let selected = NSPredicate { _, _ in
            guard page.exists, page.isSelected else { return false }
            guard let holder else { return true }
            return (page.value as? String)?.contains(holder) == true
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: nil)], timeout: 8),
                       .completed, "Expected \(holder ?? "another card") selected on page \(number)")
    }

    private func card(_ index: Int) -> XCUIElement {
        return pager.descendants(matching: .any).matching(
            NSPredicate(format: "label BEGINSWITH %@", holders[index] + ", ")
        ).firstMatch
    }

    private func attach(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        // Foldable simulator screenshots may target its inactive outer display. A host-side
        // display capture can synchronize with this checkpoint while the selected page is stable.
        print("MSIGN_UI_CAPTURE " + name)
        Thread.sleep(forTimeInterval: 2)
    }

    private func proof(index: Int, holder: String, frame: CGRect, initialCenter: CGFloat) {
        let data: [String: Any] = ["interaction": "native-finger-swipe", "selectedIndex": index,
            "holder": holder, "centerX": Double(frame.midX), "initialCenterX": Double(initialCenter),
            "width": Double(frame.width), "height": Double(frame.height),
            "pinEntered": false, "hardwareAccess": false]
        if let json = try? JSONSerialization.data(withJSONObject: data, options: [.sortedKeys]) {
            print("MSIGN_UI_SWIPE_PROOF " + String(decoding: json, as: UTF8.self))
        }
    }
}
