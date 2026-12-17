import XCTest
import Network
import MoldSignKit
@testable import BridgeNameRouting

/// The built-in browser's route to the bridge by its name (MAC-23, IOS-11): which proxies the pages are given.
/// The relay is real and listens on this machine; the proxies are recorded instead of given to WebKit.
@MainActor
final class BridgeNameRouteTests: XCTestCase {
    private var given: [[ProxyConfiguration]] = []
    private var original: (([ProxyConfiguration]) -> Void)?

    override func setUp() async throws {
        let route = BridgeNameRoute.shared
        original = route.install
        given = []
        route.install = { [weak self] proxies in self?.given.append(proxies) }
    }

    override func tearDown() async throws {
        let route = BridgeNameRoute.shared
        route.stop()
        route.others = []
        if let original { route.install = original }
    }

    private func until(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ done: () -> Bool) async {
        let deadline = Date().addingTimeInterval(10)
        while !done() && Date() < deadline { try? await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), what, file: file, line: line)
    }

    func testTheRelayIsThePagesFirstProxyWhileItListensAndIsGoneAfterStop() async {
        let route = BridgeNameRoute.shared
        route.start()
        await until("the relay listens") { route.port != nil }
        XCTAssertEqual(given.last?.count, 1)

        // Asking again while it listens changes nothing for the pages.
        let changes = given.count
        route.start()
        try? await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(given.count, changes)

        route.stop()
        XCTAssertNil(route.port)
        XCTAssertEqual(given.last?.count, 0)
    }

    func testAnotherProxyComesAfterTheRelayAndStaysWithoutIt() async throws {
        let route = BridgeNameRoute.shared
        let port = try XCTUnwrap(NWEndpoint.Port(rawValue: 8080))
        route.others = [ProxyConfiguration(httpCONNECTProxy: .hostPort(host: "192.0.2.1", port: port))]
        XCTAssertEqual(given.last?.count, 1)

        route.start()
        await until("the relay listens") { route.port != nil }
        XCTAssertEqual(given.last?.count, 2)

        route.stop()
        XCTAssertEqual(given.last?.count, 1)
        route.others = []
        XCTAssertEqual(given.last?.count, 0)
    }

    func testStoppingBeforeTheRelayListensLeavesThePagesAsTheyWere() async {
        let route = BridgeNameRoute.shared
        route.start()
        route.stop()
        try? await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertNil(route.port)
        XCTAssertTrue(given.allSatisfy { $0.isEmpty })
    }

    func testARelayStartedAgainAfterStopListensOnItsOwn() async {
        let route = BridgeNameRoute.shared
        route.start()
        await until("the relay listens") { route.port != nil }
        route.stop()
        route.start()
        await until("the relay listens again") { route.port != nil }
        XCTAssertEqual(given.last?.count, 1)
    }
}
