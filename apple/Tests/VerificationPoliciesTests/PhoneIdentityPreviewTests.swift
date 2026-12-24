#if os(macOS)
import XCTest
import MoldSignKit
@testable import IdentityScan

/// Synthetic cards and in-memory replies only. No Bluetooth or Keychain access.
@MainActor
final class PhoneIdentityPreviewTests: XCTestCase {
    private typealias Card = PhoneIdentityPreview.Card
    private typealias Source = PhoneIdentityPreview.Source

    func testSavedPhotoSuppliesTheSameFieldsAsAScanForItsOwnCertificate() async throws {
        let certificate = card().certificate.der
        let other = card(serial: 2).certificate.der
        let bytes = try document().savedPreview(certificateDER: certificate)
        let restored = try IdentityDocument(savedPreview: bytes, certificateDER: certificate)
        let fields = try XCTUnwrap(IdentityAccessFields(document: restored, certificateDER: certificate))
        let scan = try XCTUnwrap(IdentityAccessFields(documentNumber: "T00000001", birthDate: "900315",
                                                     expiryDate: "350315", certificateDER: certificate))
        XCTAssertEqual(fields, scan)
        XCTAssertEqual(IdentityAccessFields.decode(try scan.encoded(), certificateDER: certificate), fields)
        XCTAssertThrowsError(try IdentityDocument(savedPreview: bytes, certificateDER: other))
        XCTAssertNil(IdentityAccessFields.decode(try scan.encoded(), certificateDER: other))
    }

    func testSavedFieldsRejectConflictingHolderAndIssuer() async throws {
        let certificate = card().certificate.der
        XCTAssertNil(IdentityAccessFields(document: try document(idnp: "1111111111111"), certificateDER: certificate))
        XCTAssertNil(IdentityAccessFields(document: try document(issuer: "UTO"), certificateDER: certificate))
        // DG11 is optional on a locally read, certificate-bound copy.
        let bytes = try document(idnp: nil).savedPreview(certificateDER: certificate)
        let local = try IdentityDocument(savedPreview: bytes, certificateDER: certificate)
        XCTAssertNotNil(IdentityAccessFields(document: local, certificateDER: certificate))
    }

    func testImportedCopyBelongsToOneLiveConnection() async throws {
        let preview = PhoneIdentityPreview()
        let selected = card()
        let copy = try document()
        let bytes = try copy.savedPreview(certificateDER: selected.certificate.der)
        preview.connect(selected)
        try await preview.load(for: selected, source: .phone) { bytes }
        XCTAssertFalse(preview.busy)
        XCTAssertFalse(preview.shouldAutoUnlock)
        preview.connect(selected)
        XCTAssertEqual(preview.source, .phone)
        XCTAssertEqual(preview.document?.personalNumber, copy.personalNumber)
        XCTAssertEqual(preview.document?.portrait, copy.portrait)

        preview.connect(nil)
        XCTAssertNil(preview.card)
        XCTAssertNil(preview.document)
        XCTAssertNil(preview.source)
        XCTAssertFalse(preview.shouldAutoUnlock)

        let reconnected = card()
        XCTAssertEqual(selected.certificate, reconnected.certificate)
        XCTAssertNotEqual(selected.id, reconnected.id)
        preview.connect(reconnected)
        do {
            try await preview.load(for: selected, source: .phone) {
                XCTFail("A stale selection must not contact the phone")
                return bytes
            }
            XCTFail("The previous session was accepted")
        } catch is CancellationError {}
        XCTAssertNil(preview.document)
        XCTAssertTrue(preview.shouldAutoUnlock)
    }

    func testReconnectWithSameCertificateDiscardsPendingUnlock() async throws {
        let preview = PhoneIdentityPreview()
        let first = card()
        let second = Card(id: UUID(), certificate: first.certificate, supportsImport: true)
        let bytes = try document().savedPreview(certificateDER: first.certificate.der)
        preview.connect(first)
        do {
            try await preview.load(for: first, source: .keychain) {
                preview.connect(nil)
                preview.connect(second)
                return bytes
            }
            XCTFail("An old unlock was applied to a new connection")
        } catch is CancellationError {}
        XCTAssertEqual(preview.card, second)
        XCTAssertNil(preview.document)
        XCTAssertNil(preview.source)
        XCTAssertFalse(preview.busy)
        XCTAssertTrue(preview.shouldAutoUnlock)
        try await preview.load(for: second, source: .keychain) { bytes }
        XCTAssertEqual(preview.source, .keychain)
    }

