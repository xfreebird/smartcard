import XCTest
@testable import AppBatch

final class PINPersistenceAuthorityTests: XCTestCase {
    func testDeletingAllRevokesANewAccountCapturedBeforePINConfirmation() {
        var authority = PINPersistenceAuthority()
        let account = "token-v1:epass2003:user:" + String(repeating: "a", count: 64)
        let pending = authority.capture(account: account)
        authority.revokeAll()
        XCTAssertFalse(authority.permits(pending, account: account))
        XCTAssertTrue(authority.permits(authority.capture(account: account), account: account),
                      "An explicit new request after deletion gets its own authority")
    }

    func testTargetedDeletionAndExactCredentialBindingRemainSeparate() {
        var authority = PINPersistenceAuthority()
        let digest = String(repeating: "a", count: 64)
        let user = "token-v1:idprime:user:" + digest, signature = "token-v1:idprime:signature:" + digest
        let pending = authority.capture(account: user)
        XCTAssertFalse(authority.permits(pending, account: signature))
        authority.revoke(account: signature)
        XCTAssertTrue(authority.permits(pending, account: user))
        authority.revoke(account: user)
        XCTAssertFalse(authority.permits(pending, account: user))
    }

    func testDeleteAllAlsoRevokesAnUnidentifiedPendingCard() {
        var authority = PINPersistenceAuthority()
        let pending = authority.capture(account: nil)
        authority.revokeAll()
        XCTAssertFalse(authority.permits(pending, account: "identified-later"))
    }

    func testAFreshUnidentifiedCardCanRememberAfterAnEarlierDeletion() {
        var authority = PINPersistenceAuthority()
        let account = "existing-eid-certificate"
        authority.revoke(account: account)
        let freshRequest = authority.capture(account: nil)
        XCTAssertTrue(authority.permits(freshRequest, account: account))
        authority.revoke(account: account)
        XCTAssertFalse(authority.permits(freshRequest, account: account))
    }
}
