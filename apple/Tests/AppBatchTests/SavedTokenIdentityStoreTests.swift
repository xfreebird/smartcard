import XCTest
@testable import AppBatch

final class SavedTokenIdentityStoreTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "md.esemnbun.qa.token-store." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testMetadataRequiresMatchingCertificateFamilyRoleAndProtectedItem() {
        let defaults = defaults(), store = SavedTokenIdentityStore(defaults: defaults)
        let der = Data([1, 2, 3])
        let user = SavedTokenIdentityStore.Entry(certificateDER: der, family: .idPrime, signaturePIN: false)
        let signature = SavedTokenIdentityStore.Entry(certificateDER: der, family: .idPrime, signaturePIN: true)
        let ePass = SavedTokenIdentityStore.Entry(certificateDER: der, family: .ePass2003, signaturePIN: false)
        for entry in [user, signature, ePass] { XCTAssertTrue(store.remember(entry)) }
        XCTAssertEqual(Set(store.entries(hasPIN: { _ in true }).map(\.id)), Set([user.id, signature.id, ePass.id]))
        XCTAssertEqual(store.entries(hasPIN: { $0 == signature.id }), [signature])
        let checked = SavedTokenIdentityStore.Entry(certificateDER: der, family: .idPrime, signaturePIN: false, verified: true)
        XCTAssertEqual(checked.id, user.id, "A successful check never changes the credential binding")
        XCTAssertTrue(store.remember(checked))
        XCTAssertEqual(store.entries(hasPIN: { $0 == user.id }), [checked])
        XCTAssertTrue(store.entries(hasPIN: { _ in false }).isEmpty)
        XCTAssertTrue(store.remove(account: signature.id))
        XCTAssertEqual(Set(store.entries(hasPIN: { _ in true }).map(\.id)), Set([user.id, ePass.id]))
        XCTAssertNil(defaults.object(forKey: "registeredCardCertificates.v2"), "Tokens never enter the NFC/eID store")
    }

    func testTamperedMetadataAndUnsupportedRoleAreNotRestored() {
        let defaults = defaults(), store = SavedTokenIdentityStore(defaults: defaults)
        let entry = SavedTokenIdentityStore.Entry(certificateDER: Data([1]), family: .idPrime, signaturePIN: false)
        XCTAssertTrue(store.remember(entry))
        let key = "savedNativeTokenCertificates.v1"
        for mutation in [
            ["certificate": Data([2]), "family": "idprime", "signaturePIN": false],
            ["certificate": Data([1]), "family": "epass2003", "signaturePIN": false],
            ["certificate": Data([1]), "family": "idprime", "signaturePIN": true],
            ["certificate": Data([1]), "family": "safenet-etoken-java", "signaturePIN": false]
        ] as [[String: Any]] {
            defaults.set([entry.id: mutation], forKey: key)
            XCTAssertTrue(store.entries(hasPIN: { _ in true }).isEmpty)
        }
        XCTAssertFalse(store.remember(.init(certificateDER: Data([1]), family: .ePass2003, signaturePIN: true)))
    }
}
