import XCTest
import MoldSignKit
@testable import MobileServices

/// Only the in-memory format is exercised. These tests never open a Keychain or request authentication.
final class MobileIdentityVaultTests: XCTestCase {
    // Synthetic TestDocumentSigner public certificate from IdentityDocumentIntegrityTests.
    private let certificate = Data(base64Encoded: """
        MIIC5zCCAc+gAwIBAgIBATANBgkqhkiG9w0BAQsFADAdMRswGQYDVQQDDBJUZXN0RG9jdW1lbnRTaWduZXIwHhcNMjYxMjIz
        MTAzMjQwWhcNMjcwMTIyMTAzMjQwWjAdMRswGQYDVQQDDBJUZXN0RG9jdW1lbnRTaWduZXIwggEiMA0GCSqGSIb3DQEBAQUA
        A4IBDwAwggEKAoIBAQDISibuIJRmyIpriKlrvYQzHWnSbXfH4L1sxxi2zp+G5mgc6eXbRSyLT+Z0eMj1TxULQ0UmvwVWjgKS
        m8e3zuRu9XELhRMDm52Nvn2I7YkiAsulNa0RJu7h3r2W13//pa3Bl70dF/DV2mJPc6C4ZwnclWwymiychExSs8ZjrEFTo3ju
        gnPNjvL3NasZgmqeu3pRFcjm1iuQfsvWC5YC1sU6EHscxAI/1EK60qLSqlwF3eh97w0SRqmvoqatHZzJy33gdJAAu1lBEoOE
        HMSmVf/LS8zwXh7VybFf5o2Cd/czObIafbucAqDw8h8o28argG+1Y7EyGGlQLkhtwJ58vRD1AgMBAAGjMjAwMA8GA1UdEwEB
        /wQFMAMBAf8wHQYDVR0OBBYEFJibAIIb+Ys5fz2NAdqTIx5lVaI7MA0GCSqGSIb3DQEBCwUAA4IBAQCbCBtloHIATZKNdnZG
        JgijC44/rkjRR11m4R2eUSOPsBW16Fp238AgUHrgYYnBttA6FYGTVASKROO0VItO2nCTv5fYgVPGKZJdEHDDYhAxU7zRUEir
        f+ydzD/4DQl2LRTh+o8FeADdwBUwCRBnQPrUwZs9bIJ2B1oy+BmGvj3ja6UTeOvDtAEkH7KMS/nZkljrZllGcN4ROwW2PPlv
        y2yd8Cx3tkKIEOQOrsTKRqn85zXUDe/8kVk+Y9e/TI2ie/jMv2AjiSZo0023dpxnLIannwrEXOTh/1gUYad5MrsO8kvz9xTd
        PDzK6KOUg+R7atDtc81bZZf0tfpvsyZRC2tn
        """, options: .ignoreUnknownCharacters)!
    private let account = "7103c4fd3ad4a51b3269dc9e4d3997e530dffec783ee94971ef7172a13bd02d6"

    // ICAO example TD1 and the four grey pixels from IdentityDocumentTests.
    private func example(second: Bool = false, idnp: String? = nil) throws -> IdentityDocument {
        let zone = second ? "IDMDAT000000014<<<<<<<<<<<<<<<9003152F3503155MDA<<<<<<<<<<<8" +
            "EXEMPLU<<ANA".padding(toLength: 30, withPad: "<", startingAt: 0) : "I<UTOD231458907<<<<<<<<<<<<<<<7408122F1204159UTO<<<<<<<<<<<6ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
        let dg1 = Data([0x61, 93, 0x5F, 0x1F, 90]) + Data(zone.utf8)
        let dg2 = Data(base64Encoded: """
            dYHvf2GB6wIBAX9ggeShC4EBAocCAQGIAgAIXy6B00ZBQwAwMTAAAAAA0wABAAAAxQAAAAAAAAAAAAAAAAAAAAABAAACAAIA
            AAAAAAD/2P/gABBKRklGAAEBAAABAAEAAP/bAEMAAwICAgICAwICAgMDAwMEBgQEBAQECAYGBQYJCAoKCQgJCQoMDwwKCw4L
            CQkNEQ0ODxAQERAKDBITEhATDxAQEP/AAAsIAAIAAgEBEQD/xAAUAAEAAAAAAAAAAAAAAAAAAAAJ/8QAFxABAAMAAAAAAAAA
            AAAAAAAAAQARMf/aAAgBAQAAPwAsQKwn/9k=
            """, options: .ignoreUnknownCharacters)!
        let details = idnp.map { value in
            let count = UInt8(value.utf8.count)
            return Data([0x6B, count + 3, 0x5F, 0x10, count]) + Data(value.utf8)
        }
        return try IdentityDocument(dg1: dg1, dg2: dg2, dg11: details)
    }

