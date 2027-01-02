import XCTest
@testable import MoldSignKit

final class IdentityDocumentTests: XCTestCase {
    // ICAO Doc 9303 Part 5, Appendix A, Figure A-2. Only synthetic data ever goes into these tests.
    private let number = "I<UTOD231458907<<<<<<<<<<<<<<<"
    private let dates = "7408122F1204159UTO<<<<<<<<<<<6"
    private let namesLine = "ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
    // Four greyscale pixels (0, 1, 2, 3) encoded as 2×2 JPEG and JP2 by ImageMagick and OpenJPEG.
    private let jpeg = Data(base64Encoded: """
        /9j/4AAQSkZJRgABAQAAAQABAAD/2wBDAAMCAgICAgMCAgIDAwMDBAYEBAQEBAgGBgUGCQgKCgkICQkKDA8MCgsOCwkJDRENDg8QEBEQCgwSExIQEw8QEBD/wAALCAACAAIBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABcQAQADAAAAAAAAAAAAAAAAAAEAETH/2gAIAQEAAD8ALECsJ//Z
        """)!
    private let jp2 = Data(base64Encoded: """
        AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAAgAAAAIAAQcHAAAAAAAPY29scgEAAAAAABEAAACJanAyY/9P/1EAKQAAAAAAAgAAAAIAAAAAAAAAAAAAAAIAAAACAAAAAAAAAAAAAQcBAf9SAAwAAAABAAAEBAAB/1wABEBA/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40/5AACgAAAAAAFwAB/5PfgDAHgVdZN6f/2Q==
        """)!

