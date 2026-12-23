import Dispatch
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

final class IdentityCardsTests: GnomeTestCase {
    private let first = String(repeating: "a", count: 40)
    private let second = String(repeating: "b", count: 40)

    func testLegacyPINAndPhotoMergeByAccountAndDoNotReassignTheDefault() throws {
        var index = SavedCardIndex()
        index.reconcile(pins: [first], previews: nil)
        XCTAssertEqual(index.preferred, first)
        XCTAssertEqual(index.cards, [.init(id: first, pin: true)])
        index.reconcile(pins: nil, previews: [second, first, first])
        XCTAssertEqual(index.cards, [.init(id: first, pin: true, preview: true), .init(id: second, preview: true)])
        index.prefer(second)
        index.register(first.uppercased())
        index.reconcile(pins: nil, previews: nil)
        index.reconcile(pins: [], previews: [])
        XCTAssertTrue(index.cards[0].pin)
        XCTAssertTrue(index.cards[1].preview)
        XCTAssertEqual(index.preferred, second)
        index.register("")
        index.register("Invalid account")
        XCTAssertEqual(index.cards.count, 2)
        let data = try JSONEncoder().encode(index)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try XCTUnwrap(json["cards"] as? [[String: Any]])
        XCTAssertEqual(Set(records[0].keys), ["id", "pin", "preview"])
        XCTAssertEqual(try JSONDecoder().decode(SavedCardIndex.self, from: data), index)
        index.forget(second)
        XCTAssertEqual(index.preferred, first)
        index.forget(first)
        XCTAssertNil(index.preferred)
    }

    func testBrowserSigningRegistersTheActualCardWithoutReadingDetailsOrSavingPIN() throws {
        let h = ControllerHarness(cards: 1)
        defer { h.controller.shutdown() }
        h.controller.setBridgeEnabled(true)
        let cert = try XCTUnwrap(DemoMode("1").certificates.values.first)
        h.bridge.onLocalCardSigned?(cert.der)
        XCTAssertEqual(h.controller.identityCards.index.cards, [.init(id: cert.sha1Hex)])
        XCTAssertFalse(h.controller.identityCards.unlocked)
        XCTAssertTrue(h.vault.saves.isEmpty)
    }