    func testAccountAndOfflineRoundTrip() throws {
        let doc = try example()
        XCTAssertEqual(MobileIdentityVault.account(for: certificate), account)
        XCTAssertTrue(MobileIdentityVault.validAccount(account))
        for other in ["", account.uppercased(), String(account.dropLast()), "g" + account.dropFirst(), account + "0"] {
            XCTAssertFalse(MobileIdentityVault.validAccount(other))
        }
        let payload = try MobileIdentityVault.encode(doc)
        let copy = try MobileIdentityVault.decode((Data([0]) + payload).dropFirst(), account: doc.documentReference)
        XCTAssertEqual(copy.account, doc.documentReference)
        XCTAssertEqual(copy.document.documentNumber, doc.documentNumber)
        XCTAssertEqual(copy.document.portrait, doc.portrait)
        XCTAssertEqual(try MobileIdentityVault.encode(copy.document), payload)
        XCTAssertNil(payload.range(of: certificate))
    }

    func testOlderCertificateBoundCopiesStillOpenOnlyOnTheirOwnAccount() throws {
        let doc = try example()
        var payload = Data([1, UInt8(certificate.count >> 8), UInt8(certificate.count & 255)])
        payload.append(certificate)
        payload.append(try doc.savedPreview(certificateDER: certificate))
        let copy = try MobileIdentityVault.decode(payload, account: account)
        XCTAssertEqual(copy.account, account)
        XCTAssertEqual(copy.document.documentReference, doc.documentReference)
        XCTAssertThrowsError(try MobileIdentityVault.decode(payload, account: doc.documentReference))
        XCTAssertThrowsError(try MobileIdentityVault.decode(MobileIdentityVault.encode(doc), account: account))
    }

    func testDifferentDocumentsAreSeparatedEvenWithTheSamePortrait() throws {
        let doc = try example()
        let other = try example(second: true)
        let payload = try MobileIdentityVault.encode(doc)
        let second = try MobileIdentityVault.encode(other)
        XCTAssertEqual(doc.portrait, other.portrait)
        XCTAssertNotEqual(doc.documentReference, other.documentReference)
        XCTAssertThrowsError(try MobileIdentityVault.decode(payload, account: other.documentReference))
        XCTAssertThrowsError(try MobileIdentityVault.decode(second, account: doc.documentReference))
        XCTAssertEqual(try MobileIdentityVault.decode(second, account: other.documentReference).document.documentNumber,
                       other.documentNumber)
    }

    func testRejectsBrokenFramingAndCorruption() throws {
        let doc = try example()
        let account = doc.documentReference
        let payload = try MobileIdentityVault.encode(doc)
        for end in [0, 1, 2, 3, payload.count - 1] {
            XCTAssertThrowsError(try MobileIdentityVault.decode(payload.prefix(end), account: account))
        }
        for offset in [0, 1, 2, 3, 7, payload.count - 1] {
            var damaged = payload
            damaged[offset] ^= 0xFF
            XCTAssertThrowsError(try MobileIdentityVault.decode(damaged, account: account))
        }
        XCTAssertThrowsError(try MobileIdentityVault.decode(payload + Data([0]), account: account))
        XCTAssertThrowsError(try MobileIdentityVault.decode(Data(repeating: 1, count: 300_000), account: account))
    }

    @MainActor
    func testAutomaticPreviewOnlyForOneAccountAndOncePerForeground() async throws {
        let preview = MobileIdentityPreview()
        let result = MobileIdentityVault.Copy(try example())
        let second = MobileIdentityVault.Copy(try example(second: true))
        let saved = [result.account]
        XCTAssertFalse(preview.checkedAccounts)
        preview.check(saved: []) { _ in XCTFail("Unexpected unlock"); return nil }
        XCTAssertTrue(preview.checkedAccounts)
        preview.check(saved: saved + [second.account]) { _ in XCTFail("Must choose a card first"); return nil }
        XCTAssertNil(preview.copy)
        preview.check(saved: saved) { account in
            XCTAssertEqual(account, result.account)
            throw CancellationError()
        }
        while preview.unlocking { await Task.yield() }
        XCTAssertNil(preview.copy)
        preview.check(saved: saved) { _ in XCTFail("Face ID must not loop"); return nil }
        XCTAssertFalse(preview.unlocking)
        preview.clear()
        preview.check(saved: saved) { _ in result }
        while preview.unlocking { await Task.yield() }
        XCTAssertEqual(preview.matching(requiresHolder: false, holder: nil)?.account, result.account)
        XCTAssertNil(preview.matching(requiresHolder: true, holder: nil))
        XCTAssertNil(preview.matching(requiresHolder: true, holder: "other"))
        preview.clear()
        XCTAssertNil(preview.copy)
        XCTAssertTrue(preview.accounts.isEmpty)
        XCTAssertFalse(preview.checkedAccounts)
    }

    @MainActor
    func testPreviewRejectsStaleAuthenticationAndForgetsDeletedCopy() async throws {
        let preview = MobileIdentityPreview()
        let result = MobileIdentityVault.Copy(try example())
        let second = MobileIdentityVault.Copy(try example(second: true))
        preview.check(saved: [result.account]) { _ in second }
        while preview.unlocking { await Task.yield() }
        XCTAssertNil(preview.copy)
        preview.clear()
        preview.check(saved: [result.account]) { _ in result }
        preview.show(second, accounts: [result.account, second.account])
        await Task.yield()
        XCTAssertEqual(preview.copy?.account, second.account)
        preview.refresh([result.account])
        XCTAssertNil(preview.copy)
        preview.clear()
        preview.check(saved: [result.account]) { _ in result }
        preview.clear()
        await Task.yield()
        XCTAssertNil(preview.copy)
        XCTAssertFalse(preview.unlocking)
    }

