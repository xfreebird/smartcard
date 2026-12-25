import XCTest
@testable import MoldSignKit

/// Synthetic Castle objects. Only the certificate and public key cross into
/// the simulated file system. The private object holds attributes alone.
struct EPass2003Fixture {
    var files: [UInt16: Data] = [:]
    var reverseDirectory = false

    init(certificate: Data) throws {
        try self.init(certificates: [certificate])
    }

    init(certificates: [Data], includeMap: Bool = false) throws {
        precondition((1...2).contains(certificates.count))
        func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
        func attribute(_ type: UInt32, _ value: Data) -> Data {
            word(type) + word(UInt32(value.count)) + value
        }
        var map = Data(count: 1024)
        for (index, der) in certificates.enumerated() {
            let key = try ProtectionASN1.parse(CertFields(der).publicKeyBits).require(0x30, count: 2)
            let modulus = Data(key[0].content.drop(while: { $0 == 0 }))
            let id = attribute(0x102, Data((1...20).map { UInt8($0 + index * 20) }))
            let rsa = attribute(0x100, word(0)) + id + attribute(0x120, modulus)
            let publicHandle = word(0x8000 + UInt32(index) * 0x20)
            let privateHandle = word(0xA020 + UInt32(index) * 0x20)
            var cert = attribute(0, word(1)) + attribute(0x11, der)
            cert += attribute(0x80, word(0)) + id
            var pub = attribute(0, word(2)) + rsa
            pub += attribute(0x121, word(2048))
            pub += attribute(0x122, key[1].content)
            pub += attribute(0x80000100, publicHandle)
            var priv = attribute(0, word(3)) + rsa
            priv += attribute(0x108, Data([1])) + attribute(0x202, Data([0]))
            priv += attribute(0x80000100, privateHandle)
            files[0x2480 + UInt16(index)] = pub
            files[0x24A0 + UInt16(index)] = priv
            files[0x24C0 + UInt16(index)] = cert
            let cursor = 32 + 24 * index
            map.replaceSubrange(cursor..<(cursor + 8), with: privateHandle + publicHandle)
        }
        if includeMap { files[0x2420] = map }
    }

    /// A renewed certificate may occupy a different filename from its key.
    mutating func swapCertificateFiles() {
        let first = files[0x24C0]
        files[0x24C0] = files[0x24C1]
        files[0x24C1] = first
    }

    var directory: Data {
        var names: [(UInt16, String, String)] = [
            (0x2480, "pkcs11", "pubk0001"), (0x24A0, "pkcs11", "prvk0001"), (0x24C0, "pkcs11", "cert0001"),
            (0x2481, "pkcs11", "pubk0002"), (0x24A1, "pkcs11", "prvk0002"), (0x24C1, "pkcs11", "cert0002"),
            (0x2420, "internal", "containermap"),
        ]
        names.removeAll { files[$0.0] == nil }
        if reverseDirectory { names.reverse() }
        var table = Data(count: 1500)
        for (index, pair) in names.enumerated() {
            let (fid, folder, name) = pair
            let size = UInt16(files[fid]?.count ?? 0)
            let start = index * 30
            table[start] = UInt8(truncatingIfNeeded: fid)
            table[start + 1] = UInt8(fid >> 8)
            table.replaceSubrange((start + 2)..<(start + 2 + folder.utf8.count), with: folder.utf8)
            table.replaceSubrange((start + 12)..<(start + 12 + name.utf8.count), with: name.utf8)
            for offset in [26, 28] {
                table[start + offset] = UInt8(truncatingIfNeeded: size)
                table[start + offset + 1] = UInt8(size >> 8)
            }
        }
        return table
    }

    func read(_ fid: UInt16, _ size: Int) throws -> Data {
        let file = try XCTUnwrap(files[fid])
        XCTAssertEqual(size, file.count)
        return file
    }

    func load() throws -> EPass2003Objects {
        try EPass2003Objects.load(directory: directory, read: read)
    }

    func loadAll() throws -> [EPass2003Objects] {
        try EPass2003Objects.loadAll(directory: directory, read: read)
    }
}

final class EPass2003ObjectsTests: XCTestCase {
    private func certificate(_ name: String = "test-signing-only.der") throws -> Data {
        try Data(contentsOf: VectorTests.repoRoot.appendingPathComponent("spec/vectors/encryption/" + name))
    }

    func testSingleContainerReadsOnlyTheThreeMetadataFiles() throws {
        let der = try certificate()
        let fixture = try EPass2003Fixture(certificate: der)
        var table = fixture.directory
        table.replaceSubrange(90..<92, with: [0x40, 0x24]) // unrelated tokeninfo
        table.replaceSubrange(120..<122, with: [0xff, 0xff]) // directory
        var reads: [UInt16] = []
        let identity = try EPass2003Objects.load(directory: (Data([1]) + table).dropFirst()) { fid, size in
            reads.append(fid)
            return (Data([2]) + (try fixture.read(fid, size))).dropFirst()
        }
        XCTAssertEqual(reads.sorted(), [0x2480, 0x24A0, 0x24C0])
        XCTAssertEqual(identity.certificate, der)
        XCTAssertEqual(identity.privateHandle, 0xA020)
    }

    func testDuplicateCertificateDoesNotIdentifyAUniqueKey() throws {
        let der = try certificate()
        let fixture = try EPass2003Fixture(certificates: [der, der], includeMap: true)
        XCTAssertThrowsError(try fixture.loadAll())
    }

