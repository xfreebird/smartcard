import XCTest

/// The screen runners must never read a developer's cards or preferences.
final class ScreenEnvironmentTests: XCTestCase {
    func testIsolatedStoresAndMockHardware() throws {
        let env = ProcessInfo.processInfo.environment
        XCTAssertEqual(env["MSIGN_QA_NO_HARDWARE"], "1")
        XCTAssertEqual(env["MSIGN_DEMO_CARDS"], "2")
        let suite = try XCTUnwrap(env["MSIGN_DEMO_PREFERENCES_SUITE"])
        XCTAssertTrue(suite.hasPrefix("md.esemnbun.qa."))
        XCTAssertFalse(AppPreferencesStore.defaults === UserDefaults.standard)
    }
}