    func testBothSourcesRejectAnotherCertificateForTheSameHolder() async throws {
        let selected = card()
        let other = card(serial: 2)
        XCTAssertEqual(selected.certificate.subjectSerialNumber, other.certificate.subjectSerialNumber)
        let bytes = try document().savedPreview(certificateDER: other.certificate.der)
        for source in [Source.phone, .keychain] {
            let preview = PhoneIdentityPreview()
            preview.connect(selected)
            var acquired = false
            do {
                try await preview.load(for: selected, source: source) {
                    acquired = true
                    return bytes
                }
                XCTFail("Accepted a preview bound to a different certificate")
            } catch {
                XCTAssertTrue(acquired)
            }
            XCTAssertNil(preview.document)
            XCTAssertNil(preview.source)
            XCTAssertFalse(preview.busy)
        }
    }

    func testImportRequiresMatchingThirteenDigitIDNP() async throws {
        try await assertWrongCard(document(idnp: nil), for: card(), source: .phone)
        try await assertWrongCard(document(), for: card(idnp: nil), source: .phone)
        try await assertWrongCard(document(idnp: "0000000000001"), for: card(), source: .phone)
        for invalid in ["000000000000", "000000000000A"] {
            try await assertWrongCard(document(idnp: invalid), for: card(idnp: invalid), source: .phone)
        }
    }

    func testBothSourcesRequireMoldovanIssuerEvenForMoldovanNationality() async throws {
        let foreign = try document(issuer: "UTO")
        XCTAssertEqual(foreign.nationality, "MDA")
        for source in [Source.phone, .keychain] {
            try await assertWrongCard(foreign, for: card(), source: source)
        }
    }

    func testDeclinedImportReleasesRequestWithoutShowingDetails() async throws {
        let preview = PhoneIdentityPreview()
        let selected = card()
        preview.connect(selected)
        do {
            try await preview.load(for: selected, source: .phone) { throw PhoneSignerFailure(.declined) }
            XCTFail("A declined request succeeded")
        } catch let failure as PhoneSignerFailure {
            XCTAssertEqual(failure.code, .declined)
        }
        XCTAssertFalse(preview.busy)
        XCTAssertNil(preview.document)
        XCTAssertNil(preview.source)
    }

    func testUnsupportedPhoneStillAllowsLocalCopyWithoutDG11() async throws {
        let preview = PhoneIdentityPreview()
        let selected = card(supportsImport: false)
        let bytes = try document(idnp: nil).savedPreview(certificateDER: selected.certificate.der)
        preview.connect(selected)
        do {
            try await preview.load(for: selected, source: .phone) {
                XCTFail("Unexpected request to an older peer")
                return bytes
            }
            XCTFail("An unsupported import succeeded")
        } catch let failure as PhoneSignerFailure {
            XCTAssertEqual(failure.code, .unsupported)
        }
        try await preview.load(for: selected, source: .keychain) { bytes }
        XCTAssertEqual(preview.source, .keychain)
        XCTAssertEqual(preview.document?.documentNumber, "T00000001")
    }

    func testCancelledAutoUnlockDoesNotRepeatButManualUnlockWorks() async throws {
        let preview = PhoneIdentityPreview()
        let selected = card()
        let bytes = try document().savedPreview(certificateDER: selected.certificate.der)
        preview.connect(selected)
        XCTAssertTrue(preview.shouldAutoUnlock)
        do {
            try await preview.load(for: selected, source: .keychain) { throw CancellationError() }
            XCTFail("Cancelled unlock succeeded")
        } catch is CancellationError {}
        preview.connect(selected)
        XCTAssertFalse(preview.shouldAutoUnlock)
        XCTAssertNil(preview.document)
        XCTAssertFalse(preview.busy)
        try await preview.load(for: selected, source: .keychain) { bytes }
        XCTAssertEqual(preview.source, .keychain)
        preview.clear()
        XCTAssertNil(preview.document)
        XCTAssertNil(preview.source)
        XCTAssertFalse(preview.shouldAutoUnlock)
    }