    private func big(_ value: Int, _ size: Int) -> Data {
        Data((0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
    }

    private func tlv(_ tag: Int, _ data: Data) -> Data {
        let size = data.count < 128 ? 0 : data.count <= 255 ? 1 : data.count <= 65_535 ? 2 : 3
        var encoded = big(tag, tag <= 255 ? 1 : 2)
        if size > 0 { encoded.append(0x80 | UInt8(size)) }
        encoded += big(data.count, max(1, size))
        return encoded + data
    }

    private func dg1(_ zone: String) -> Data {
        tlv(0x61, tlv(0x5F1F, Data(zone.utf8)))
    }

    private func face(_ image: Data, format: UInt8 = 0, points: Int = 0) -> Data {
        var block = big(32 + 8 * points + image.count, 4) + big(points, 2) + Data(repeating: 0, count: 14)
        // A JPEG marker in a feature block must never be mistaken for the image.
        for _ in 0..<points { block += Data([0xFF, 0xD8, 0xFF, 0, 0, 0, 0, 0]) }
        block += Data([1, format, 0, 2, 0, 2, 0, 0, 0, 0, 0, 0])
        return block + image
    }

    private func record(_ blocks: Data, count: Int = 1) -> Data {
        Data([70, 65, 67, 0, 48, 49, 48, 0]) + big(14 + blocks.count, 4) + big(count, 2) + blocks
    }

    private func dg2(_ record: Data, tag: Int = 0x5F2E, count: UInt8 = 1) -> Data {
        let header = tlv(0xA1, Data([0x81, 1, 2, 0x87, 2, 1, 1, 0x88, 2, 0, 8]))
        let template = tlv(0x7F60, header + tlv(tag, record))
        return tlv(0x75, tlv(0x7F61, Data([2, 1, count]) + template))
    }

    private func parse(_ first: Data? = nil, _ second: Data? = nil, _ details: Data? = nil) throws -> IdentityDocument {
        try IdentityDocument(dg1: first ?? dg1(number + dates + namesLine), dg2: second ?? dg2(record(face(jpeg))), dg11: details)
    }

    func testDisplayedSignatureRequiresOneBoundedJPEG() throws {
        let image = tlv(0x5F43, jpeg)
        let count = Data([2, 1, 1])
        XCTAssertEqual(try IdentityDocument.handwriting(tlv(0x67, count + image)), jpeg)
        let malformed: [Data] = [
            count + image + image,
            Data([2, 1, 2]) + image,
            count + tlv(0x5F43, jp2),
            count + tlv(0x5F43, Data(jpeg.dropLast())),
            count + tlv(0x5F40, jpeg),
        ]
        for invalid in malformed {
            XCTAssertThrowsError(try IdentityDocument.handwriting(tlv(0x67, invalid)))
        }
    }

    #if canImport(Security) || os(Linux)
    private func romanianImageFiles(_ signer: ROSigningFixture, withSignature: Bool = true) throws -> [UInt16: Data] {
        let zone = (number + dates + namesLine).replacingOccurrences(of: "UTO", with: "ROU")
        var files: [UInt16: Data] = [0x0101: dg1(zone), 0x0102: dg2(record(face(jpeg)))]
        if withSignature { files[0x0107] = tlv(0x67, Data([2, 1, 1]) + tlv(0x5F43, jpeg)) }
        let hashes = files.keys.sorted().reduce(into: Data()) { result, key in
            result += DER.seq(DER.tlv(2, Data([UInt8(key & 255)])) + DER.tlv(4, files[key]!.sha256()))
        }
        let lds = DER.seq(Data([2, 1, 0]) + DER.seq(DER.tlv(6, PAdESSigner.oidSha256)) + DER.seq(hashes))
        let type = DER.tlv(6, Data(hex: "678108010101"))
        let fields = try CertFields(signer.certificate)
        let sid = DER.seq(fields.issuerDER + fields.serialTLV)
        let attrs = DER.seq(DER.tlv(6, PAdESSigner.oidContentType) + DER.tlv(0x31, type))
            + DER.seq(DER.tlv(6, PAdESSigner.oidMessageDigest) + DER.tlv(0x31, DER.tlv(4, try CEIPrimitives.hash(lds, bits: 384))))
        let digest = try CEIPrimitives.hash(DER.tlv(0x31, attrs), bits: 384)
        let signature = try CEISignature.der(fromRaw: signer.sign(digest))
        let version = Data([2, 1, 1]), algorithm = DER.seq(DER.tlv(6, RomanianCMS.sha384OID))
        let info = DER.seq(version + sid + algorithm + DER.tlv(0xA0, attrs)
                           + DER.seq(DER.tlv(6, RomanianCMS.ecdsaSHA384OID)) + DER.tlv(4, signature))
        let signed = DER.seq(Data([2, 1, 3]) + DER.tlv(0x31, algorithm)
                             + DER.seq(type + DER.tlv(0xA0, DER.tlv(4, lds)))
                             + DER.tlv(0xA0, signer.certificate) + DER.tlv(0x31, info))
        files[0x011D] = DER.tlv(0x77, DER.seq(DER.tlv(6, PAdESSigner.oidIdSignedData) + DER.tlv(0xA0, signed)))
        return files
    }

    private func imagePeer(files: [UInt16: Data], signer: ROSigningFixture, contact: Bool) throws -> PACETestPeer {
        let peer = try PACETestPeer()
        peer.isLocalReader = contact
        let national = ROContactFixture(certificate: signer.certificate)
        var selected: Data?
        peer.application = { command in
            if command[1] == 0xA4 && command[2] == 4 {
                if command.dropFirst(5) == RomanianCEIProfile.genericAID { return Data(hex: "9000") }
                XCTAssertEqual(command.suffix(7), Data(hex: "A0000002471001"))
                return Data(hex: "9000")
            }
            if command[1] == 0xA4 && command[2] == 2 {
                let id = UInt16(command[5]) << 8 | UInt16(command[6])
                if id == 0xCE8E { selected = signer.certificate }
                else { selected = files[id] }
                return selected == nil ? Data(hex: "6A82") : Data(hex: "9000")
            }
            if command[1] == 0xB0, let selected {
                let offset = Int(command[2]) * 256 + Int(command[3])
                let end = offset + Int(command[4])
                guard end <= selected.count else { throw RomanianCEIError.invalidResponse }
                return selected.subdata(in: offset..<end) + Data(hex: "9000")
            }
            return try national.transmit(command)
        }
        if contact { peer.contactApplet = national.transmit }
        return peer
    }

    func testPairedCEIImagesRequireTheAnnouncedCardAndIntactChipFiles() async throws {
        let signer = try ROSigningFixture()
        let der = signer.certificate
        let peer = try imagePeer(files: romanianImageFiles(signer), signer: signer, contact: false)
        let images = try RomanianCEIImages.read(on: peer, access: .nfc, can: "246810",
                                                expectedCertificate: der, forPhone: true)
        let payload = try XCTUnwrap(images.phonePayload)
        let phoneKey = PhoneSignerIdentityKey(), computerKey = PhoneSignerIdentityKey()
        let host = PhoneSignerPhoneHost(phoneName: "Phone", certificate: { der }, sign: { _, _, _ in
            XCTFail("An image request must never sign")
            throw RomanianCEIError.invalidResponse
        }, sharePreview: { cert, computer in
            XCTAssertEqual(cert, der)
            XCTAssertEqual(computer.key, computerKey.publicKey)
            return payload
        })
        guard case .identity(nil, _, _, _, _) = await host.identity(der) else {
            return XCTFail("Older computers should not be offered a CEI")
        }
        let (computerLink, phoneLink) = LoopbackLink.pair()
        let serving = Task {
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey,
                computers: [PhoneSignerPeer(key: computerKey.publicKey, name: "Computer")], host: host)
        }
        let session = try await PhoneSignerComputerSession.open(link: computerLink, identity: computerKey,
            phone: PhoneSignerPeer(key: phoneKey.publicKey, name: "Phone"), computerName: "Computer")
        defer { session.close(); serving.cancel() }
        let bytes = try await session.requestPreview(certificateDER: der)
        let received = try RomanianCEIImages.fromPhone(bytes, certificateDER: der)
        XCTAssertEqual(received.portrait, jpeg)
        XCTAssertEqual(received.handwriting, jpeg)
        XCTAssertNil(received.phonePayload)
        XCTAssertThrowsError(try RomanianCEIImages.fromPhone(bytes + Data([0]), certificateDER: der))
        var other = der
        other[other.count - 1] ^= 1
        XCTAssertThrowsError(try RomanianCEIImages.fromPhone(bytes, certificateDER: other))
        for index in [4, 36, bytes.count - 1] {
            var corrupt = bytes
            corrupt[index] ^= 1
            XCTAssertThrowsError(try RomanianCEIImages.fromPhone(corrupt, certificateDER: der))
        }
        XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
    }

    func testRomanianImagesBindHandwritingToTheSigningCertificate() throws {
        let signer = try ROSigningFixture()
        let files = try romanianImageFiles(signer)
        let pdf = try Fixtures.data("unsigned.pdf")
        for contact in [false, true] {
            let peer = try imagePeer(files: files, signer: signer, contact: contact)
            let images = try RomanianCEIImages.read(on: peer, access: contact ? .contact : .nfc,
                                                    can: "246810", expectedCertificate: contact ? signer.certificate : nil)
            XCTAssertNil(images.phonePayload)
            XCTAssertEqual(images.portrait, jpeg)
            XCTAssertEqual(images.handwriting, jpeg)
            let details = try images.savedPreview(.details)
            let ink = try images.savedPreview(.signature)
            let saved = try RomanianCEIImages.restore(certificateDER: signer.certificate, details: details, signature: nil)
            XCTAssertEqual(saved.portrait, jpeg)
            XCTAssertNil(saved.handwriting)
            let custom = try RomanianCEIImages.restore(certificateDER: signer.certificate, details: nil, signature: ink)
            XCTAssertNil(custom.document)
            XCTAssertEqual(custom.handwriting, jpeg)
            XCTAssertEqual(try custom.signaturePlacement().handwrittenHolder, images.holder)
            var otherCertificate = signer.certificate
            otherCertificate[otherCertificate.count - 1] ^= 1
            XCTAssertThrowsError(try RomanianCEIImages.restore(certificateDER: otherCertificate, details: nil, signature: ink))
            XCTAssertThrowsError(try RomanianCEIImages.restore(certificateDER: signer.certificate, details: details, signature: Data(ink.prefix(32))))
            XCTAssertEqual(peer.commands.filter { $0[1] == 0x22 }.count, contact ? 1 : 2)
            XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
            let placement = try images.signaturePlacement()
            XCTAssertEqual(placement.handwrittenHolder, images.holder)
            XCTAssertNil(StampPDF.reusable(placement, for: pdf))
            let preview = try placement.preview(holder: images.holder)
            let drawing = String(decoding: preview, as: UTF8.self)
            XCTAssertTrue(drawing.contains("/SMask"))
            XCTAssertFalse(drawing.contains("/Font"))
            let signed = try PAdESSigner().signRomanianPDF(pdf, certificate: signer.certificate, appearance: placement) {
                try CEISignature.der(fromRaw: signer.sign($0))
            }
            XCTAssertTrue(try XCTUnwrap(Validator.validatePDF(signed).first).signatureValid)
            XCTAssertTrue(String(decoding: signed, as: UTF8.self).contains("/SMask"))
            XCTAssertThrowsError(try PAdESSigner().signPDF(pdf, certDER: signer.certificate, appearance: placement) { _ in
                XCTFail("A Moldovan signature must not reuse CEI handwriting")
                return Data()
            })
            var changed = signer.certificate
            changed[changed.count-1] ^= 1
            XCTAssertThrowsError(try PAdESSigner().signRomanianPDF(pdf, certificate: changed, appearance: placement) { _ in
                XCTFail("A different card must not receive a signing request")
                return Data()
            }) { XCTAssertEqual($0 as? RomanianCEIError, .identityMismatch) }
            if contact {
                let swapped = try imagePeer(files: files, signer: signer, contact: true)
                XCTAssertThrowsError(try RomanianCEIImages.read(on: swapped, access: .contact, can: "246810",
                                                                expectedCertificate: changed)) {
                    XCTAssertEqual($0 as? RomanianCEIError, .identityMismatch)
                }
            }
        }
    }

    /// Through a reader the read is an attempt: a card that keeps the travel application for the contactless
    /// channel says so with a status, and that is told apart from a refused access number. No PIN is sent.
    func testACardThatKeepsItsImagesForNFCSaysSoThroughAReaderAndIsNotAskedAPIN() throws {
        let signer = try ROSigningFixture()
        let files = try romanianImageFiles(signer)
        func read(_ peer: PACETestPeer, contact: Bool = true) throws -> RomanianCEIImages {
            try RomanianCEIImages.read(on: peer, access: contact ? .contact : .nfc, can: "246810",
                                       expectedCertificate: contact ? signer.certificate : nil)
        }
        // No EF.CardAccess through the contacts; the key agreement refused; a step of it refused.
        let refusals: [(Data) -> Data?] = [
            { $0[1] == 0xA4 && $0.suffix(2) == Data([0x01, 0x1C]) ? Data(hex: "6A82") : nil },
            { $0[1] == 0x22 && $0[2] == 0xC1 ? Data(hex: "6A80") : nil },
            { $0[1] == 0x86 ? Data(hex: "6985") : nil },
        ]
        for refusal in refusals {
            let peer = try imagePeer(files: files, signer: signer, contact: true)
            peer.refusal = refusal
            XCTAssertThrowsError(try read(peer)) { XCTAssertEqual($0 as? RomanianCEIError, .contactlessOnly) }
            XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
            XCTAssertLessThanOrEqual(peer.commands.filter { $0[1] == 0x86 }.count, 1)
        }
        // The channel opens and the travel application is not there: with a protected status, and with a bare one.
        for bare in [false, true] {
            let peer = try imagePeer(files: files, signer: signer, contact: true)
            if bare {
                var open = false
                peer.refusal = { command in
                    if command[1] == 0x86, command[0] == 0 { open = true; return nil }
                    return open ? Data(hex: "6A82") : nil
                }
            } else {
                peer.application = { _ in Data(hex: "6A82") }
            }
            XCTAssertThrowsError(try read(peer)) { XCTAssertEqual($0 as? RomanianCEIError, .contactlessOnly) }
            XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
        }
        // Success in two bytes is not what the protocol says, and a card that says an answer waits and then has
        // none is refusing: the first stays an answer that cannot be believed, the second is the card's word.
        for (status, refused) in [("9000", false), ("6110", true)] {
            let peer = try imagePeer(files: files, signer: signer, contact: true)
            var open = false
            peer.refusal = { command in
                if command[1] == 0x86, command[0] == 0 { open = true; return nil }
                guard open else { return nil }
                return command[1] == 0xC0 ? Data(hex: "6F00") : Data(hex: status)
            }
            XCTAssertThrowsError(try read(peer)) {
                XCTAssertEqual($0 as? RomanianCEIError, refused ? .contactlessOnly : .invalidResponse)
            }
            XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
        }
        // What the card says about the access number is not that, in a reader or over NFC.
        for contact in [true, false] {
            let wrong = try imagePeer(files: files, signer: signer, contact: contact)
            wrong.refusal = { $0[1] == 0x86 && $0[0] == 0 ? Data(hex: "6300") : nil }
            XCTAssertThrowsError(try read(wrong, contact: contact)) {
                guard case CardError.apduError(0x6300) = $0 else { return XCTFail("\($0)") }
            }
            let token = try imagePeer(files: files, signer: signer, contact: contact)
            token.badToken = true
            XCTAssertThrowsError(try read(token, contact: contact)) {
                XCTAssertNotEqual($0 as? RomanianCEIError, .contactlessOnly)
            }
        }
        // Over NFC a refusal is not explained away as the reader's.
        let nfc = try imagePeer(files: files, signer: signer, contact: false)
        nfc.application = { _ in Data(hex: "6A82") }
        XCTAssertThrowsError(try read(nfc, contact: false)) {
            guard case CardError.apduError(0x6A82) = $0 else { return XCTFail("\($0)") }
        }
    }

    /// Through a reader's contacts a card may say "61 xx" and keep a protected answer until it is fetched.
    /// That is how the answer travels, not a refusal; over NFC such a status is not followed.
    func testAProtectedAnswerThatWaitsInTheCardIsFetchedThroughAReader() throws {
        let signer = try ROSigningFixture()
        let files = try romanianImageFiles(signer)
        let peer = try imagePeer(files: files, signer: signer, contact: true)
        peer.handsAnswersOverInParts = true
        let images = try RomanianCEIImages.read(on: peer, access: .contact, can: "246810", expectedCertificate: signer.certificate)
        XCTAssertEqual(images.portrait, jpeg)
        XCTAssertEqual(images.handwriting, jpeg)
        XCTAssertTrue(peer.commands.contains { $0[1] == 0xC0 })
        XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })

