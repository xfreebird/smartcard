import XCTest
@testable import MoldSignGnome

final class SigningWalletTests: GnomeTestCase {
    private let a = String(repeating: "a", count: 40)
    private let b = String(repeating: "b", count: 40)

    func testDeduplicatesAccountsPreservingActiveReaderAndPendingReads() {
        var index = SavedCardIndex()
        index.register(a, pin: true)
        index.register(b)
        index.prefer(b)
        let first = CardSlot(reader: "A", generation: 1, certificate: Fixtures.certificate(sha1: a.uppercased()))
        let selected = CardSlot(reader: "B", generation: 2, certificate: Fixtures.certificate(sha1: a))
        let pending = CardSlot(reader: "C", generation: 3)
        let slots = [first, selected, pending]
        let wallet = SigningWallet(readers: slots, active: selected, directory: index)
        XCTAssertEqual(wallet.pages, [.reader(first), .reader(selected), .reader(pending), .saved(b)])
        XCTAssertEqual(wallet.selected, .reader(selected))
        XCTAssertEqual(SigningWallet(readers: slots, active: selected).pages.count, 3)
        let disconnected = SigningWallet(readers: [], active: nil, directory: index)
        XCTAssertEqual(disconnected.selected, .saved(b))
        XCTAssertEqual(disconnected.pages, [.saved(a), .saved(b)])
    }

    func testRemovedCardStaysSelectedAcrossASwapAndOnlyThatAccountReactivates() throws {
        let h = ControllerHarness(cards: 0)
        let c = h.controller
        defer { c.shutdown() }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate("ALFA", sha1: a)
        h.cardData.certificates[Fixtures.readers[1]] = Fixtures.certificate("BETA", sha1: b)
        c.identityCards.register(a)
        c.identityCards.register(b)
        c.addFiles([try Fixtures.pdf(in: TestEnvironment.directory(), name: "test.pdf").path])
        h.insert(2)
        c.selectCard(Fixtures.readers[1])
        XCTAssertTrue(c.canSign)
        let stale = try XCTUnwrap(c.signingWallet.selected)
        h.insert(1)
        XCTAssertEqual(c.signingWallet.selected, .saved(b))
        XCTAssertEqual(c.certificate?.sha1Hex, a)
        c.selectSigningPage(stale)
        c.signAll()
        XCTAssertFalse(c.canSign)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.vault.loads.isEmpty)
        h.cardData.deferred = true
        h.insert(2, generation: 2)
        XCTAssertEqual(c.signingWallet.selected, .saved(b))
        XCTAssertFalse(c.canSign)
        h.cardData.flush()
        XCTAssertEqual(c.certificate?.sha1Hex, b)
        XCTAssertEqual(c.signingWallet.selected?.account, b)
        XCTAssertEqual(c.signingWallet.pages.count, 2)
        XCTAssertTrue(c.canSign)
    }

    func testSelectedSavedCardOverridesPreferredReaderEvenWhenItFinishesLast() throws {
        let h = ControllerHarness(cards: 0)
        let c = h.controller
        defer { c.shutdown() }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate("ALFA", sha1: a)
        h.cardData.certificates[Fixtures.readers[1]] = Fixtures.certificate("BETA", sha1: b)
        c.identityCards.register(a)
        c.identityCards.register(b)
        c.addFiles([try Fixtures.pdf(in: TestEnvironment.directory(), name: "test.pdf").path])
        h.insert(1)
        c.selectSigningPage(.saved(b))
        XCTAssertFalse(c.canSign)
        XCTAssertEqual(c.certificate?.sha1Hex, a)
        h.insert(2)
        XCTAssertTrue(c.canSign)
        XCTAssertEqual(c.certificate?.sha1Hex, b)
        h.insert(1)
        XCTAssertFalse(c.canSign)
        c.selectSigningPage(.saved(b))
        // Read both cards afresh, with the preferred reader A resolving last.
        h.monitor.emit(ReaderSnapshot(slots: [
            .init(name: Fixtures.readers[1], state: .card, generation: 2),
            .init(name: Fixtures.readers[0], state: .card, generation: 2),
        ]))
        XCTAssertTrue(c.canSign)
        XCTAssertEqual(c.selectedReaderName, Fixtures.readers[1])
        XCTAssertEqual(c.certificate?.sha1Hex, b)
        XCTAssertTrue(h.vault.loads.isEmpty)
    }

    func testForgettingAPreviewDropsItsSelectionAndRejectsLateClicks() throws {
        let h = ControllerHarness(cards: 0)
        let c = h.controller
        defer { c.shutdown() }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate("ALFA", sha1: a)
        h.cardData.stored.insert(a)
        h.insert(1)
        c.identityCards.register(b)
        c.addFiles([try Fixtures.pdf(in: TestEnvironment.directory(), name: "test.pdf").path])
        c.selectSigningPage(.saved(b))
        XCTAssertFalse(c.canSign)
        c.signAll()
        XCTAssertTrue(h.vault.loads.isEmpty)
        XCTAssertTrue(h.pinRequests.isEmpty)
        c.setSigningSource(phone: true)
        c.selectSigningPage(.reader(try XCTUnwrap(c.selectedCard)))
        XCTAssertTrue(c.usesPhone)
        c.setSigningSource(phone: false)
        XCTAssertEqual(c.signingWallet.selected, .saved(b))
        var removed = false
        c.removeIdentity(b, entireCard: true) { removed = $0 }
        XCTAssertTrue(h.settle(until: { removed }, timeout: 3))
        c.selectSigningPage(.saved(b))
        XCTAssertTrue(c.canSign)
        XCTAssertEqual(c.signingWallet.pages.count, 1)
        XCTAssertEqual(c.signingWallet.selected?.account, a)
        XCTAssertTrue(c.hasStoredPIN)
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    func testOfflinePreviewRequiresExplicitUnlockAndCannotInheritAPortraitFromAReader() throws {
        let h = ControllerHarness(cards: 0)
        defer { h.controller.shutdown() }
        let directory = h.controller.identityCards
        var sample = try XCTUnwrap(DemoMode("1").identities.first)
        let id = sample.certificate.sha1Hex
        directory.register(id)
        let saved = SigningWallet.Page.saved(id)
        let locked = saved.content(index: 0, count: 1, busy: false, selected: true, details: nil)
        XCTAssertNil(locked.face.surname)
        XCTAssertEqual(locked.face.state, .saved(id.suffix(8).uppercased()))
        XCTAssertTrue(locked.label.contains(id.suffix(8).uppercased()))
        let slot = CardSlot(reader: "Test", generation: 1, certificate: sample.certificate)
        sample.source = .reader(slot.key)
        directory.reveal(sample)
        XCTAssertNotNil(SigningWallet.Page.reader(slot).details(in: directory))
        XCTAssertNil(saved.details(in: directory))
        var other = slot
        other.certificate = Fixtures.certificate("OTHER", sha1: id)
        XCTAssertNil(SigningWallet.Page.reader(other).details(in: directory))
        sample.source = .local
        directory.reveal(sample)
        XCTAssertNotNil(saved.details(in: directory))
        XCTAssertNil(SigningWallet.Page.reader(other).details(in: directory))
        directory.lock()
        XCTAssertNil(saved.details(in: directory))
    }
}
