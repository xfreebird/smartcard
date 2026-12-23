#if os(macOS)
import XCTest
@testable import DesignSystem

final class IdentityDisplayPrivacyTests: XCTestCase {
    func testApplicationKeepsPortraitDuringInternalWindowAndSheetFocusChanges() {
        XCTAssertTrue(IdentityDisplayPrivacy.isFocused(appActive: true, menuVisible: false, menuKey: false))
        XCTAssertTrue(IdentityDisplayPrivacy.isFocused(appActive: true, menuVisible: true, menuKey: false))
    }

    func testOnlyFocusedVisibleMenuCanStandInForInactiveApplication() {
        XCTAssertTrue(IdentityDisplayPrivacy.isFocused(appActive: false, menuVisible: true, menuKey: true))
        XCTAssertFalse(IdentityDisplayPrivacy.isFocused(appActive: false, menuVisible: true, menuKey: false))
        XCTAssertFalse(IdentityDisplayPrivacy.isFocused(appActive: false, menuVisible: false, menuKey: true))
        XCTAssertFalse(IdentityDisplayPrivacy.isFocused(appActive: false, menuVisible: false, menuKey: false))
    }
}
#endif