        let nfc = try imagePeer(files: files, signer: signer, contact: false)
        var open = false
        nfc.refusal = { command in
            if command[1] == 0x86, command[0] == 0 { open = true; return nil }
            return open ? Data(hex: "6110") : nil
        }
        XCTAssertThrowsError(try RomanianCEIImages.read(on: nfc, access: .nfc, can: "246810")) {
            XCTAssertEqual($0 as? RomanianCEIError, .invalidResponse)
        }
        XCTAssertFalse(nfc.commands.contains { $0[1] == 0xC0 })
    }

    func testRomanianImagesRejectAlteredOrMissingSignedDataAndAllowAnOptionalDG7() throws {
        let signer = try ROSigningFixture()
        var files = try romanianImageFiles(signer)
        var tampered = try XCTUnwrap(files[0x0107])
        tampered[tampered.count - 3] ^= 1
        files[0x0107] = tampered
        for invalid in [files, files.filter { $0.key != 0x0107 }] {
            let peer = try imagePeer(files: invalid, signer: signer, contact: false)
            XCTAssertThrowsError(try RomanianCEIImages.read(on: peer, access: .nfc, can: "246810"))
            XCTAssertFalse(peer.commands.contains { $0[1] == 0x20 })
        }
        let optional = try romanianImageFiles(signer, withSignature: false)
        let peer = try imagePeer(files: optional, signer: signer, contact: false)
        let images = try RomanianCEIImages.read(on: peer, access: .nfc, can: "246810")
        XCTAssertNil(images.handwriting)
        XCTAssertThrowsError(try images.signaturePlacement())
    }
    #endif

    #if canImport(Security)
    private func registrationDocument() throws -> IdentityDocument {
        let zone = (number + dates + namesLine).replacingOccurrences(of: "UTO", with: "MDA")
        let details = tlv(0x6B, tlv(0x5F10, Data("0000000000001".utf8)))
        return try parse(dg1(zone), nil, details)
    }

    // The details session starts in the travel application, unlike a signing session.
    private let registrationSelections = [
        Data(hex: "00A4040010A000000077030C60000000FE0000050000"), // IAS
        Data(hex: "00A404040EE828BD080FD25047656E6572696300"),     // Generic ADF
        Data(hex: "00A4020402000100")                                // EF0001
    ]

    func testDemoIdentitiesHaveDistinctDocumentsAndValidateInputs() throws {
        let first = try IdentityDocument.demo(holder: "Popescu Ion", index: 0, jpeg: jpeg)
        let second = try IdentityDocument.demo(holder: "Ionescu Ana Maria", index: 1, jpeg: jpeg)
        XCTAssertNotEqual(first.documentNumber, second.documentNumber)
        XCTAssertNotEqual(first.personalNumber, second.personalNumber)
        XCTAssertEqual(second.givenNames, "ANA MARIA")
        XCTAssertEqual(second.portrait, jpeg)
        XCTAssertEqual(second.fullBirthDate?.suffix(6), second.birthDate.suffix(6))
        XCTAssertThrowsError(try IdentityDocument.demo(holder: "", index: 0, jpeg: jpeg))
        XCTAssertThrowsError(try IdentityDocument.demo(holder: "Invalid", index: -1, jpeg: jpeg))
        XCTAssertThrowsError(try IdentityDocument.demo(holder: "Invalid", index: 0, jpeg: Data()))
    }

    func testNFCPublicRegistrationRequiresMatchingDocumentAndUsesNoPIN() throws {
        let document = try registrationDocument()
        for holder in ["0000000000001", "0000000000002", nil] {
            let identity = try TestIdentity(subjectSerialNumber: holder)
            let state = SimulatedCardState()
            let tag = ContactlessSimulator(state: state, identity: identity)
            let der = try ContactlessCertificateReader.readMatching(document, using: tag)
            XCTAssertEqual(der, holder == document.personalNumber ? identity.certDER : nil)
            XCTAssertEqual(tag.commands.filter { $0[1] == 0xA4 }, registrationSelections)
            XCTAssertTrue(tag.commands.allSatisfy { $0[0] == 0 && [0xA4, 0xB0].contains($0[1]) })
            XCTAssertEqual(state.verifyAttempts, 0)
            XCTAssertEqual(state.authentications, 0)
            XCTAssertEqual(tag.disconnectCount, 0)
        }
    }

    func testNFCRegistrationAfterIASRediscoveryChecksHolderWithoutReselectingIASOrUsingPIN() throws {
        let document = try registrationDocument()
        let matching = try TestIdentity(subjectSerialNumber: document.personalNumber)
        let other = try TestIdentity(subjectSerialNumber: "0000000000002")
        let state = SimulatedCardState()
        let selections = Array(registrationSelections.dropFirst())
        for identity in [matching, other] {
            let tag = ContactlessSimulator(state: state, identity: identity)
            let der = try ContactlessCertificateReader.readMatching(document, using: tag, iasSelected: true)
            XCTAssertEqual(der, identity.certDER == matching.certDER ? matching.certDER : nil)
            XCTAssertEqual(Array(tag.commands.prefix(2)), selections)
            XCTAssertTrue(tag.commands.dropFirst(2).allSatisfy { $0[0] == 0 && $0[1] == 0xB0 })
            XCTAssertEqual(tag.disconnectCount, 0)
        }
        let missing = ContactlessSimulator(state: state, identity: matching)
        missing.failCommand = 1 // EF0001 unavailable
        XCTAssertNil(try ContactlessCertificateReader.readMatching(document, using: missing, iasSelected: true))
        XCTAssertEqual(missing.commands, selections)
        XCTAssertEqual(missing.disconnectCount, 0)
        XCTAssertEqual(state.authentications, 0)
        XCTAssertEqual(state.verifyAttempts, 0)
    }

    func testRegistrationCompletesIASSelectionBeforeOpeningGenericADF() throws {
        let document = try registrationDocument()
        let identity = try TestIdentity(subjectSerialNumber: document.personalNumber)
        let tag = ContactlessSimulator(state: SimulatedCardState(), identity: identity)
        let ias = registrationSelections[0]
        tag.mutate = { command, response in
            // The simulator splits this SELECT reply at 256 bytes, leaving 8 for GET RESPONSE.
            command == ias ? Data(count: 264) + response : response
        }
        XCTAssertEqual(try ContactlessCertificateReader.readMatching(document, using: tag), identity.certDER)
        var expected = registrationSelections
        expected.insert(Data(hex: "00C0000008"), at: 1)
        XCTAssertEqual(Array(tag.commands.prefix(4)), expected)
        XCTAssertTrue(tag.commands.dropFirst(4).allSatisfy { $0[1] == 0xB0 })
        XCTAssertEqual(tag.disconnectCount, 0)
    }

    func testRegistrationCancellationDuringSelectionStopsBeforeNextCommand() async throws {
        let document = try registrationDocument()
        for (iasSelected, response) in [(false, "6108"), (false, "9000"), (true, "6108"), (true, "9000")] {
            let tag = ContactlessSimulator(state: SimulatedCardState())
            tag.mutate = { _, _ in
                withUnsafeCurrentTask { $0?.cancel() }
                return Data(hex: response)
            }
            let task = Task {
                try ContactlessCertificateReader.readMatching(document, using: tag, iasSelected: iasSelected)
            }
            do {
                _ = try await task.value
                XCTFail("Expected cancellation")
            } catch is CancellationError {}
            XCTAssertEqual(tag.commands, [registrationSelections[iasSelected ? 1 : 0]])
            XCTAssertEqual(tag.disconnectCount, 0)
        }
    }

    func testNFCUnavailableSigningApplicationLeavesDocumentUsableWithoutRetry() throws {
        let document = try registrationDocument()
        for failedCommand in 0...5 {
            let tag = ContactlessSimulator(state: SimulatedCardState())
            tag.failCommand = failedCommand
            XCTAssertNil(try ContactlessCertificateReader.readMatching(document, using: tag))
            XCTAssertEqual(tag.commands.count, failedCommand + 1)
            XCTAssertEqual(tag.commands.prefix(3), registrationSelections.prefix(failedCommand + 1))
            XCTAssertEqual(tag.disconnectCount, 0)
            XCTAssertEqual(document.portrait, jpeg)
        }
        let cancelled = ContactlessSimulator(state: SimulatedCardState())
        cancelled.mutate = { _, _ in throw CancellationError() }
        XCTAssertThrowsError(try ContactlessCertificateReader.readMatching(document, using: cancelled)) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(cancelled.commands.count, 1)
    }

    func testDongleRegistrationRequiresExactCertificateEvenForSameHolder() throws {
        let document = try registrationDocument()
        let first = try TestIdentity(subjectSerialNumber: document.personalNumber)
        let second = try TestIdentity(subjectSerialNumber: document.personalNumber)
        let state = SimulatedCardState()
        let original = ContactlessSimulator(state: state, identity: first)
        let swapped = ContactlessSimulator(state: state, identity: second)
        let unavailable = ContactlessSimulator(state: state, identity: first)
        unavailable.failCommand = 0
        func read(_ tag: ContactlessSimulator) throws -> Data? {
            try ContactlessCertificateReader.readMatching(document, using: tag, expectedCertificateDER: first.certDER)
        }
        XCTAssertEqual(try read(original), first.certDER)
        XCTAssertEqual(original.commands.filter { $0[1] == 0xA4 }, registrationSelections)
        XCTAssertThrowsError(try read(swapped)) {
            XCTAssertEqual($0 as? TravelDocumentReader.Failure, .wrongCard)
        }
        XCTAssertNil(try read(unavailable))
        XCTAssertEqual(unavailable.commands.count, 1)
        XCTAssertEqual(state.authentications, 0)
        XCTAssertEqual(state.verifyAttempts, 0)
    }
    #endif

    func testTD1ExampleAndJPEGWithFeaturePoints() throws {
        let data = dg2(record(face(jpeg, points: 2)))
        let document = try parse(nil, (Data([0]) + data).dropFirst())
        XCTAssertEqual(document.documentNumber, "D23145890")
        XCTAssertEqual(document.surname, "ERIKSSON")
        XCTAssertEqual(document.givenNames, "ANNA MARIA")
        XCTAssertEqual(document.nationality, "UTO")
        XCTAssertEqual(document.issuingState, "UTO")
        XCTAssertEqual(document.birthDate, "740812")
        XCTAssertEqual(document.expiryDate, "120415")
        XCTAssertEqual(document.sex, "F")
        XCTAssertEqual(document.portrait, jpeg)
        XCTAssertNil(document.address)
        XCTAssertNil(document.personalNumber)
    }

    func testLongDocumentNumberAndLeapDay() throws {
        let zone = "I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + namesLine
        let document = try parse(dg1(zone))
        XCTAssertEqual(document.documentNumber, "ABCDE012345678")
        XCTAssertEqual(document.birthDate, "000229")
        XCTAssertEqual(document.sex, "<")
    }

    func testJPEG2000BoxAndCodestreamAndMultipleImages() throws {
        for sample in [jp2, Data(jp2.dropFirst(85))] {
            let content = record(face(sample, format: 1) + face(jpeg), count: 2)
            XCTAssertEqual(try parse(nil, dg2(content, tag: 0x7F2E)).portrait, sample)
        }
    }

    func testOptionalDetailsAndPackedDate() throws {
        var info = tlv(0x5C, Data([0x5F, 14, 0x5F, 16, 0x5F, 43, 0x5F, 17, 0x5F, 66]))
        info += tlv(0x5F0E, Data("ȘABLON<<ANNA<MARIA".utf8))
        info += tlv(0x5F10, Data("TEST-123".utf8))
        info += tlv(0x5F2B, Data("19740812".utf8))
        info += tlv(0x5F11, Data("Oraș<UTO".utf8))
        info += tlv(0x5F42, Data("Strada Exemplu 1<Șablon<UTO".utf8))
        let document = try parse(nil, nil, tlv(0x6B, info))
        XCTAssertEqual(document.fullName, "ȘABLON ANNA MARIA")
        XCTAssertEqual(document.personalNumber, "TEST-123")
        XCTAssertEqual(document.birthPlace, "Oraș, UTO")
        XCTAssertEqual(document.address, "Strada Exemplu 1, Șablon, UTO")
        XCTAssertEqual(document.fullBirthDate, "19740812")
        let packed = tlv(0x5F2B, Data([0x19, 0x74, 0x08, 0x12]))
        XCTAssertEqual(try parse(nil, nil, tlv(0x6B, packed)).fullBirthDate, "19740812")
    }

    func testMRZLengthsCharactersCheckDigitsAndCalendar() {
        let zone = number + dates + namesLine
        for index in [0, 2, 37, 45, 59, 60] {
            var bytes = Array(zone.utf8)
            bytes[index] = 48
            XCTAssertThrowsError(try parse(dg1(String(decoding: bytes, as: UTF8.self))), "offset \(index)")
        }
        // The overall digit is correct for each altered field digit.
        for (index, composite) in [(14, 7), (36, 0), (44, 7)] {
            var bytes = Array(zone.utf8)
            bytes[index] = 48
            bytes[59] = UInt8(48 + composite)
            XCTAssertThrowsError(try parse(dg1(String(decoding: bytes, as: UTF8.self))), "digit at offset \(index)")
        }
        XCTAssertThrowsError(try parse(dg1(zone + "<")))
        XCTAssertThrowsError(try parse(dg1(String(zone.dropLast()))))
        let first = "I<UTOABCDE01234<<<<<<<<<<<<<<<"
        for second in ["7402315<1204159UTO<<<<<<<<<<<8", "7408122<1204311UTO<<<<<<<<<<<6"] {
            XCTAssertThrowsError(try parse(dg1(first + second + namesLine)))
        }
    }

    func testRejectsMalformedOrConflictingDetails() {
        let item = tlv(0x5F10, Data("TEST".utf8))
        for details in [item + item, tlv(0x5C, Data([0x5F, 0x11])) + item, tlv(0x5F2B, Data("19740813".utf8)),
                        tlv(0x5F11, Data([0xFF])), tlv(0x5F42, Data([65, 0, 66])), tlv(0x5F0E, Data(repeating: 65, count: 100))] {
            XCTAssertThrowsError(try parse(nil, nil, tlv(0x6B, details)))
        }
    }

    func testRejectsBadLengthsCountsImageOffsetsAndFormats() {
        let original = record(face(jpeg))
        for index in [0, 5, 8, 11, 13, 14, 17, 18, 19, 34, 35, 36, 38, 46] {
            var bytes = original
            bytes[index] ^= 0xFF
            XCTAssertThrowsError(try parse(nil, dg2(bytes)), "record offset \(index)")
        }
        XCTAssertThrowsError(try parse(nil, dg2(original, count: 2)))
        XCTAssertThrowsError(try parse(nil, dg2(original, tag: 0x5F40)))
        XCTAssertThrowsError(try parse(nil, dg2(original + Data([0]))))
        XCTAssertThrowsError(try parse(nil, dg2(record(face(jpeg), count: 2))))
        XCTAssertThrowsError(try parse(nil, dg2(record(face(jp2)))))
        XCTAssertThrowsError(try parse(nil, dg2(record(face(Data([0]) + jpeg)))))
        for index in [0, 33, 51, 77, 86, 94, 98, jp2.count - 1] {
            var bytes = jp2
            bytes[index] ^= 0xFF
            XCTAssertThrowsError(try parse(nil, dg2(record(face(bytes, format: 1)))), "image offset \(index)")
        }
    }

    func testTruncationIndefiniteLengthsTrailingDataAndSizeBounds() {
        let data = dg2(record(face(jpeg)))
        for count in 0..<data.count {
            XCTAssertThrowsError(try parse(nil, data.prefix(count)))
        }
        for corrupt in [Data([0x75, 0x80]), Data([0x75, 0x84, 255, 255, 255, 255]), data + Data([0]),
                        Data(repeating: 0, count: 256 * 1024 + 1)] {
            XCTAssertThrowsError(try parse(nil, corrupt))
        }
        XCTAssertThrowsError(try parse(Data(repeating: 0, count: 129)))
        XCTAssertThrowsError(try parse(nil, nil, Data(repeating: 0, count: 16_385)))
    }

    private let testCertificate = Data([0x30, 3, 2, 1, 1])

    func testPreviewPreservesAllFieldsAndOnlyTheSelectedPortrait() throws {
        var info = tlv(0x5F0E, Data("ȘABLON<<ANNA<MARIA".utf8))
        info += tlv(0x5F10, Data("TEST-123".utf8))
        info += tlv(0x5F2B, Data([0x19, 0x74, 0x08, 0x12]))
        info += tlv(0x5F11, Data("Oraș<UTO".utf8))
        info += tlv(0x5F42, Data("Strada Exemplu 1<Șablon<UTO".utf8))
        let unrelated = Data("UNUSED-DG11-ELEMENT".utf8)
        info += tlv(0x5F12, unrelated)
        for image in [jp2, Data(jp2.dropFirst(85))] {
            let faces = record(face(image, format: 1) + face(jpeg), count: 2)
            let original = try parse(nil, dg2(faces), tlv(0x6B, info))
            let bytes = try original.savedPreview(certificateDER: testCertificate)
            XCTAssertNil(bytes.range(of: unrelated))
            XCTAssertNil(bytes.range(of: jpeg))
            XCTAssertNil(bytes.range(of: Data((number + dates + namesLine).utf8)))
            let saved = (Data([0]) + bytes).dropFirst()
            let restored = try IdentityDocument(savedPreview: saved, certificateDER: testCertificate)
            XCTAssertEqual(restored.documentNumber, original.documentNumber)
            XCTAssertEqual(restored.givenNames, original.givenNames)
            XCTAssertEqual(restored.surname, original.surname)
            XCTAssertEqual(restored.issuingState, original.issuingState)
            XCTAssertEqual(restored.nationality, original.nationality)
            XCTAssertEqual(restored.sex, original.sex)
            XCTAssertEqual(restored.birthDate, original.birthDate)
            XCTAssertEqual(restored.expiryDate, original.expiryDate)
            XCTAssertEqual(restored.birthPlace, original.birthPlace)
            XCTAssertEqual(restored.address, original.address)
            XCTAssertEqual(restored.personalNumber, original.personalNumber)
            XCTAssertEqual(restored.fullName, original.fullName)
            XCTAssertEqual(restored.fullBirthDate, original.fullBirthDate)
            XCTAssertEqual(restored.portrait, image)
            XCTAssertEqual(try restored.savedPreview(certificateDER: testCertificate), bytes)
        }
    }

    func testTwoCardPreviewsRequireTheirOwnCertificateEvenForTheSameName() throws {
        let otherCertificate = Data([0x30, 3, 2, 1, 2])
        let first = try parse()
        let otherZone = "I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + namesLine
        let second = try parse(dg1(otherZone), dg2(record(face(jp2, format: 1))))
        let firstCopy = try first.savedPreview(certificateDER: testCertificate)
        let secondCopy = try second.savedPreview(certificateDER: otherCertificate)

        XCTAssertThrowsError(try IdentityDocument(savedPreview: firstCopy, certificateDER: otherCertificate))
        XCTAssertThrowsError(try IdentityDocument(savedPreview: secondCopy, certificateDER: testCertificate))
        let restoredSecond = try IdentityDocument(savedPreview: secondCopy, certificateDER: otherCertificate)
        let restoredFirst = try IdentityDocument(savedPreview: firstCopy, certificateDER: testCertificate)
        XCTAssertEqual(restoredFirst.documentNumber, first.documentNumber)
        XCTAssertEqual(restoredSecond.documentNumber, second.documentNumber)
        XCTAssertNotEqual(restoredFirst.documentNumber, restoredSecond.documentNumber)
        XCTAssertEqual(restoredFirst.portrait, jpeg)
        XCTAssertEqual(restoredSecond.portrait, jp2)
    }

    func testPreviewAllowsMissingDetailsAndRedactsDescriptions() throws {
        let zone = "I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + String(repeating: "A", count: 30)
        let original = try parse(dg1(zone))
        let saved = try original.savedPreview(certificateDER: testCertificate)
        let restored = try IdentityDocument(savedPreview: saved, certificateDER: testCertificate)
        XCTAssertEqual(restored.documentNumber, "ABCDE012345678")
        XCTAssertEqual(restored.givenNames, "")
        XCTAssertEqual(restored.sex, "<")
        XCTAssertEqual(restored.portrait, jpeg)
        XCTAssertNil(restored.birthPlace)
        XCTAssertNil(restored.address)
        XCTAssertNil(restored.personalNumber)
        XCTAssertNil(restored.fullName)
        XCTAssertNil(restored.fullBirthDate)
        XCTAssertTrue(Mirror(reflecting: restored).children.isEmpty)
        XCTAssertEqual(String(describing: restored), "IdentityDocument(<redacted>)")
        XCTAssertEqual(String(reflecting: restored), "IdentityDocument(<redacted>)")
        var output = ""
        dump(restored, to: &output)
        XCTAssertFalse(output.contains(restored.documentNumber))
    }

    func testPreviewFitsMaximumCardDataAndLongestFormattedPlace() throws {
        // Add legal JPEG application segments without altering the encoded image or its dimensions.
        func segment(_ count: Int) -> Data {
            Data([0xFF, 0xE2]) + big(count - 2, 2) + Data(repeating: 0, count: count - 4)
        }
        var padding = Data()
        for _ in 0..<4 { padding += segment(65_400) }
        func group() -> Data { dg2(record(face(jpeg.prefix(2) + padding + jpeg.dropFirst(2)))) }
        let remaining = 256 * 1024 - group().count
        padding += segment(remaining)
        let photo = group()
        XCTAssertEqual(photo.count, 256 * 1024)
        let place = Array(repeating: "X", count: 50).joined(separator: "<")
        let known = tlv(0x5F11, Data(place.utf8)) + tlv(0x5F42, Data(place.utf8))
        let ignored = tlv(0x5F12, Data(repeating: 42, count: 16_384 - known.count - 9))
        let info = tlv(0x6B, known + ignored)
        XCTAssertEqual(info.count, 16_384)
        let original = try parse(nil, photo, info)
        let saved = try original.savedPreview(certificateDER: testCertificate)
        XCTAssertLessThanOrEqual(saved.count, 257 * 1024)
        let restored = try IdentityDocument(savedPreview: saved, certificateDER: testCertificate)
        XCTAssertEqual(restored.birthPlace?.utf8.count, 148)
        XCTAssertEqual(restored.birthPlace, original.birthPlace)
        XCTAssertEqual(restored.address, original.address)
        XCTAssertEqual(restored.portrait, original.portrait)
    }

    #if os(macOS)
    func testAuthenticatedLocalPreviewRetainsFingerprintWithoutClaimingLiveIdentity() throws {
        let original = try parse()
        let saved = try original.savedPreview(certificateDER: testCertificate)
        let local = try IdentityDocument.LocalPreview(authenticatedCopy: (Data([0]) + saved).dropFirst())
        XCTAssertEqual(local.document.documentNumber, original.documentNumber)
        XCTAssertEqual(local.document.portrait, original.portrait)
        XCTAssertTrue(local.matches(certificateDER: testCertificate))
        let other = Data([0x30, 3, 2, 1, 2])
        XCTAssertFalse(local.matches(certificateDER: other))
        XCTAssertFalse(local.matches(certificateDER: Data()))
        XCTAssertThrowsError(try IdentityDocument(savedPreview: saved, certificateDER: other))
        for offset in saved.indices {
            var corrupted = saved
            corrupted[offset] ^= 1
            XCTAssertThrowsError(try IdentityDocument.LocalPreview(authenticatedCopy: corrupted))
        }
        for bad in [Data(), saved.dropLast(), Data(repeating: 0, count: 257 * 1024 + 1)] {
            XCTAssertThrowsError(try IdentityDocument.LocalPreview(authenticatedCopy: bad))
        }
    }
    #endif

    func testPreviewRejectsWrongCertificateCorruptionTruncationAndOversize() throws {
        let original = try parse()
        let saved = try original.savedPreview(certificateDER: testCertificate)
        for invalid in [Data(), Data(repeating: 1, count: 4097)] {
            XCTAssertThrowsError(try original.savedPreview(certificateDER: invalid))
            XCTAssertThrowsError(try IdentityDocument(savedPreview: saved, certificateDER: invalid))
        }
        let different = Data([0x30, 3, 2, 1, 2])
        XCTAssertThrowsError(try IdentityDocument(savedPreview: saved, certificateDER: different))
        for offset in saved.indices {
            XCTAssertThrowsError(try IdentityDocument(savedPreview: saved.prefix(offset), certificateDER: testCertificate))
            var corrupted = saved
            corrupted[offset] ^= 1
            XCTAssertThrowsError(try IdentityDocument(savedPreview: corrupted, certificateDER: testCertificate))
        }
        for bad in [saved + Data([0]), Data(repeating: 0, count: 257 * 1024 + 1)] {
            XCTAssertThrowsError(try IdentityDocument(savedPreview: bad, certificateDER: testCertificate))
        }
    }

    func testPreviewRejectsMalformedContentsEvenWithCorrectChecksum() throws {
        let info = tlv(0x5F2B, Data("19740812".utf8)) + tlv(0x5F42, Data("SAMPLE".utf8))
        let original = try parse(nil, dg2(record(face(jp2, format: 1))), tlv(0x6B, info))
        let body = try original.savedPreview(certificateDER: testCertificate).dropLast(32)
        let photo = try XCTUnwrap(body.range(of: jp2)?.lowerBound)
        let surname = try XCTUnwrap(body.range(of: Data("ERIKSSON".utf8))?.lowerBound)
        let address = try XCTUnwrap(body.range(of: Data("SAMPLE".utf8))?.lowerBound)
        let birth = try XCTUnwrap(body.range(of: Data("19740812".utf8))?.lowerBound)
        let expiry = try XCTUnwrap(body.range(of: Data("120415".utf8))?.lowerBound)
        // Version, oversized length, forbidden character, control, invalid UTF-8, inconsistent date,
        // impossible month, JP2 dimensions, codestream size and final marker.
        let edits: [(Int, UInt8)] = [(3, 2), (36, 255), (surname, 48), (address, 0), (address, 255),
                                     (birth + 7, 51), (expiry + 2, 57), (photo + 51, 255), (photo + 94, 255),
                                     (body.count - 1, 0)]
        for (offset, value) in edits {
            var bytes = body
            bytes[offset] = value
            let malformed = bytes + bytes.sha256()
            XCTAssertThrowsError(try IdentityDocument(savedPreview: malformed, certificateDER: testCertificate),
                                 "offset \(offset)")
            #if os(macOS)
            XCTAssertThrowsError(try IdentityDocument.LocalPreview(authenticatedCopy: malformed))
            #endif
        }
    }
}
