import XCTest
@testable import MoldSignKit

final class IdentityPreviewVectorTests: XCTestCase {
    private struct Vectors: Decodable {
        struct Sample: Decodable {
            let dg1, dg2, dg11: Data
            let reference: String
            let mobilePreview, savedPreview: Data
        }

        let certificate: Data
        let jpeg, jp2: Sample
    }

    func testIDPv1StorageAndPhoneTransfer() throws {
        let url = VectorTests.repoRoot.appendingPathComponent("spec/vectors/identity-preview.json")
        let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
        for sample in [vectors.jpeg, vectors.jp2] {
            let chip = try IdentityDocument(dg1: sample.dg1, dg2: sample.dg2, dg11: sample.dg11)
            XCTAssertEqual(chip.documentReference, sample.reference)
            XCTAssertEqual(try chip.mobilePreview(), sample.mobilePreview)
            XCTAssertEqual(try chip.savedPreview(certificateDER: vectors.certificate), sample.savedPreview)

            let phone = try IdentityDocument(mobilePreview: sample.mobilePreview, reference: sample.reference)
            XCTAssertEqual(try phone.savedPreview(certificateDER: vectors.certificate), sample.savedPreview)
            let desktop = try IdentityDocument(savedPreview: sample.savedPreview, certificateDER: vectors.certificate)
            XCTAssertEqual(try desktop.mobilePreview(), sample.mobilePreview)
            XCTAssertThrowsError(try IdentityDocument(savedPreview: sample.mobilePreview, certificateDER: vectors.certificate))
        }
    }
}
