import XCTest
@testable import MoldSignKit

final class IdentityDocumentIntegrityTests: XCTestCase {
    // Synthetic TLVs. The integrity check covers the complete files before their contents are parsed.
    private let dg1 = Data(hex: "6103010203")
    private let dg2 = Data(hex: "750401020304")
    private let dg11 = Data(hex: "6B03040506")

    // Independent test vector from openssl cms -sign -binary -nodetach -md sha256 -nosmimecap
    // -keyid -econtent_type 2.23.136.1.1.1. The throwaway key was discarded. SOD v0 also covers DG14.
    private static let fixture = Data(base64Encoded: """
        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
        """, options: .ignoreUnknownCharacters)!

    private func verify(_ sod: Data) throws {
        try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: dg2, dg11: dg11)
    }

    func testOpenSSLSubjectKeyIdentifierSignerAndOptionalDetails() throws {
        let sod = Self.fixture
        try verify(sod)
        try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: dg2, dg11: nil)
        // Data slices have nonzero startIndex values.
        try verify((Data([0]) + sod).dropFirst())
    }

    func testEverySuppliedGroupMustMatch() {
        let sod = Self.fixture
        let changed = Data(hex: "6103010204")
        XCTAssertThrowsError(try IdentityDocumentIntegrity.verify(sod: sod, dg1: changed, dg2: dg2, dg11: dg11))
        XCTAssertThrowsError(try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: Data(hex: "750401020305"), dg11: nil))
        XCTAssertThrowsError(try IdentityDocumentIntegrity.verify(sod: sod, dg1: dg1, dg2: dg2, dg11: Data(hex: "6B03040507")))
    }

    func testChangingTheSignatureOrTheSignedObjectFails() throws {
        var signature = Self.fixture
        signature[signature.count - 1] ^= 1
        XCTAssertThrowsError(try verify(signature))

        var replaced = Self.fixture
        let range = try XCTUnwrap(replaced.range(of: dg2.sha256()))
        let changed = Data(hex: "750401020305")
        replaced.replaceSubrange(range, with: changed.sha256())
        XCTAssertThrowsError(try IdentityDocumentIntegrity.verify(sod: replaced, dg1: dg1, dg2: changed, dg11: dg11))
    }

    func testTruncationAndInvalidFileFraming() {
        let sod = Self.fixture
        for count in 0..<sod.count { XCTAssertThrowsError(try verify(sod.prefix(count))) }
        XCTAssertThrowsError(try verify(sod + Data([0])))
        XCTAssertThrowsError(try verify(Data(hex: "7780") + sod + Data([0, 0])))
        XCTAssertThrowsError(try verify(Data(hex: "778300") + sod.dropFirst(2)))
        XCTAssertThrowsError(try verify(Data(hex: "778400000000")))
        XCTAssertThrowsError(try verify(Data(count: 65_537)))
    }

    #if canImport(Security)
    private let ldsOID = Data(hex: "678108010101")

    /// Generate authentic signatures over both valid and deliberately invalid structures.
    private func signedFile(groups: [Int] = [1, 2, 11], contentType: Data? = nil, attributeType: Data? = nil,
                            duplicateDigest: Bool = false, wrongSigner: Bool = false, omitVersion: Bool = false,
                            certificates: [Data]? = nil) throws -> Data {
        let identity = TestIdentity.shared
        let fields = try CertFields(identity.certDER)
        let number: (Int) -> Data = { DER.tlv(0x02, Data([UInt8($0)])) }
        let oid: (Data) -> Data = { DER.tlv(0x06, $0) }
        let algorithm = DER.seq(oid(PAdESSigner.oidSha256) + Data([5, 0]))
        var hashes = Data()
        for id in groups {
            let group = id == 1 ? dg1 : id == 2 ? dg2 : dg11
            hashes += DER.seq(number(id) + DER.tlv(0x04, group.sha256()))
        }
        let versions = DER.seq(DER.tlv(0x13, Data("0107".utf8)) + DER.tlv(0x13, Data("040000".utf8)))
        let object = DER.seq(number(1) + algorithm + DER.seq(hashes) + (omitVersion ? Data() : versions))
        let encapsulated = DER.seq(oid(contentType ?? ldsOID) + DER.tlv(0xA0, DER.tlv(0x04, object)))
        let type = DER.seq(oid(PAdESSigner.oidContentType) + DER.tlv(0x31, oid(attributeType ?? ldsOID)))
        let digest = DER.seq(oid(PAdESSigner.oidMessageDigest) + DER.tlv(0x31, DER.tlv(0x04, object.sha256())))
        let attributes = type + digest + (duplicateDigest ? digest : Data())
        let info = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: DER.tlv(0x31, attributes))
        let signature = DER.tlv(0x04, identity.sign(digestInfo: info))
        let sid = DER.seq(fields.issuerDER + (wrongSigner ? number(1) : fields.serialTLV))
        let signatureAlgorithm = DER.seq(oid(PAdESSigner.oidSha256WithRSA) + Data([5, 0]))
        let signer = DER.seq(number(1) + sid + algorithm + DER.tlv(0xA0, attributes) + signatureAlgorithm + signature)
        let chain = DER.tlv(0xA0, (certificates ?? [identity.certDER]).reduce(Data(), +))
        let signed = DER.seq(number(3) + DER.tlv(0x31, algorithm) + encapsulated + chain + DER.tlv(0x31, signer))
        return DER.tlv(0x77, DER.seq(oid(PAdESSigner.oidIdSignedData) + DER.tlv(0xA0, signed)))
    }

    func testIssuerSerialSelectsExactlyOneMatchingDocumentSigner() throws {
        try verify(signedFile())
        let cert = TestIdentity.shared.certDER
        let other = try TestIdentity(commonName: "Other synthetic signer").certDER
        try verify(signedFile(certificates: [other, cert]))
        XCTAssertThrowsError(try verify(signedFile(certificates: [other])))
        XCTAssertThrowsError(try verify(signedFile(certificates: [cert, cert])))
        XCTAssertThrowsError(try verify(signedFile(wrongSigner: true)))
    }

    func testSignedMalformedStructuresAreRejected() throws {
        XCTAssertThrowsError(try verify(signedFile(contentType: PAdESSigner.oidIdData)))
        XCTAssertThrowsError(try verify(signedFile(attributeType: PAdESSigner.oidIdData)))
        XCTAssertThrowsError(try verify(signedFile(duplicateDigest: true)))
        XCTAssertThrowsError(try verify(signedFile(omitVersion: true)))
        XCTAssertThrowsError(try verify(signedFile(groups: [1, 2, 11, 11])))
        XCTAssertThrowsError(try verify(signedFile(groups: [1, 2, 11, 17])))
        XCTAssertThrowsError(try verify(signedFile(groups: [1, 11])))
        XCTAssertThrowsError(try verify(signedFile(groups: [2, 11])))
        let basic = try signedFile(groups: [1, 2])
        XCTAssertThrowsError(try verify(basic))
        try IdentityDocumentIntegrity.verify(sod: basic, dg1: dg1, dg2: dg2, dg11: nil)
    }
    #endif
}
