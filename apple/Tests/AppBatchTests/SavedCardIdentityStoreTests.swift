import XCTest
import CryptoKit
@testable import AppBatch

final class SavedCardIdentityStoreTests: XCTestCase {
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "md.esemnbun.qa.saved-card-tests.\(UUID())"
        defaults = UserDefaults(suiteName: suite)!
    }
    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testProfileIsBoundToRegisteredCardAndRemovedWithIt() {
        let store = SavedCardIdentityStore(defaults: defaults)
        let der = Data([1, 2, 3])
        XCTAssertTrue(store.remember(der))
        XCTAssertNil(store.profile(for: der))
        XCTAssertTrue(store.remember(der, profile: .romania))
        XCTAssertEqual(SavedCardIdentityStore(defaults: defaults).profile(for: der), .romania)
        XCTAssertNil(store.profile(for: Data([2, 3, 4])))
        XCTAssertTrue(store.remove(account: SavedCardIdentityStore.account(for: der)))
        XCTAssertTrue(store.remember(der))
        XCTAssertNil(store.profile(for: der))
    }

    func testSigningMethodRestoresBrowserPreferenceAndIgnoresDemoAndUnavailableFallback() {
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertTrue(store.prefersNFC(available: true, demo: false))
        defaults.set(false, forKey: "browserAuthenticationNFC")
        XCTAssertFalse(store.prefersNFC(available: true, demo: false))
        XCTAssertTrue(store.prefersNFC(available: true, demo: true))
        store.saveSigningMethod(nfc: true, available: true, demo: true)
        XCTAssertFalse(store.prefersNFC(available: true, demo: false))
        store.saveSigningMethod(nfc: true, available: true, demo: false)
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertFalse(restored.prefersNFC(available: false, demo: false))
        restored.saveSigningMethod(nfc: false, available: false, demo: false)
        XCTAssertTrue(restored.prefersNFC(available: true, demo: false))
        restored.saveSigningMethod(nfc: false, available: true, demo: false)
        XCTAssertFalse(store.prefersNFC(available: true, demo: false))
    }

    func testExplicitDefaultRequiresExactRegistrationAndSurvivesAdditionalCardsAndRelaunch() {
        let first = Data([1]), second = Data([2]), third = Data([3])
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertTrue(store.remember(first))
        let initial = store.defaultNFCAccount(among: [first])
        XCTAssertFalse(store.setDefaultSigningCard(second))
        XCTAssertEqual(store.defaultNFCAccount(among: [first]), initial)
        XCTAssertTrue(store.remember(second))
        XCTAssertTrue(store.setDefaultSigningCard(second))
        XCTAssertTrue(store.remember(third))
        let restored = SavedCardIdentityStore(defaults: defaults)
        let account = SavedCardIdentityStore.account(for: second)
        XCTAssertEqual(restored.defaultNFCAccount(among: [third, first, second]), account)
        defaults.set([account: third], forKey: "registeredCardCertificates.v2")
        XCTAssertFalse(restored.setDefaultSigningCard(second))
        XCTAssertNil(restored.defaultNFCAccount(among: [third, first, second]))
    }

    func testForgettingDefaultOnlyAdoptsAnUnambiguousRemainingCard() {
        let first = Data([1]), second = Data([2]), third = Data([3])
        let store = SavedCardIdentityStore(defaults: defaults)
        for der in [first, second, third] { XCTAssertTrue(store.remember(der)) }
        XCTAssertTrue(store.setDefaultSigningCard(third))
        XCTAssertTrue(store.remove(account: SavedCardIdentityStore.account(for: third)))
        XCTAssertNil(store.defaultNFCAccount(among: [second, first]))
        XCTAssertTrue(store.setDefaultSigningCard(second))
        XCTAssertTrue(store.remove(account: SavedCardIdentityStore.account(for: second)))
        XCTAssertEqual(store.defaultNFCAccount(among: [first]), SavedCardIdentityStore.account(for: first))
    }

    func testFirstRegistrationRemainsDefaultAcrossAdditionalCardsAndRelaunch() {
        let first = Data([1]), second = Data([2])
        let account = SavedCardIdentityStore.account(for: first)
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertNil(store.defaultNFCAccount(among: []))
        XCTAssertNil(store.defaultNFCAccount(among: [first]))
        XCTAssertTrue(store.remember(first))
        XCTAssertEqual(store.defaultNFCAccount(among: [first]), account)
        XCTAssertTrue(store.remember(second))
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(restored.defaultNFCAccount(among: [second, first]), account)
        XCTAssertNil(restored.defaultNFCAccount(among: [second]), "Never substitute another certificate")
        XCTAssertTrue(restored.remove(account: SavedCardIdentityStore.account(for: second)))
        XCTAssertEqual(restored.defaultNFCAccount(among: [first]), account)
        XCTAssertTrue(restored.remove(account: account))
        XCTAssertNil(restored.defaultNFCAccount(among: []))
        XCTAssertTrue(restored.remember(second))
        XCTAssertEqual(restored.defaultNFCAccount(among: [second]), SavedCardIdentityStore.account(for: second))
    }

    func testRestoreDoesNotChooseBySortOrderOrTrustAReplacedCertificate() {
        let first = Data([1]), second = Data([2])
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertTrue(store.remember(first))
        XCTAssertTrue(store.remember(second))
        XCTAssertNil(store.defaultNFCAccount(among: [first, second]))
        XCTAssertNil(store.defaultNFCAccount(among: [second, first]))
        XCTAssertNil(store.defaultNFCAccount(among: [second]))
        let account = SavedCardIdentityStore.account(for: first)
        XCTAssertTrue(store.remove(account: SavedCardIdentityStore.account(for: second)))
        XCTAssertEqual(store.defaultNFCAccount(among: [first]), account)
        defaults.set([account: second], forKey: "registeredCardCertificates.v2")
        XCTAssertNil(store.defaultNFCAccount(among: [first, second]))
    }

    func testSameCertificateFromEitherTransportRestoresAsOneSavedIdentity() {
        let der = Data([0x30, 0x03, 1, 2, 3])
        let account = SavedCardIdentityStore.account(for: der)
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertTrue(store.remember(der)) // Reader encounter.
        XCTAssertTrue(store.remember(der)) // NFC or phone encounter of the same certificate.
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(restored.certificates { $0 == account }, [der])
        XCTAssertTrue(restored.certificates { _ in false }.isEmpty, "Certificate metadata must not revive a deleted PIN account.")
    }

    func testManualPINSetupRequiresTheDisplayedRegistrationToStillExist() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertFalse(store.isRegistered(first))
        XCTAssertTrue(store.remember(first))
        XCTAssertFalse(store.isRegistered(second))
        XCTAssertTrue(store.remember(second))
        XCTAssertTrue(store.isRegistered(first))
        XCTAssertTrue(store.remove(account: SavedCardIdentityStore.account(for: first)))
        XCTAssertFalse(store.isRegistered(first))
        XCTAssertTrue(store.isRegistered(second))
        defaults.set([SavedCardIdentityStore.account(for: first): second], forKey: "registeredCardCertificates.v2")
        XCTAssertFalse(store.isRegistered(first))
        XCTAssertFalse(store.isRegistered(second))
    }

    func testDeletingOneAccountRemovesItsMetadataWithoutAffectingAnotherCard() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let store = SavedCardIdentityStore(defaults: defaults)
        store.remember(first); store.remember(second)
        store.remove(account: SavedCardIdentityStore.account(for: first))
        XCTAssertEqual(store.certificates { _ in true }, [second])
    }

    func testMismatchedCertificateMetadataCannotSelectAnotherAccountsPIN() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let account = SavedCardIdentityStore.account(for: first)
        defaults.set([account: second], forKey: "savedPINCardCertificates")
        XCTAssertTrue(SavedCardIdentityStore(defaults: defaults).certificates { _ in true }.isEmpty)
    }

    func testOldPINWithoutCertificateMetadataStillRequiresCardIdentification() {
        XCTAssertTrue(SavedCardIdentityStore(defaults: defaults).certificates { _ in true }.isEmpty)
    }

    func testPublished019UpgradePreservesOriginalAccountsAcrossRelaunchAndForget() {
        // Pin the storage contract independently of today's account derivation.
        // v0.2.19 used lowercase SHA-1 keys in this dictionary and the PIN service.
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2]), stale = Data([0x30, 1, 3])
        let a = "bc28a46c69407ddb02c6a4375f6a617337dfe4e0"
        let b = "3f7f19430c6af480f8c55dd3f95a958b0254b68f"
        let c = "07abdc3a1bae1e449a47874ee9dafccfb39b4934"
        let legacy = [a: first, b: second, c: stale]
        defaults.set(legacy, forKey: "savedPINCardCertificates")
        let protected = Set([a, b])
        let store = SavedCardIdentityStore(defaults: defaults)
        let found = store.registeredCertificates(hasLegacyItem: protected.contains)
        XCTAssertEqual(Set(found), [first, second])
        found.forEach { XCTAssertTrue(store.remember($0)) }
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(restored.registeredCertificates { _ in false }, found)
        XCTAssertEqual(defaults.dictionary(forKey: "savedPINCardCertificates") as? [String: Data], legacy)
        let cards = CardRecord.aggregate(certificates: found, pins: Array(protected),
                                         access: [], previews: [], documents: [:])
        XCTAssertEqual(cards.map(\.id), [a, b].sorted())
        XCTAssertTrue(cards.allSatisfy { $0.hasPIN && !$0.hasAccess && !$0.hasPreview })
        XCTAssertTrue(restored.remove(account: a))
        let final = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(final.registeredCertificates { $0 == b }, [second])
        XCTAssertEqual(defaults.dictionary(forKey: "savedPINCardCertificates") as? [String: Data],
                       [b: second, c: stale])
    }

    func testUpgradeKeepsCertificateAfterPINRemovalAndDoesNotRewriteOldData() {
        let der = Data([0x30, 3, 1, 2, 3])
        let account = SavedCardIdentityStore.account(for: der)
        let key = "savedPINCardCertificates"
        defaults.set([account: der], forKey: key)
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(store.registeredCertificates { $0 == account }, [der])
        store.remember(der)
        store.remember(der)
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(restored.registeredCertificates { _ in false }, [der])
        XCTAssertTrue(restored.certificates { _ in false }.isEmpty)
        XCTAssertEqual(defaults.dictionary(forKey: key) as? [String: Data], [account: der])
        XCTAssertEqual(defaults.dictionary(forKey: "registeredCardCertificates.v2") as? [String: Data], [account: der])
        restored.remove(account: account)
        XCTAssertTrue(restored.registeredCertificates { _ in true }.isEmpty)
    }

    func testStaleLegacyEntryNeverBecomesANoPINRegistration() {
        let stale = Data([0x30, 1, 1]), new = Data([0x30, 1, 2])
        let account = SavedCardIdentityStore.account(for: stale)
        let key = "savedPINCardCertificates"
        defaults.set([account: stale], forKey: key)
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertTrue(store.registeredCertificates { _ in false }.isEmpty)
        store.remember(new)
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(restored.registeredCertificates { _ in false }, [new])
        XCTAssertEqual(defaults.dictionary(forKey: key) as? [String: Data], [account: stale])
    }

    func testOldCertificateAndExactMobileCopyCanRestoreWithoutAPIN() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let a = SavedCardIdentityStore.account(for: first), b = SavedCardIdentityStore.account(for: second)
        defaults.set([a: first, b: second], forKey: "savedPINCardCertificates")
        defaults.set([a: second], forKey: "registeredCardCertificates.v2")
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(store.registeredCertificates(linkedDocuments: [fingerprint(first)]) { _ in false }, [first])
        store.remember(first)
        XCTAssertEqual(store.registeredCertificates { _ in false }, [first])
        XCTAssertEqual(defaults.dictionary(forKey: "savedPINCardCertificates") as? [String: Data], [a: first, b: second])
    }

    func testInterruptedPromotionAndTemporarilyLockedKeychainRetryWithoutLoss() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2]), new = Data([0x30, 1, 3])
        let a = SavedCardIdentityStore.account(for: first), b = SavedCardIdentityStore.account(for: second)
        let key = "savedPINCardCertificates"
        defaults.set([a: first, b: second], forKey: key)
        let store = SavedCardIdentityStore(defaults: defaults)
        store.remember(new)
        XCTAssertEqual(Set(store.registeredCertificates { _ in true }), [first, second, new])
        store.remember(first)
        let restored = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(Set(restored.registeredCertificates { _ in false }), [first, new])
        XCTAssertEqual(Set(restored.registeredCertificates { $0 == b }), [first, second, new])
        XCTAssertEqual(defaults.dictionary(forKey: key) as? [String: Data], [a: first, b: second])
        restored.remember(second)
        restored.remove(account: a)
        XCTAssertEqual(Set(restored.registeredCertificates { _ in true }), [second, new])
        XCTAssertEqual(defaults.dictionary(forKey: key) as? [String: Data], [b: second])
    }

    func testUnrecognizedEntriesSurviveAddingAndRemovingAnotherCard() {
        let first = Data([0x30, 1, 1]), next = Data([0x30, 1, 2])
        let account = SavedCardIdentityStore.account(for: first)
        let key = "registeredCardCertificates.v2"
        let old: [String: Any] = [account: first, "future": ["version": 2],
                                  "wrong": next, SavedCardIdentityStore.account(for: Data()): Data()]
        defaults.set(old, forKey: key)
        let store = SavedCardIdentityStore(defaults: defaults)
        XCTAssertEqual(store.registeredCertificates { _ in true }, [first])
        store.remember(next)
        XCTAssertEqual(Set(store.registeredCertificates { _ in true }), [first, next])
        store.remove(account: SavedCardIdentityStore.account(for: next))
        XCTAssertEqual(defaults.dictionary(forKey: key) as NSDictionary?, old as NSDictionary)

        defaults.set([first], forKey: key)
        XCTAssertFalse(store.remember(next))
        XCTAssertEqual(defaults.array(forKey: key) as? [Data], [first])
        XCTAssertFalse(store.remember(Data()))
        defaults.set(old, forKey: key)
        XCTAssertTrue(store.remember(next))
        XCTAssertTrue(store.registeredCertificates { _ in false }.contains(next))
    }

    func testMacUpgradePreservesIndependentKeychainAccountsBeforeAndAfterCardIdentification() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let a = SavedCardIdentityStore.account(for: first), b = SavedCardIdentityStore.account(for: second)
        func records(_ certificates: [Data]) -> [CardRecord] {
            CardRecord.aggregate(certificates: certificates, pins: [a, a], access: [b], previews: [b], documents: [:])
        }
        let old = records([])
        XCTAssertEqual(old.map(\.id), [a, b].sorted())
        XCTAssertTrue(old.allSatisfy { $0.certificateDER == nil })
        let current = records([second, first, first])
        XCTAssertEqual(current.map(\.id), old.map(\.id))
        XCTAssertEqual(current.first { $0.id == a },
                       CardRecord(id: a, certificateDER: first, hasPIN: true, hasAccess: false,
                                  hasPreview: false, documentAccounts: []))
        XCTAssertEqual(current.first { $0.id == b },
                       CardRecord(id: b, certificateDER: second, hasPIN: false, hasAccess: true,
                                  hasPreview: true, documentAccounts: []))
    }

    func testMobileUpgradeLinksLegacyAndNewCopiesOnlyByExactCertificateFingerprint() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let a = SavedCardIdentityStore.account(for: first), b = SavedCardIdentityStore.account(for: second)
        let legacy = fingerprint(first)
        let linked = String(repeating: "1", count: 64), unlinked = String(repeating: "2", count: 64)
        let documents = [legacy: "", linked: legacy, unlinked: ""]
        func records(_ certificates: [Data]) -> [CardRecord] {
            CardRecord.aggregate(certificates: certificates, pins: [b], access: [], previews: [], documents: documents)
        }
        XCTAssertEqual(records([]).map(\.id), [b, legacy, linked, unlinked].sorted())
        let cards = records([first, second])
        XCTAssertEqual(cards, records([second, first, first]))
        XCTAssertEqual(cards.map(\.id), [a, b, unlinked].sorted())
        XCTAssertEqual(cards.first { $0.id == a },
                       CardRecord(id: a, certificateDER: first, hasPIN: false, hasAccess: false,
                                  hasPreview: true, documentAccounts: [legacy, linked].sorted()))
        XCTAssertEqual(cards.first { $0.id == b }?.hasPreview, false)
        XCTAssertEqual(cards.first { $0.id == unlinked },
                       CardRecord(id: unlinked, certificateDER: nil, hasPIN: false, hasAccess: false,
                                  hasPreview: true, documentAccounts: [unlinked]))
    }

    func testConflictingDocumentLinkDoesNotAttachToEitherCertificate() {
        let first = Data([0x30, 1, 1]), second = Data([0x30, 1, 2])
        let legacy = fingerprint(first)
        let cards = CardRecord.aggregate(certificates: [first, second], pins: [], access: [], previews: [],
                                         documents: [legacy: fingerprint(second)])
        XCTAssertEqual(cards.filter(\.hasPreview).map(\.id), [legacy])
    }

    func testDemoCardsWithEmptyDERStaySeparate() {
        let a = "14" + String(repeating: "0", count: 38), b = "75" + String(repeating: "0", count: 38)
        let cards = CardRecord.aggregate(certificates: [Data(), Data()], pins: [a], access: [], previews: [],
                                         documents: [:], knownAccounts: [a, b])
        XCTAssertEqual(cards.map(\.id), [a, b])
        XCTAssertEqual(cards.map(\.hasPIN), [true, false])
    }

    private func fingerprint(_ certificate: Data) -> String {
        SHA256.hash(data: certificate).map { String(format: "%02x", $0) }.joined()
    }
}
