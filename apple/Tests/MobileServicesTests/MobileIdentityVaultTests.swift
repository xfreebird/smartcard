import XCTest
import Security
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

    // Fictional X.509 subject serialNumber=0000000000000, public certificate only.
    private let cardCertificate = Data(base64Encoded: """
        MIIBTzCB96ADAgECAgEBMAoGCCqGSM49BAMCMBgxFjAUBgNVBAUTDTAwMDAwMDAwMDAwMDAwHhcNMjYxMjIzMTYwNTU3WhcN
        MjcwMTIyMTYwNTU3WjAYMRYwFAYDVQQFEw0wMDAwMDAwMDAwMDAwMFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE5bEzPMaQ
        rRLWuL8XhoAm4mxkts8KPJDXpnRsbddwqn6R8QJh1bCxm9Qw4PTEsuKwBf/UGO+YVoaGgY8268VkP6MyMDAwHQYDVR0OBBYE
        FDdnc0I01DJL3dCo3ztVp5m6bEs6MA8GA1UdEwEB/wQFMAMBAf8wCgYIKoZIzj0EAwIDRwAwRAIgYsnKrcBjI/l4Q+b7ZpeQ
        FyyxI2TcwnheA0CazCrxUDYCIHrMWPZJHg5Tnje5oSL3FbThi+0hBuewZ3btQLW1iVii
        """, options: .ignoreUnknownCharacters)!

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
        XCTAssertNil(copy.certificateDER)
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
        XCTAssertEqual(copy.certificateDER, certificate)
        XCTAssertNil(copy.certificateReference, "Reading a legacy copy must not invent a matching holder.")
        XCTAssertTrue(copy.registrationAccounts.isEmpty)
        XCTAssertEqual(copy.document.documentReference, doc.documentReference)
        XCTAssertThrowsError(try MobileIdentityVault.decode(payload, account: doc.documentReference))
        XCTAssertThrowsError(try MobileIdentityVault.decode(MobileIdentityVault.encode(doc), account: account))
    }

    func testBothExistingFormatsKeepTheirKeysAndUseTheSameCertificateReference() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let card = MobileIdentityVault.account(for: cardCertificate)
        var old = Data([1, UInt8(cardCertificate.count >> 8), UInt8(cardCertificate.count & 255)])
        old.append(cardCertificate)
        old.append(try document.savedPreview(certificateDER: cardCertificate))
        let v1 = try MobileIdentityVault.decode(old, account: card)
        XCTAssertEqual(v1.certificateReference, card)
        XCTAssertEqual(v1.account, card)

        let bytes = try MobileIdentityVault.encode(document)
        let v2 = try MobileIdentityVault.decode(bytes, account: document.documentReference)
        XCTAssertNil(v2.certificateReference)
        let readAgain = MobileIdentityVault.Copy(document, certificateDER: cardCertificate)
        XCTAssertEqual(readAgain.account, v2.account)
        XCTAssertEqual(readAgain.certificateReference, card)
        XCTAssertEqual(try MobileIdentityVault.encode(readAgain.document), bytes)
        XCTAssertEqual(v1.document.documentReference, v2.account)
        XCTAssertNotEqual(v1.account, v2.account)
        // An unlocked v1 payload can identify only itself and its exact v2 counterpart.
        XCTAssertEqual(v1.registrationAccounts, [card, v2.account])
        XCTAssertTrue(v2.registrationAccounts.isEmpty)
        XCTAssertEqual(readAgain.registrationAccounts, [v2.account])
    }

    func testReaderRecoversMatchingCertificateAfterSlotReset() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let reference = MobileIdentityVault.account(for: cardCertificate)
        let sources: [(chip: Data?, current: Data?)] = [
            (nil, cardCertificate), (cardCertificate, nil), (cardCertificate, cardCertificate)
        ]
        for source in sources {
            let copy = try MobileIdentityVault.Copy.readerResult(document, selected: cardCertificate,
                                                                 chip: source.chip, current: source.current)
            XCTAssertEqual(copy.certificateDER, cardCertificate)
            XCTAssertEqual(copy.certificateReference, reference)
            XCTAssertEqual(copy.registrationAccounts, [document.documentReference])
        }
    }

    func testReaderWithoutFreshCertificatePreservesDocumentWithoutRegistering() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let copy = try MobileIdentityVault.Copy.readerResult(document, selected: cardCertificate,
                                                             chip: nil, current: nil)
        XCTAssertEqual(copy.document.documentReference, document.documentReference)
        XCTAssertEqual(copy.document.portrait, document.portrait)
        XCTAssertNil(copy.certificateDER)
        XCTAssertNil(copy.certificateReference)
        XCTAssertTrue(copy.registrationAccounts.isEmpty)
    }

    func testReaderRejectsChangedCertificateOrWrongHolder() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let other = sharingCertificate(serial: 2)
        XCTAssertTrue(document.matchesSigningCertificate(other))
        let sources: [(chip: Data?, current: Data?)] = [
            (nil, other), (other, nil), (cardCertificate, other), (other, cardCertificate), (other, other)
        ]
        for source in sources {
            XCTAssertThrowsError(try MobileIdentityVault.Copy.readerResult(document, selected: cardCertificate,
                                                                          chip: source.chip, current: source.current)) {
                XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
            }
        }
        let wrongHolder = try example(second: true, idnp: "0000000000001")
        XCTAssertThrowsError(try MobileIdentityVault.Copy.readerResult(wrongHolder, selected: cardCertificate,
                                                                      chip: nil, current: cardCertificate)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
        }
    }

    func testRegistrationWithoutPINRequiresLegacyKeyOrLinkedDocumentMarker() throws {
        let reference = MobileIdentityVault.account(for: cardCertificate)
        let document = try example(second: true, idnp: "0000000000000").documentReference
        let unrelated = try example().documentReference
        let v1 = [reference: "", unrelated: ""]
        let v2 = [document: reference, unrelated: ""]
        for index in [v1, v2, [reference: reference, document: reference]] {
            XCTAssertTrue(MobileIdentityVault.hasRegistration(for: cardCertificate, in: index))
            XCTAssertFalse(MobileIdentityVault.hasRegistration(for: certificate, in: index))
        }
        let missing: [[String: String]] = [[:], [document: "", unrelated: account], [reference: account]]
        for index in missing {
            XCTAssertFalse(MobileIdentityVault.hasRegistration(for: cardCertificate, in: index))
        }
    }

    func testCertificateDiscoverySeparatesChangedIdentifierFromWrongApplication() throws {
        let first = Data([1, 2, 3, 4])
        let discovery = try XCTUnwrap(MobileCertificateDiscovery(identifier: first))
        XCTAssertNil(MobileCertificateDiscovery(identifier: Data()))
        let application = "A000000077030C60000000FE00000500"
        XCTAssertEqual(discovery.selection(identifier: first, application: application.lowercased()), .sameTag)
        XCTAssertEqual(discovery.selection(identifier: Data(), application: application), .missingIdentifier)
        XCTAssertEqual(discovery.selection(identifier: Data([1, 2, 3, 5]), application: application), .identifierChanged)
        XCTAssertEqual(discovery.selection(identifier: first, application: "A0000002471001"), .wrongApplication)
        XCTAssertEqual(discovery.selection(identifier: Data([9]), application: ""), .wrongApplication)
    }

    func testRotatedTagAcceptsMatchingDocumentWithoutPromptAndRejectsConflictingRecords() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let copy = MobileIdentityVault.Copy(document, certificateDER: cardCertificate)
        let ref = try XCTUnwrap(copy.certificateReference)
        let key = copy.account
        func review(_ links: [String: String], _ target: String? = nil) throws {
            try copy.validateRediscoveredCard(markers: links, expected: target, unlocked: nil)
        }
        XCTAssertNoThrow(try review([:]))
        XCTAssertNoThrow(try review([key: ""]))
        XCTAssertNoThrow(try review([key: ""], key))
        XCTAssertNoThrow(try review([key: ref]))
        XCTAssertNoThrow(try review([key: ref], key))
        let other = String(repeating: "b", count: 64)
        XCTAssertThrowsError(try review([:], key))
        XCTAssertThrowsError(try review([other: ""], other))
        XCTAssertThrowsError(try review([key: other]))
        XCTAssertThrowsError(try review([other: ref]))
        XCTAssertThrowsError(try review([key: "", other: ref], key))
        let mismatch = MobileIdentityVault.Copy(try example(second: true, idnp: "1111111111111"),
                                                 certificateDER: cardCertificate)
        XCTAssertThrowsError(try mismatch.validateRediscoveredCard(markers: [:], expected: nil, unlocked: nil))
    }

    func testChangedTagRequiresAnExactUnlockedLegacyDocumentBeforeReuse() throws {
        let doc = try example(second: true, idnp: "0000000000000")
        let copy = MobileIdentityVault.Copy(doc, certificateDER: cardCertificate)
        let ref = try XCTUnwrap(copy.certificateReference)
        let markers = [ref: ""]
        XCTAssertThrowsError(try copy.validateRediscoveredCard(markers: markers, expected: ref, unlocked: nil))
        var old = Data([1, UInt8(cardCertificate.count >> 8), UInt8(cardCertificate.count & 255)])
        old.append(cardCertificate)
        old.append(try doc.savedPreview(certificateDER: cardCertificate))
        let unlocked = try MobileIdentityVault.decode(old, account: ref)
        XCTAssertNoThrow(try copy.validateRediscoveredCard(markers: markers, expected: ref, unlocked: unlocked))
        let other = MobileIdentityVault.Copy(try example(second: false, idnp: "0000000000000"),
                                               certificateDER: cardCertificate)
        XCTAssertNotEqual(other.account, copy.account)
        XCTAssertThrowsError(try other.validateRediscoveredCard(markers: markers, expected: ref, unlocked: unlocked))
    }

    func testNewDocumentIsADraftUntilSavedAndExistingCopiesAreRecognized() throws {
        let doc = try example(second: true, idnp: "0000000000000")
        let read = MobileIdentityVault.Copy(doc, certificateDER: cardCertificate)
        let reference = try XCTUnwrap(read.certificateReference)
        let known = [cardCertificate]
        let fresh = MobileIdentityIndex(certificates: known)
        XCTAssertFalse(fresh.containsDocument(read))
        XCTAssertFalse(fresh.confirmsSave(read))
        XCTAssertTrue(MobileIdentityIndex([reference: ""]).containsDocument(read))
        let unlinked = MobileIdentityIndex([read.account: ""], certificates: known)
        XCTAssertTrue(unlinked.containsDocument(read))
        XCTAssertTrue(unlinked.confirmsSave(.init(doc)))
        XCTAssertFalse(unlinked.confirmsSave(read))
        let linked = [read.account: reference]
        XCTAssertFalse(MobileIdentityIndex(linked).confirmsSave(read))
        XCTAssertTrue(MobileIdentityIndex(linked, certificates: known).confirmsSave(read))
        XCTAssertFalse(MobileIdentityIndex([read.account: account], certificates: known).confirmsSave(read))
    }

    func testFreshReadConfirmsOnlyARegisteredCertificateAndExactSavedBinding() throws {
        let doc = try example(second: true, idnp: "0000000000000")
        let read = MobileIdentityVault.Copy(doc, certificateDER: cardCertificate)
        let ref = try XCTUnwrap(read.certificateReference)
        let other = Data("second certificate".utf8)
        let otherRef = MobileIdentityVault.account(for: other)
        let known = [cardCertificate, other]
        let unlinked = MobileIdentityIndex([read.account: ""], certificates: known)
        XCTAssertEqual(unlinked.candidates(for: cardCertificate), [read.account])
        XCTAssertFalse(unlinked.confirmsLink(account: read.account, certificate: cardCertificate))
        let linked = [read.account: ref]
        XCTAssertFalse(MobileIdentityIndex(linked).confirmsLink(account: read.account, certificate: cardCertificate))
        let index = MobileIdentityIndex(linked, certificates: known)
        XCTAssertTrue(index.confirmsLink(account: read.account, certificate: cardCertificate))
        XCTAssertFalse(index.confirmsLink(account: read.account, certificate: other))
        XCTAssertFalse(index.confirmsLink(account: ref, certificate: cardCertificate))
        for marker in ["", ref] {
            let legacy = MobileIdentityIndex([ref: marker], certificates: known)
            XCTAssertTrue(legacy.confirmsLink(account: ref, certificate: cardCertificate))
        }
        let conflict = MobileIdentityIndex([ref: otherRef], certificates: known)
        XCTAssertFalse(conflict.confirmsLink(account: ref, certificate: other))
        XCTAssertFalse(conflict.confirmsLink(account: ref, certificate: cardCertificate))
    }

    func testExplicitLinkRequiresTheChosenCopyAndAConsistentCertificate() throws {
        let doc = try example(second: true, idnp: "0000000000000")
        let read = MobileIdentityVault.Copy(doc, certificateDER: cardCertificate)
        let legacy = try XCTUnwrap(read.certificateReference)
        let unrelated = String(repeating: "a", count: 64)
        let index = [legacy: "", read.account: "", unrelated: ""]
        XCTAssertTrue(read.matchesSavedCopy(read.account, markers: index))
        XCTAssertTrue(read.matchesSavedCopy(legacy, markers: index))
        XCTAssertEqual(read.usingSavedAccount(in: [legacy], preferred: nil).account, legacy)
        XCTAssertEqual(read.usingSavedAccount(in: [legacy, read.account], preferred: nil).account, read.account)
        XCTAssertEqual(read.usingSavedAccount(in: [legacy, read.account], preferred: legacy).account, legacy)
        XCTAssertEqual(read.usingSavedAccount(in: [unrelated], preferred: nil).account, read.account)
        XCTAssertTrue(read.matchesSavedCopy(read.account, markers: [read.account: legacy]))
        XCTAssertFalse(read.matchesSavedCopy(unrelated, markers: index))
        XCTAssertFalse(read.matchesSavedCopy(read.account, markers: [:]))
        XCTAssertFalse(read.matchesSavedCopy(read.account, markers: [read.account: unrelated]))
        XCTAssertFalse(MobileIdentityVault.Copy(doc).matchesSavedCopy(read.account, markers: index))
    }

    func testLinkRequiresAnX509CertificateAndMatchingHolder() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let other = try example(second: true, idnp: "0000000000001")
        XCTAssertNil(MobileIdentityVault.Copy(other, certificateDER: cardCertificate).certificateReference)
        XCTAssertTrue(document.matchesSigningCertificate(sharingCertificate()))
        XCTAssertNil(MobileIdentityVault.Copy(document, certificateDER: sharingCertificate()).certificateReference)
        XCTAssertNil(MobileIdentityVault.Copy(document, certificateDER: Data()).certificateReference)
    }

    func testIndexKeepsUnlinkedAndUnknownMarkersWithoutAssociatingThem() throws {
        let first = try example().documentReference
        let second = try example(second: true).documentReference
        let key = kSecAttrAccount as String, link = kSecAttrGeneric as String
        let card = MobileIdentityVault.account(for: cardCertificate)
        XCTAssertEqual(MobileIdentityVault.Marker(nil), .unlinked)
        XCTAssertEqual(MobileIdentityVault.Marker(Data(card.utf8)), .linked(card))
        for invalid in [card as Any, Data(), Data(card.uppercased().utf8), Data(card.utf8.dropFirst()), Data([0xFF])] {
            XCTAssertEqual(MobileIdentityVault.Marker(invalid), .unknown)
            let markers: [[String: Any]] = [
                [key: first], [key: second, link: Data(card.utf8)], [key: account, link: invalid],
                [key: "malformed", link: Data(card.utf8)], [link: Data(card.utf8)]
            ]
            XCTAssertEqual(MobileIdentityVault.cardIndex(markers: markers), [first: "", second: card, account: ""])
        }
    }

    func testRepeatedReadsOnlyFillMissingMetadataAndNeverReplaceAnotherLink() {
        let card = MobileIdentityVault.account(for: cardCertificate)
        var updates = [Data]()
        func store(_ bytes: Data) -> Bool { updates.append(bytes); return true }
        XCTAssertTrue(MobileIdentityVault.Marker(nil).attach(card, update: store))
        let linked = MobileIdentityVault.Marker(updates.first)
        XCTAssertTrue(linked.attach(card, update: store))
        XCTAssertFalse(linked.attach(account, update: store))
        XCTAssertFalse(MobileIdentityVault.Marker(Data([1])).attach(card, update: store))
        XCTAssertFalse(MobileIdentityVault.Marker(nil).attach("bad", update: store))
        XCTAssertEqual(updates, [Data(card.utf8)])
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

    func testReviewBecomesSavedOnlyForThisDocumentAndNotJustItsSigningCertificate() throws {
        let document = try example(second: true, idnp: "0000000000000")
        let copy = MobileIdentityVault.Copy(document, certificateDER: cardCertificate)
        let signingAccount = try XCTUnwrap(copy.certificateReference)
        let other = MobileIdentityVault.Copy(try example()).account
        var result = MobileIdentityResult.chip(copy)
        XCTAssertEqual(result.page(accounts: [], adding: true), .review)
        XCTAssertEqual(result.page(accounts: [other, signingAccount], adding: true), .review)
        result.background()
        XCTAssertEqual(result.page(accounts: [other], adding: true), .review)
        XCTAssertEqual(result.page(accounts: [other, copy.account], adding: true), .savedCard)
        XCTAssertEqual(MobileIdentityResult.saved(copy).page(accounts: [copy.account], adding: false), .savedCard)
        let photoOnly = MobileIdentityResult.chip(.init(document))
        XCTAssertEqual(photoOnly.page(accounts: [], adding: false), .review)
        XCTAssertEqual(photoOnly.page(accounts: [copy.account], adding: false), .savedCard)
    }

    func testAppSwitchKeepsFreshChipReadAndRelocksSavedCopyOfSameCard() throws {
        let copy = MobileIdentityVault.Copy(try example())
        var result = MobileIdentityResult.chip(copy)
        result.background()
        XCTAssertNil(result.takeLockedAccount(in: [copy.account]))
        XCTAssertFalse(result.fromSaved)
        XCTAssertEqual(result.copy?.account, copy.account)
        XCTAssertEqual(result.copy?.document.portrait, copy.document.portrait)

        result = .saved(copy)
        XCTAssertTrue(result.fromSaved)
        result.background()
        XCTAssertNil(result.copy)
        result.background()
        XCTAssertEqual(result.takeLockedAccount(in: ["another", copy.account]), copy.account)
        XCTAssertNil(result.takeLockedAccount(in: [copy.account]))
        XCTAssertNil(result.copy)
    }

    func testResumeNeverOpensAnotherCardOrRestartsFaceIDOnInactivity() {
        var result = MobileIdentityResult.unlocking("first")
        XCTAssertNil(result.takeLockedAccount(in: ["first"]))
        result.background()
        XCTAssertNil(result.takeLockedAccount(in: ["second"]))
        XCTAssertNil(result.takeLockedAccount(in: ["first"]))
        XCTAssertNil(result.copy)
        result = .unlocking("second")
        result.background()
        XCTAssertEqual(result.takeLockedAccount(in: ["first", "second"]), "second")
    }

    @MainActor
    func testSelectedCardUsesItsOwnSavedCopyEvenForTwoCardsWithSameHolder() async throws {
        let holder = "0000000000000"
        let first = sharingCertificate(), second = sharingCertificate(serial: 2)
        let copy = MobileIdentityVault.Copy(try example(second: true, idnp: holder))
        let other = try example().documentReference
        let index = MobileIdentityIndex([copy.account: MobileIdentityVault.account(for: first),
                                         other: MobileIdentityVault.account(for: second)],
                                        certificates: [first, second])
        let preview = MobileIdentityPreview()
        preview.check(index, certificate: first) { account in
            XCTAssertEqual(account, copy.account)
            return copy
        }
        while preview.unlocking { await Task.yield() }
        XCTAssertEqual(preview.matching(requiresHolder: true, holder: holder, certificate: first)?.account, copy.account)
        XCTAssertNil(preview.matching(requiresHolder: true, holder: holder, certificate: second))
        XCTAssertEqual(index.candidates(for: second), [other])
        preview.refresh(MobileIdentityIndex([other: MobileIdentityVault.account(for: second)]))
        XCTAssertNil(preview.copy)
    }

    func testLegacyUnlinkedPhotosStayAccessibleAndDoNotOverrideAnExactBinding() {
        let first = sharingCertificate(), second = sharingCertificate(serial: 2)
        let legacy = MobileIdentityVault.account(for: first)
        let standalone = String(repeating: "a", count: 64)
        let index = MobileIdentityIndex([legacy: "", standalone: ""], certificates: [first, second])
        XCTAssertEqual(index.candidates(for: first), [legacy])
        XCTAssertEqual(index.candidates(for: second), [standalone])
        XCTAssertEqual(Set(index.candidates(for: nil)), [legacy, standalone])
        let conflict = MobileIdentityIndex([legacy: MobileIdentityVault.account(for: second)], certificates: [first, second])
        XCTAssertTrue(conflict.candidates(for: first).isEmpty)
        XCTAssertTrue(conflict.candidates(for: second).isEmpty)
        XCTAssertEqual(conflict.accounts, [legacy])
    }

    @MainActor
    func testCannotShareCertificateBoundCopyWithAnotherCardOfTheSameHolder() async throws {
        let original = sharingCertificate(), other = sharingCertificate(serial: 2)
        let copy = MobileIdentityVault.Copy(try example(second: true, idnp: "0000000000000"), certificateDER: original)
        let request = MobileIdentityShare(computer: "Computer", accounts: [copy.account])
        await expectFailure(.cardChanged) {
            try await request.payload(for: other, currentCertificate: { other }, approve: { copy.account },
                                      unlock: { _ in copy })
        }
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
