import XCTest
import MoldSignKit
@testable import BridgeNameNotice

/// The Mac's notice for browsers outside the app (MAC-24), with the network's answers given by the test.
@MainActor
final class BridgeNameWatchTests: XCTestCase {
    /// Counts lookups from any thread and can hold one until the test lets go.
    private final class Network: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        private var answers: [String: [String]]
        let hold: DispatchSemaphore?

        init(_ answers: [String: [String]], held: Bool = false) {
            self.answers = answers
            hold = held ? DispatchSemaphore(value: 0) : nil
        }
        var asked: [String] { lock.withLock { names } }
        func answer(_ name: String, _ addresses: [String]?) { lock.withLock { answers[name] = addresses } }
        var resolver: BridgeNameCheck.Resolver {
            { name in
                self.lock.withLock { self.names.append(name) }
                self.hold?.wait()
                return self.lock.withLock { self.answers[name] }
            }
        }
    }

    private let elsewhere = [BridgeNameCheck.controlHost: ["185.108.181.18"]]

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !done() && Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what, file: file, line: line)
    }

    func testARouterThatDropsTheNameIsReported() async {
        let network = Network(elsewhere)
        let watch = BridgeNameWatch(resolver: network.resolver)
        XCTAssertFalse(watch.blocked)
        watch.start()
        await until("the notice appears") { watch.blocked }
        XCTAssertFalse(watch.checking)
        XCTAssertEqual(Set(network.asked), [BridgeNameCheck.host, BridgeNameCheck.controlHost])
        watch.stop()
    }

    func testANameThatLeadsToThisMacSaysNothing() async {
        let network = Network([BridgeNameCheck.host: ["127.0.0.1"]])
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.start()
        await until("a check ran") { !network.asked.isEmpty && !watch.checking }
        XCTAssertFalse(watch.blocked)
        // The other name is asked only when the bridge's has no answer.
        XCTAssertFalse(network.asked.contains(BridgeNameCheck.controlHost))
        watch.stop()
    }

    func testNoNetworkAtAllSaysNothingAboutTheRouter() async {
        let network = Network([:])
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.start()
        await until("a check ran") { network.asked.contains(BridgeNameCheck.controlHost) && !watch.checking }
        XCTAssertFalse(watch.blocked)
        watch.stop()
    }

    func testCheckingAgainAfterTheFixTakesTheNoticeAway() async {
        let network = Network(elsewhere)
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.start()
        await until("the notice appears") { watch.blocked }
        // The hosts line or the router's exception.
        network.answer(BridgeNameCheck.host, ["127.0.0.1"])
        watch.start() // the bridge reports running again: a check, not a second monitor
        await until("the notice goes away") { !watch.blocked && !watch.checking }
        watch.stop()
    }

    func testStoppingTheBridgeClearsTheNoticeAndEndsTheChecks() async {
        let network = Network(elsewhere)
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.start()
        await until("the notice appears") { watch.blocked }
        watch.stop()
        XCTAssertFalse(watch.blocked)
        XCTAssertFalse(watch.checking)
        let asked = network.asked.count
        watch.check()
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(network.asked.count, asked)
        XCTAssertFalse(watch.blocked)
    }

    func testAnAnswerThatArrivesAfterTheBridgeStoppedIsDropped() async {
        let network = Network(elsewhere, held: true)
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.start()
        await until("the lookup started") { !network.asked.isEmpty }
        XCTAssertTrue(watch.checking)
        watch.stop()
        for _ in 0..<8 { network.hold?.signal() }
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(watch.blocked)
        XCTAssertFalse(watch.checking)
    }

    func testAPreviewShowsTheNoticeWithoutAskingTheNetwork() async {
        let network = Network([BridgeNameCheck.host: ["127.0.0.1"]])
        let watch = BridgeNameWatch(resolver: network.resolver)
        watch.showFixture(blocked: true)
        XCTAssertTrue(watch.blocked)
        watch.start()
        watch.check()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(watch.blocked)
        XCTAssertTrue(network.asked.isEmpty)
        watch.stop()
    }

    func testSettingsOpenAtGeneralUnlessTheNoticeAsksForTheBrowserTab() {
        let selection = SettingsSelection()
        XCTAssertEqual(selection.tab, .general)
        selection.tab = .browser
        XCTAssertEqual(selection.tab, .browser)
    }
}