    func testSavingPINDoesNotSignAndRequiresTheSameInsertion() throws {
        let h = ControllerHarness(cards: 1)
        defer { h.controller.shutdown() }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: first)
        h.controller.rereadCards()
        h.controller.saveCurrentPIN()
        let prompt = try XCTUnwrap(h.pinRequests.last)
        XCTAssertTrue(prompt.request.saveOnly)
        XCTAssertFalse(prompt.request.canRemember)
        h.insert(1, generation: 2)
        prompt.answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.vault.saves.isEmpty)
        h.controller.saveCurrentPIN()
        h.pinRequests.last?.answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle { h.controller.hasStoredPIN })
        XCTAssertEqual(h.controller.identityCards.index.preferred, first)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertFalse(h.controller.identityCards.hasSaved(for: first))
    }

    func testDefaultOnReinsertPreservesManualChoiceAndDoesNotRequirePhotoOrPIN() {
        let h = ControllerHarness(cards: 2)
        defer { h.controller.shutdown() }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: first)
        h.cardData.certificates[Fixtures.readers[1]] = Fixtures.certificate("CIOBANU MARIA", sha1: second)
        h.controller.rereadCards()
        h.controller.identityCards.register(first)
        h.controller.identityCards.register(second)
        h.controller.preferCard(second)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        h.controller.selectCard(Fixtures.readers[0])
        h.insert(2)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[0])
        h.insert(2, generation: 2)
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.vault.saves.isEmpty)
    }

    func testRemovalRetainsFailedAccountAndNeverTouchesOtherCards() {
        let pins = FakeVault(), copies = FakeVault()
        pins.stored = [first: "1234", second: "5678"]
        copies.stored = [first: "copy-a", second: "copy-b"]
        let cards = IdentityCards(pins: pins, previews: copies, queue: DispatchQueue(label: "test.cards"),
                                  changed: {}, storageError: { XCTFail() })
        cards.register(first, pin: true)
        cards.register(second, pin: true)
        pins.unavailable = "Locked"
        var result: Bool?
        cards.remove(first, entireCard: true) { ok, _ in result = ok }
        XCTAssertTrue(GTKTest.pump(until: { result == false }))
        XCTAssertEqual(cards.index.preferred, first)
        XCTAssertEqual(copies.stored, [second: "copy-b"])
        XCTAssertEqual(pins.stored.count, 2)
        pins.unavailable = nil
        cards.remove(first, entireCard: true) { ok, _ in result = ok }
        XCTAssertTrue(GTKTest.pump(until: { result == true }))
        XCTAssertEqual(cards.index.preferred, second)
        XCTAssertEqual(pins.stored, [second: "5678"])
        XCTAssertEqual(copies.stored, [second: "copy-b"])
        result = nil
        cards.remove(second, entireCard: false) { ok, _ in result = ok }
        XCTAssertTrue(GTKTest.pump(until: { result == true }))
        XCTAssertEqual(cards.index.preferred, second)
        XCTAssertEqual(pins.stored, [second: "5678"])
        XCTAssertTrue(copies.stored.isEmpty)
    }

    func testUnlockDurationsApplyToEachCardAndIgnoreStaleTimers() throws {
        var timers = [() -> Void]()
        let cards = IdentityCards(pins: FakeVault(), queue: DispatchQueue(label: "test.duration"),
            schedule: { delay, callback in
                XCTAssertEqual(delay, 15 * 60_000)
                timers.append(callback)
            }, changed: {}, storageError: { XCTFail() })
        let document = try sampleDocument()
        let a = IdentityCards.Preview(document: document, certificate: Fixtures.certificate(sha1: first))
        let b = IdentityCards.Preview(document: document, certificate: Fixtures.certificate(sha1: second))
        cards.reveal(a)
        cards.reveal(b)
        cards.reveal(a)
        XCTAssertEqual(timers.count, 2)
        try XCTUnwrap(timers.first)()
        XCTAssertFalse(cards.hasDetails(for: first))
        XCTAssertTrue(cards.hasDetails(for: second))
        cards.setDuration(0)
        XCTAssertFalse(cards.unlocked)
        cards.reveal(a)
        cards.previewClosed(first)
        XCTAssertFalse(cards.unlocked)
        cards.setDuration(-1)
        cards.reveal(b)
        cards.previewClosed(second)
        try XCTUnwrap(timers.last)()
        XCTAssertTrue(cards.hasDetails(for: second))
        XCTAssertEqual(timers.count, 2)
        cards.lock()
        XCTAssertFalse(cards.unlocked)
    }

    private func sampleDocument() throws -> IdentityDocument {
        // ICAO TD1 sample adapted to MDA, without optional DG11. The DG2 is the
        // same four greyscale pixels as the core IdentityDocument tests.
        let zone = "I<MDAD231458907<<<<<<<<<<<<<<<7408122F1204159MDA<<<<<<<<<<<6ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
        let dg1 = Data([0x61, 93, 0x5F, 0x1F, 90]) + Data(zone.utf8)
        let dg2 = try XCTUnwrap(Data(base64Encoded: "dYHvf2GB6wIBAX9ggeShC4EBAocCAQGIAgAIXy6B00ZBQwAwMTAAAAAA0wABAAAAxQAAAAAAAAAAAAAAAAAAAAABAAACAAIAAAAAAAD/2P/gABBKRklGAAEBAAABAAEAAP/bAEMAAwICAgICAwICAgMDAwMEBgQEBAQECAYGBQYJCAoKCQgJCQoMDwwKCw4LCQkNEQ0ODxAQERAKDBITEhATDxAQEP/AAAsIAAIAAgEBEQD/xAAUAAEAAAAAAAAAAAAAAAAAAAAJ/8QAFxABAAMAAAAAAAAAAAAAAAAAAQARMf/aAAgBAQAAPwAsQKwn/9k="))
        return try IdentityDocument(dg1: dg1, dg2: dg2, dg11: nil)
    }

    func testSecureCopyRoundTripLocksAndRejectsAnotherCertificate() throws {
        let document = try sampleDocument()
        let certificate = try XCTUnwrap(DemoMode("1").certificates.values.first)
        let id = certificate.sha1Hex
        let copies = FakeVault()
        let cards = IdentityCards(pins: FakeVault(), previews: copies, queue: DispatchQueue(label: "test.preview"),
                                  changed: {}, storageError: { XCTFail() })
        let result = IdentityCards.Preview(document: document, certificate: certificate)
        var saved = false
        cards.save(result) { saved = $0 }
        XCTAssertTrue(GTKTest.pump(until: { saved }))
        XCTAssertTrue(cards.hasSaved(for: id))
        XCTAssertFalse(cards.hasDetails(for: id))
        XCTAssertEqual(cards.index.preferred, id)
        let archive = try XCTUnwrap(copies.stored[id])
        XCTAssertThrowsError(try SavedIdentity.open(archive, id: second, matching: nil))
        XCTAssertThrowsError(try SavedIdentity.open(archive, id: id, matching: Data([1])))
        cards.unlock(id, matching: nil) { if let preview = $0 { cards.reveal(preview) } }
        XCTAssertTrue(GTKTest.pump(until: { cards.hasDetails(for: id) }))
        let slot = CardSlot(reader: "Reader", generation: 1, certificate: certificate)
        cards.observe(cards: [slot], phone: nil) { _ in }
        cards.observe(cards: [], phone: nil) { _ in }
        XCTAssertEqual(cards.portrait(for: id), document.portrait, "An offline unlock is independent of later insertions")
        cards.reveal(.init(document: document, certificate: certificate, source: .reader(slot.key)))
        let replacement = CardSlot(reader: slot.reader, generation: 2, certificate: certificate)
        cards.observe(cards: [replacement], phone: nil) { _ in }
        XCTAssertNil(cards.portrait(for: id), "A new insertion cannot inherit the previous insertion's grant")
        XCTAssertTrue(cards.hasSaved(for: id))
        cards.unlock(id, matching: nil) { if let preview = $0 { cards.reveal(preview) } }
        XCTAssertTrue(GTKTest.pump(until: { cards.hasDetails(for: id) }))
        cards.lock()
        XCTAssertNil(cards.portrait(for: id))
        XCTAssertTrue(cards.hasSaved(for: id))
        cards.unlock(id, matching: nil) { XCTAssertNil($0, "A late unlock must not reopen a locked card") }
        cards.lock()
        XCTAssertTrue(GTKTest.pump(until: { !cards.busy }))
    }

    func testDatesShowFourDigitYearsAndSpacesAndRoundTripScannedInputs() {
        let now = Date(timeIntervalSince1970: 1_767_225_600)
        XCTAssertEqual(CardDates.display("740812", birth: true, now: now), "12 08 1974")
        XCTAssertEqual(CardDates.display("19740812", birth: true, now: now), "12 08 1974")
        XCTAssertEqual(CardDates.display("350415", birth: false, now: now), "15 04 2035")
        XCTAssertEqual(CardDates.mrz("12.08.1974", birth: true, now: now), "740812")
        XCTAssertEqual(CardDates.mrz("15 04 2035", birth: false, now: now), "350415")
        XCTAssertNil(CardDates.mrz("15 04 35", birth: false, now: now))
        XCTAssertNil(CardDates.mrz("12 08 2074", birth: true, now: now))
    }
}