    func testBusyBlocksAnotherPromptAndClearRejectsDelayedReply() async throws {
        let preview = PhoneIdentityPreview()
        let selected = card()
        let bytes = try document().savedPreview(certificateDER: selected.certificate.der)
        preview.connect(selected)
        let pending = expectation(description: "phone awaiting consent")
        var reply: CheckedContinuation<Data, Never>?
        let request = Task {
            try await preview.load(for: selected, source: .phone) {
                await withCheckedContinuation { continuation in
                    reply = continuation
                    pending.fulfill()
                }
            }
        }
        await fulfillment(of: [pending], timeout: 3)
        guard let reply else {
            request.cancel()
            return XCTFail("The phone request did not start")
        }
        XCTAssertTrue(preview.busy)
        XCTAssertFalse(preview.shouldAutoUnlock)
        do {
            try await preview.load(for: selected, source: .keychain) {
                XCTFail("A second prompt started")
                return bytes
            }
            XCTFail("Concurrent unlock succeeded")
        } catch {
            XCTAssertEqual(error as? PhoneSignerFailure, PhoneSignerFailure(.busy))
        }
        preview.clear()
        reply.resume(returning: bytes)
        do {
            try await request.value
            XCTFail("A delayed reply reopened the preview")
        } catch is CancellationError {}
        XCTAssertFalse(preview.busy)
        XCTAssertNil(preview.document)
        XCTAssertNil(preview.source)
    }

    private func assertWrongCard(_ document: IdentityDocument, for selected: Card, source: Source,
                                 file: StaticString = #filePath, line: UInt = #line) async throws {
        let preview = PhoneIdentityPreview()
        preview.connect(selected)
        // The binding is correct. The document fields themselves must also be checked.
        let bytes = try document.savedPreview(certificateDER: selected.certificate.der)
        do {
            try await preview.load(for: selected, source: source) { bytes }
            XCTFail("Accepted a different holder or issuer", file: file, line: line)
        } catch let failure as PhoneSignerFailure {
            XCTAssertEqual(failure.code, .cardChanged, file: file, line: line)
        }
        XCTAssertNil(preview.document, file: file, line: line)
        XCTAssertNil(preview.source, file: file, line: line)
        XCTAssertFalse(preview.busy, file: file, line: line)
    }

    // Minimal subject serialNumber and certificate fields, as in MobileIdentitySample.
    private func card(idnp: String? = "0000000000000", serial: UInt8 = 1, supportsImport: Bool = true) -> Card {
        func tlv(_ tag: UInt8, _ value: Data) -> Data { Data([tag, UInt8(value.count)]) + value }
        let empty = tlv(0x30, Data())
        let subject = idnp.map { value in
            let holder = tlv(0x06, Data([0x55, 0x04, 0x05])) + tlv(0x0C, Data(value.utf8))
            return tlv(0x30, tlv(0x31, tlv(0x30, holder)))
        } ?? empty
        let key = tlv(0x30, empty + tlv(0x03, Data([0, 1])))
        let fields = tlv(0x02, Data([serial])) + empty + empty + empty + subject + key
        let certificate = SigningService.CertificateSummary(der: tlv(0x30, tlv(0x30, fields)))
        return Card(id: UUID(), certificate: certificate, supportsImport: supportsImport)
    }

    // Fictional TD1, four grey pixels from MobileIdentityVaultTests and optional DG11.
    private func document(issuer: String = "MDA", idnp: String? = "0000000000000") throws -> IdentityDocument {
        let zone = "ID\(issuer)T000000014<<<<<<<<<<<<<<<9003152F3503155MDA<<<<<<<<<<<8" +
            "EXEMPLU<<ANA".padding(toLength: 30, withPad: "<", startingAt: 0)
        let dg1 = Data([0x61, 93, 0x5F, 0x1F, 90]) + Data(zone.utf8)
        let dg2 = Data(base64Encoded: """
            dYHvf2GB6wIBAX9ggeShC4EBAocCAQGIAgAIXy6B00ZBQwAwMTAAAAAA0wABAAAAxQAAAAAAAAAAAAAAAAAAAAABAAACAAIA
            AAAAAAD/2P/gABBKRklGAAEBAAABAAEAAP/bAEMAAwICAgICAwICAgMDAwMEBgQEBAQECAYGBQYJCAoKCQgJCQoMDwwKCw4L
            CQkNEQ0ODxAQERAKDBITEhATDxAQEP/AAAsIAAIAAgEBEQD/xAAUAAEAAAAAAAAAAAAAAAAAAAAJ/8QAFxABAAMAAAAAAAAA
            AAAAAAAAAQARMf/aAAgBAQAAPwAsQKwn/9k=
            """, options: .ignoreUnknownCharacters)!
        let dg11 = idnp.map { value in
            let length = UInt8(value.utf8.count)
            return Data([0x6B, length + 3, 0x5F, 0x10, length]) + Data(value.utf8)
        }
        return try IdentityDocument(dg1: dg1, dg2: dg2, dg11: dg11)
    }
}
#endif