    // Minimal fictional subject using the same shape as MobileIdentitySample.
    private func sharingCertificate(serial: UInt8 = 1) -> Data {
        func tlv(_ tag: UInt8, _ bytes: Data) -> Data { Data([tag, UInt8(bytes.count)]) + bytes }
        let identifier = tlv(0x06, Data([0x55, 4, 5])) + tlv(0x0C, Data("0000000000000".utf8))
        let subject = tlv(0x30, tlv(0x31, tlv(0x30, identifier)))
        let empty = tlv(0x30, Data())
        let key = tlv(0x30, empty + tlv(0x03, Data([0, 1])))
        let fields = tlv(0x02, Data([serial])) + empty + empty + empty + subject + key
        return tlv(0x30, tlv(0x30, fields))
    }

    @MainActor
    private func expectFailure(_ code: PhoneSignerFailureCode, file: StaticString = #filePath, line: UInt = #line,
                               _ operation: () async throws -> Data) async {
        do {
            _ = try await operation()
            XCTFail("Shared a protected copy", file: file, line: line)
        } catch {
            XCTAssertEqual(PhoneSignerFailure(cardError: error).code, code, file: file, line: line)
        }
    }

    @MainActor
    func testShareUnlocksOnlyTheChosenCopyAndAsksAgainEveryTime() async throws {
        let der = sharingCertificate()
        let saved = MobileIdentityVault.Copy(try example(second: true, idnp: "0000000000000"))
        let accounts = [try example().documentReference, saved.account]
        var events = [String]()
        for _ in 0..<2 {
            let request = MobileIdentityShare(computer: "Computer", accounts: accounts)
            let payload = try await request.payload(for: der, currentCertificate: { der }, approve: {
                events.append("approve")
                return saved.account
            }, unlock: { account in
                events.append("unlock")
                XCTAssertEqual(account, saved.account)
                return saved
            })
            XCTAssertEqual(payload, try saved.document.savedPreview(certificateDER: der))
            XCTAssertThrowsError(try IdentityDocument(savedPreview: payload, certificateDER: sharingCertificate(serial: 2)))
        }
        XCTAssertEqual(events, ["approve", "unlock", "approve", "unlock"])
    }

    @MainActor
    func testMissingCopyOrDeclineNeverUnlocks() async throws {
        let der = sharingCertificate()
        let accounts = [try example().documentReference]
        for saved in [[], accounts] {
            let request = MobileIdentityShare(computer: "Computer", accounts: saved)
            await expectFailure(saved.isEmpty ? .noCard : .declined) {
                try await request.payload(for: der, currentCertificate: { der }, approve: {
                    XCTAssertFalse(saved.isEmpty)
                    return nil
                }, unlock: { _ in XCTFail("Unexpected unlock"); return nil })
            }
        }
        let preview = MobileIdentityPreview()
        preview.suppressAutomaticUnlock()
        preview.check(saved: accounts) { _ in XCTFail("Unexpected home unlock"); return nil }
        XCTAssertFalse(preview.unlocking)
    }

    @MainActor
    func testShareChecksLiveCertificateBeforeAndAfterUnlock() async throws {
        let der = sharingCertificate(), other = sharingCertificate(serial: 2)
        let saved = MobileIdentityVault.Copy(try example(second: true, idnp: "0000000000000"))
        let request = MobileIdentityShare(computer: "Computer", accounts: [saved.account])
        for change in 0...2 {
            var live = change == 0 ? other : der
            await expectFailure(.cardChanged) {
                try await request.payload(for: der, currentCertificate: { live }, approve: {
                    XCTAssertGreaterThan(change, 0)
                    if change == 1 { live = other }
                    return saved.account
                }, unlock: { _ in
                    XCTAssertEqual(change, 2)
                    live = other
                    return saved
                })
            }
        }
        let cancelled = Task { @MainActor in
            try await request.payload(for: der, currentCertificate: { der }, approve: { saved.account }, unlock: { _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return saved
            })
        }
        await expectFailure(.cancelled) { try await cancelled.value }
    }

    @MainActor
    func testShareRequiresMatchingHolderAndSelectedAccount() async throws {
        let der = sharingCertificate()
        for number in [nil, "0000000000001", "0000000000000"] {
            let copy = MobileIdentityVault.Copy(try example(second: true, idnp: number))
            let selected = number == "0000000000000" ? try example().documentReference : copy.account
            let request = MobileIdentityShare(computer: "Computer", accounts: [selected])
            await expectFailure(.cardChanged) {
                try await request.payload(for: der, currentCertificate: { der },
                                          approve: { selected }, unlock: { _ in copy })
            }
        }
    }
}
