import XCTest
@testable import MainWindowPolicy

final class LaunchWindowPolicyTests: XCTestCase {
    func testTheSettingIsOffUntilTheUserTurnsItOn() {
        XCTAssertFalse(LaunchWindowPolicy.showsAtLaunchDefault)
        XCTAssertEqual(LaunchWindowPolicy.showsAtLaunchKey, "showWindowAtLaunch")
    }

    func testAPlainStartStaysInTheMenuBarByDefault() {
        XCTAssertFalse(LaunchWindowPolicy.showsMainWindow(
            firstRun: false, showsAtLaunch: LaunchWindowPolicy.showsAtLaunchDefault, atSignIn: false))
    }

    func testAPlainStartShowsTheWindowWhenTheSettingIsOn() {
        XCTAssertTrue(LaunchWindowPolicy.showsMainWindow(firstRun: false, showsAtLaunch: true, atSignIn: false))
    }

    func testAStartAtSignInStaysInTheMenuBarWhateverTheSetting() {
        for showsAtLaunch in [false, true] {
            XCTAssertFalse(LaunchWindowPolicy.showsMainWindow(firstRun: false, showsAtLaunch: showsAtLaunch, atSignIn: true))
        }
    }

    func testTheFirstRunShowsTheWindowWhateverTheSettingAndTheStart() {
        for showsAtLaunch in [false, true] {
            for atSignIn in [false, true] {
                XCTAssertTrue(LaunchWindowPolicy.showsMainWindow(firstRun: true, showsAtLaunch: showsAtLaunch, atSignIn: atSignIn))
            }
        }
    }
}
