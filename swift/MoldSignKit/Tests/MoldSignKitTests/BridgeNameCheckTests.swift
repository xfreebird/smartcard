import XCTest
@testable import MoldSignKit

final class BridgeNameCheckTests: XCTestCase {
    func testANameThatLeadsHereIsReachableAndTheControlIsNotAsked() {
        var asked = false
        let result = BridgeNameCheck.evaluate(bridge: ["127.0.0.1"], control: { asked = true; return nil })
        XCTAssertEqual(result, .reachable)
        XCTAssertFalse(asked)
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: ["127.0.0.1", "::1"], control: { nil }), .reachable)
    }

    func testANameTheNetworkDropsIsBlockedOnlyWhenOtherNamesResolve() {
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: nil, control: { ["185.108.181.18"] }), .blocked)
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: [], control: { ["185.108.181.18"] }), .blocked)
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: nil, control: { nil }), .unknown)
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: nil, control: { [] }), .unknown)
    }

    func testANameAnsweredWithAnotherComputerIsBlocked() {
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: ["192.168.178.1"], control: { nil }), .blocked)
        XCTAssertEqual(BridgeNameCheck.evaluate(bridge: ["127.0.0.1", "10.0.0.7"], control: { nil }), .blocked)
    }

    func testLoopbackAddresses() {
        for address in ["127.0.0.1", "127.8.9.10", "::1", "::ffff:127.0.0.1"] {
            XCTAssertTrue(BridgeNameCheck.isLoopback(address), address)
        }
        for address in ["192.168.178.1", "0.0.0.0", "128.0.0.1", "::", "::2", "fe80::1", "::ffff:10.0.0.1", "localhost", ""] {
            XCTAssertFalse(BridgeNameCheck.isLoopback(address), address)
        }
    }

    func testTheRunAsksForTheBridgeNameThenTheControl() {
        let blocked = BridgeNameCheck.run(resolver: { $0 == BridgeNameCheck.controlHost ? ["185.108.181.18"] : nil })
        XCTAssertEqual(blocked, .blocked)
        let reachable = BridgeNameCheck.run(resolver: { $0 == BridgeNameCheck.host ? ["127.0.0.1"] : nil })
        XCTAssertEqual(reachable, .reachable)
        XCTAssertEqual(BridgeNameCheck.run(resolver: { _ in nil }), .unknown)
        XCTAssertEqual(BridgeNameCheck.hostsLine, "127.0.0.1 localhost.cts.md")
    }

    func testTheSystemResolverReadsTheHostsFile() throws {
        let addresses = try XCTUnwrap(BridgeNameCheck.systemResolver("localhost"))
        XCTAssertFalse(addresses.isEmpty)
        XCTAssertTrue(addresses.allSatisfy(BridgeNameCheck.isLoopback), "\(addresses)")
        XCTAssertNil(BridgeNameCheck.systemResolver("no-such-name.invalid"))
    }
}
