import XCTest
@testable import MoldSignKit

final class SavedPINCredentialTests: XCTestCase {
    private func summary(_ der: Data, ePass: Bool = false, idPrime: Bool = false,
                         client: Bool = false, cryptoMate: Bool = false, signature: Bool = false) -> SigningService.CertificateSummary {
        .init(der: der, holder: "Fixture", subjectDN: "", issuer: "", issuerName: "", serialDecimal: "1",
              sha1Hex: der.sha1().hexString, notAfter: nil, isEPass2003: ePass, isIDPrime: idPrime,
              isSafeNetClient: client, isCryptoMateClient: cryptoMate, usesSignaturePIN: signature)
    }

    func testNativeCredentialsBindCompleteCertificateFamilyAndPINRole() throws {
        let der = Data([1, 2, 3])
        let eid = summary(der)
        let ePass = summary(der, ePass: true)
        let user = summary(der, idPrime: true)
        let signature = summary(der, idPrime: true, signature: true)
        XCTAssertEqual(eid.savedPINCredentialID, eid.sha1Hex)
        XCTAssertEqual(summary(Data()).savedPINCredentialID, summary(Data()).sha1Hex,
                       "Existing eID/demo accounts preserve their SHA-1 compatibility identifier")
        let digest = der.sha256().hexString.lowercased()
        XCTAssertEqual(ePass.savedPINCredentialID, "token-v1:epass2003:user:" + digest)
        XCTAssertEqual(user.savedPINCredentialID, "token-v1:idprime:user:" + digest)
        XCTAssertEqual(signature.savedPINCredentialID, "token-v1:idprime:signature:" + digest)
        XCTAssertEqual(Set([eid, ePass, user, signature].compactMap(\.savedPINCredentialID)).count, 4)
        XCTAssertNotEqual(user.savedPINCredentialID,
            summary(Data([1, 2, 4]), idPrime: true).savedPINCredentialID)
    }

    func testInstalledClientsAndAmbiguousFamiliesCannotSavePINs() {
        let der = Data([1])
        let summaries = [
            summary(Data(), ePass: true),
            summary(der, client: true),
            summary(der, cryptoMate: true),
            summary(der, ePass: true, idPrime: true),
            summary(der, ePass: true, signature: true),
            summary(der, signature: true)
        ]
        XCTAssertTrue(summaries.allSatisfy { !$0.supportsSavedPIN && $0.savedPINCredentialID == nil })
    }

    func testSupportedNativeReaderDescriptionsNeedNoExperimentalFlag() {
        XCTAssertTrue(ExperimentalTokens.cardState(atr: EPass2003Channel.atr, enabled: false).contains("cert --epass2003"))
        let atr = ATRPattern(atr: "3B7F00000080318065B0846160FB120FFD829000", mask: "").atr
        XCTAssertTrue(ExperimentalTokens.cardState(atr: atr, enabled: false).contains("cert --safenet"))
        let installedClient = TokenRecognizer.patterns.first { $0.family == .safeNetJava }?.pattern.atr
        XCTAssertEqual(ExperimentalTokens.cardState(atr: installedClient, enabled: false), "card present")
    }

    func testStableNativeOptOutStopsExactProfilesBeforeAnyAPDUOrPINPrompt() throws {
        final class Transport: CardTransport {
            let readerName = "Fixture reader"
            let atr: Data?
            var commands = 0
            init(_ atr: Data) { self.atr = atr }
            func transmit(_ command: Data) throws -> Data { commands += 1; throw CardError.cardNotResponding }
            func disconnect() {}
        }
        let idPrime = Data(hex: "3B7F00000080318065B0846160FB120FFD829000")
        for (atr, family, certificate) in [
            (EPass2003Channel.atr, TokenFamily.ePass2003, summary(Data([1]), ePass: true)),
            (idPrime, TokenFamily.idPrime, summary(Data([1]), idPrime: true))
        ] {
            let service = SigningService(), transport = Transport(atr)
            XCTAssertTrue(service.nativeTokensEnabled)
            service.nativeTokensEnabled = false
            service.experimentalTokens = true
            service.transportFactory = { _ in transport }
            XCTAssertThrowsError(try service.readCertificates(reader: transport.readerName)) {
                XCTAssertEqual($0 as? UnsupportedTokenError, .init(family: family))
            }
            XCTAssertThrowsError(try service.signPDF(Data(), askingPIN: {
                XCTFail("Native opt-out must stop before requesting a PIN"); return ""
            }, reader: transport.readerName, expectedCertificate: certificate))
            XCTAssertEqual(transport.commands, 0)
        }
    }
}
