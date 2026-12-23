import XCTest
@testable import MainWindowPolicy

final class DockPresencePolicyTests: XCTestCase {
    private let open = AppWindowState(isOrderedIn: true, isMiniaturized: false, canBecomeMain: true, isStandardWindow: true)
    /// AppKit's answers for a miniaturized window: not ordered in, and so unable to become main.
    private let miniaturized = AppWindowState(isOrderedIn: false, isMiniaturized: true, canBecomeMain: false,
                                              isStandardWindow: true)
    /// A closed SwiftUI `Window` stays in `NSApp.windows`.
    private let closed = AppWindowState(isOrderedIn: false, isMiniaturized: false, canBecomeMain: false,
                                        isStandardWindow: true)
    private let menuBarItem = AppWindowState(isOrderedIn: true, isMiniaturized: false, canBecomeMain: false,
                                             isStandardWindow: false)

    func testAnOpenWindowKeepsTheAppInTheDock() {
        XCTAssertEqual(DockPresencePolicy.presence(windows: [menuBarItem, open], pendingRequest: false), .dock)
    }

    func testAMiniaturizedWindowKeepsTheAppInTheDock() {
        XCTAssertTrue(DockPresencePolicy.keepsAppInDock(miniaturized))
        XCTAssertEqual(DockPresencePolicy.presence(windows: [menuBarItem, miniaturized], pendingRequest: false), .dock)
        XCTAssertEqual(DockPresencePolicy.presence(windows: [closed, miniaturized], pendingRequest: false), .dock)
    }

    func testTheAppLeavesTheDockWhenItsLastWindowCloses() {
        var closing = open
        closing.isClosing = true
        var closingFromTheDock = miniaturized
        closingFromTheDock.isClosing = true
        for windows in [[closing], [closingFromTheDock], [closed], [menuBarItem], []] {
            XCTAssertEqual(DockPresencePolicy.presence(windows: [menuBarItem] + windows, pendingRequest: false), .menuBarOnly)
        }
        XCTAssertEqual(DockPresencePolicy.presence(windows: [closing, miniaturized], pendingRequest: false), .dock)
    }

    func testWindowsThatAreNotTheAppsOwnNeverCount() {
        var panel = open
        panel.isStandardWindow = false
        var miniaturizedPanel = miniaturized
        miniaturizedPanel.isStandardWindow = false
        var unableToBecomeMain = open
        unableToBecomeMain.canBecomeMain = false
        for window in [panel, miniaturizedPanel, unableToBecomeMain, menuBarItem] {
            XCTAssertFalse(DockPresencePolicy.keepsAppInDock(window))
        }
    }

    func testARequestedWindowKeepsTheAppInTheDockUntilItArrives() {
        XCTAssertEqual(DockPresencePolicy.presence(windows: [menuBarItem], pendingRequest: true), .dock)
        XCTAssertEqual(DockPresencePolicy.presence(windows: [], pendingRequest: true), .dock)
    }
}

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
