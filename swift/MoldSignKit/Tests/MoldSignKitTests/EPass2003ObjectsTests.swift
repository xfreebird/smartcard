import XCTest
@testable import MoldSignKit

/// Synthetic Castle objects. Only the certificate and public key cross into
/// the simulated file system. The private object holds attributes alone.
struct EPass2003Fixture {
    var files: [UInt16: Data]

    init(certificate: Data) throws {
        let key = try ProtectionASN1.parse(CertFields(certificate).publicKeyBits).require(0x30, count: 2)
        let modulus = Data(key[0].content.drop(while: { $0 == 0 }))
        func attribute(_ type: UInt32, _ value: Data) -> Data {
            var data = withUnsafeBytes(of: type.littleEndian) { Data($0) }
            withUnsafeBytes(of: UInt32(value.count).littleEndian) { data.append(contentsOf: $0) }
            data.append(value)
            return data
        }
        let id = attribute(0x102, Data(UInt8(1)...UInt8(20)))
        let rsa = attribute(0x100, Data(count: 4)) + id + attribute(0x120, modulus)
        var cert = attribute(0, Data(hex: "01000000"))
        cert += attribute(0x11, certificate)
        cert += attribute(0x80, Data(count: 4)) + id
        var pub = attribute(0, Data(hex: "02000000")) + rsa
        pub += attribute(0x121, Data(hex: "00080000"))
        pub += attribute(0x122, key[1].content)
        pub += attribute(0x80000100, Data(hex: "00800000"))
        var priv = attribute(0, Data(hex: "03000000")) + rsa
        priv += attribute(0x108, Data([1])) + attribute(0x202, Data([0]))
        priv += attribute(0x80000100, Data(hex: "20A00000"))
        files = [0x2480: pub, 0x24A0: priv, 0x24C0: cert]
    }

    var directory: Data {
        let names: [(UInt16, String)] = [(0x2480, "pubk0001"), (0x24A0, "prvk0001"), (0x24C0, "cert0001")]
        var table = Data(count: 1500)
        for (index, pair) in names.enumerated() {
            let (fid, name) = pair
            let size = UInt16(files[fid]?.count ?? 0)
            let start = index * 30
            table[start] = UInt8(truncatingIfNeeded: fid)
            table[start + 1] = UInt8(fid >> 8)
            table.replaceSubrange((start + 2)..<(start + 8), with: "pkcs11".utf8)
            table.replaceSubrange((start + 12)..<(start + 20), with: name.utf8)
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