    func testSigningUsageAndObjectIDDistinguishCertificatesWithTheSamePublicKey() throws {
        let recipient = try certificate("test-recipient.der")
        let signing = try certificate()
        XCTAssertEqual(try CertFields(recipient).publicKeyBits, try CertFields(signing).publicKeyBits)
        for includeMap in [false, true] {
            var fixture = try EPass2003Fixture(certificates: [recipient, signing], includeMap: includeMap)
            fixture.reverseDirectory = true
            fixture.swapCertificateFiles()
            let identities = try fixture.loadAll()
            XCTAssertEqual(identities.map(\.certificate), [signing])
            XCTAssertEqual(identities.map(\.privateHandle), [0xA040])
        }
    }

    func testRejectsNonzeroPaddingAfterContainerMapTerminator() throws {
        let fixture = try EPass2003Fixture(
            certificates: [certificate("test-recipient.der"), certificate()], includeMap: true)
        XCTAssertEqual(try fixture.load().privateHandle, 0xA040)
        // Two records end at byte 80. A zero handle pair terminates the map.
        for offset in [88, 104, 1023] {
            var altered = fixture
            altered.files[0x2420]?[offset] = 1
            XCTAssertThrowsError(try altered.loadAll(), "Unexpected data at map offset \(offset)")
        }
    }

    #if canImport(Security)
    func testKeyPairingIsIndependentOfDirectoryOrderAndFilenameSuffix() throws {
        let first = TestIdentity.shared.certDER
        let second = try TestIdentity(commonName: "TEST REÎNNOIT").certDER
        for includeMap in [false, true] {
            var fixture = try EPass2003Fixture(certificates: [first, second], includeMap: includeMap)
            fixture.reverseDirectory = true
            fixture.swapCertificateFiles()
            let identities = try fixture.loadAll()
            XCTAssertEqual(identities.count, 2)
            XCTAssertEqual(identities.first { $0.certificate == first }?.privateHandle, 0xA020)
            XCTAssertEqual(identities.first { $0.certificate == second }?.privateHandle, 0xA040)
            XCTAssertThrowsError(try fixture.load(), "A single-identity read cannot guess the intended key")
        }
    }

    func testRejectsDisagreementBetweenMapHandlesAndPublicObjects() throws {
        let second = try TestIdentity(commonName: "TEST TWO")
        let fixture = try EPass2003Fixture(certificates: [TestIdentity.shared.certDER, second.certDER], includeMap: true)
        var crossed = fixture
        crossed.files[0x2420]?[36] = 0x20 // A020 paired with 8020
        crossed.files[0x2420]?[60] = 0x00 // A040 paired with 8000
        XCTAssertThrowsError(try crossed.loadAll())

        var duplicate = fixture
        duplicate.files[0x2420]?[56] = 0x20 // two A020 records
        XCTAssertThrowsError(try duplicate.loadAll())

        var missing = fixture
        missing.files[0x2420]?.replaceSubrange(56..<64, with: Data(count: 8))
        XCTAssertThrowsError(try missing.loadAll())

        var ambiguous = fixture
        ambiguous.files[0x24A1] = fixture.files[0x24A0]
        XCTAssertThrowsError(try ambiguous.loadAll())
    }
    #endif

    func testRejectsAmbiguousOrUnsafeIndexBeforeReading() throws {
        let table = try EPass2003Fixture(certificate: certificate()).directory
        var duplicate = table
        duplicate.replaceSubrange(90..<120, with: table.prefix(30))
        var other = duplicate
        other[90] = 0xe0
        other[109] = 0x32 // pubk0002
        var badFID = table, wrongName = table, oversized = table, truncated = table
        badFID[1] = 0x80
        wrongName[12] = 0x63
        oversized.replaceSubrange(26..<30, with: [0xff, 0xff, 0xff, 0xff])
        truncated[29] = 0
        for input in [duplicate, other, badFID, wrongName, oversized, truncated, Data(table.dropLast())] {
            XCTAssertThrowsError(try EPass2003Objects.load(directory: input) { _, _ in
                XCTFail("unsafe directory triggered a read")
                return Data()
            })
        }
    }

    func testRejectsShortReadsAndMalformedAttributeStreams() throws {
        let fixture = try EPass2003Fixture(certificate: certificate())
        XCTAssertThrowsError(try EPass2003Objects.load(directory: fixture.directory) { fid, size in
            try fixture.read(fid, size).dropLast()
        })
        for extra in ["00", "00010000FFFFFFFF", "080100000100000001"] {
            var malformed = fixture
            malformed.files[0x24A0]?.append(Data(hex: extra))
            XCTAssertThrowsError(try malformed.load())
        }
    }

    func testRejectsUnrelatedKeysAndWrongCapabilities() throws {
        let fixture = try EPass2003Fixture(certificate: certificate())
        let changes: [(UInt16, String)] = [
            (0x24C0, "000000000400000001"), // class
            (0x24A0, "020100001400000001"), // CKA_ID
            (0x24A0, "080100000100000001"), // CKA_SIGN
            (0x24A0, "020200000100000000"), // always authenticate
            (0x24A0, "20A00000"), (0x2480, "00800000"), // handles
            (0x2480, "2201000003000000010001") // public exponent
        ]
        for (fid, marker) in changes {
            var altered = fixture
            let range = try XCTUnwrap(altered.files[fid]?.range(of: Data(hex: marker)))
            altered.files[fid]![range.upperBound - 1] ^= 1
            XCTAssertThrowsError(try altered.load(), marker)
        }
        var different = fixture
        // Even matching CKA_ID and two matching moduli cannot override the certificate.
        for fid: UInt16 in [0x24A0, 0x2480] {
            let range = try XCTUnwrap(different.files[fid]?.range(of: Data(hex: "2001000000010000")))
            different.files[fid]![range.upperBound + 1] ^= 1
            XCTAssertThrowsError(try different.load())
        }
        let encryptionOnly = try EPass2003Fixture(certificate: certificate("test-recipient.der"))
        XCTAssertThrowsError(try encryptionOnly.load())
    }
}
