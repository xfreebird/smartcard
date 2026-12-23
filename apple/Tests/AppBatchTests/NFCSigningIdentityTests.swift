import XCTest
@testable import AppBatch

final class NFCSigningIdentityTests: XCTestCase {
    func testForgettingDefaultThenAnotherCardFollowsSoleRemainingCardUnlessExplicitlyOptedOut() {
        var choice = NFCCardChoice<String>.selected("A")
        choice.forgotCard(selected: true, hasRemainingCards: true, wasDefault: true)
        XCTAssertNil(choice.resolved(defaultCard: nil))
        choice.forgotCard(selected: false, hasRemainingCards: true)
        XCTAssertEqual(choice.resolved(defaultCard: "C"), "C")

        choice = .another
        choice.forgotCard(selected: false, hasRemainingCards: true, wasDefault: true)
        choice.forgotCard(selected: false, hasRemainingCards: true)
        XCTAssertNil(choice.resolved(defaultCard: "C"))
    }

    func testEmptyMethodSwitchStillUsesFirstSavedCardAndForgettingLastAllowsNewDefault() {
        var choice = NFCCardChoice<String>.automatic
        choice.switchFromReader(nil)
        XCTAssertNil(choice.resolved(defaultCard: nil))
        XCTAssertEqual(choice.resolved(defaultCard: "first"), "first")
        choice.forgotCard(selected: true, hasRemainingCards: false)
        XCTAssertNil(choice.resolved(defaultCard: nil))
        XCTAssertEqual(choice.resolved(defaultCard: "new"), "new")
    }

    func testExplicitChoiceWinsOverDefaultAndReaderUntilLastCardIsRemoved() {
        var choice = NFCCardChoice<String>.automatic
        choice.switchFromReader("reader")
        XCTAssertEqual(choice.resolved(defaultCard: "first"), "reader")
        choice = .selected("other")
        choice.switchFromReader("reader")
        XCTAssertEqual(choice.resolved(defaultCard: "first"), "other")
        choice.forgotCard(selected: false, hasRemainingCards: true)
        XCTAssertEqual(choice.resolved(defaultCard: nil), "other")
        choice.forgotCard(selected: true, hasRemainingCards: true)
        choice.switchFromReader("first")
        XCTAssertNil(choice.resolved(defaultCard: "first"))
        choice.forgotCard(selected: false, hasRemainingCards: false)
        XCTAssertEqual(choice.resolved(defaultCard: "new"), "new")
    }

    func testNewCardBindsOnceAndCannotChangeBetweenBatchDocuments() {
        let identity = NFCSigningIdentity(expectedCertificate: nil)
        XCTAssertNil(identity.certificateDER)
        XCTAssertTrue(identity.bind(Data([1, 2, 3])))
        XCTAssertTrue(identity.bind(Data([1, 2, 3])))
        XCTAssertFalse(identity.bind(Data([4, 5, 6])))
        XCTAssertEqual(identity.certificateDER, Data([1, 2, 3]))
    }

    func testRememberedCardRejectsDifferentCertificateWithoutReplacingIt() {
        let identity = NFCSigningIdentity(expectedCertificate: Data([1, 2, 3]))
        XCTAssertFalse(identity.bind(Data([1, 2, 4])))
        XCTAssertEqual(identity.certificateDER, Data([1, 2, 3]))
        XCTAssertTrue(identity.bind(Data([1, 2, 3])))
    }
}
