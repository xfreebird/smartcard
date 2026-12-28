#if os(macOS)
import AppKit
@testable import MoldSignKit
import SwiftUI
import XCTest

/// Exercise the non-demo paths with the repository's synthetic certificate and TD1
/// fixtures. No connected reader, system credential, camera session or listener.
@MainActor
final class MacOfflineTests: XCTestCase {
    private struct Vector: Decodable {
        struct Sample: Decodable { let dg1, dg2: Data }
        let jpeg: Sample
    }

    private struct Fixture {
        let model: AppModel
        let slot: CardSlot
        let certificate: SigningService.CertificateSummary
        let document: IdentityDocument
        let access: MemoryPinVault
        let previews: MemoryPinVault
        var id: String { certificate.sha1Hex }
    }

    func testNativeUSBDefaultsOnAndRememberingOffDoesNotGrantClientAccess() throws {
        try MacScreenFixture.prepare(demo: false)
        let defaults = AppPreferencesStore.defaults
        let keys = ["experimentalTokensEnabled", "safeNetClientEnabled", "cryptoMateClientEnabled", "nativeTokenDefaultsVersion"]
        for key in keys { defaults.removeObject(forKey: key) }
        defaults.set(false, forKey: "experimentalTokensEnabled")
        defaults.set(true, forKey: "safeNetClientEnabled")
        defaults.set(true, forKey: "cryptoMateClientEnabled")
        defer { for key in keys { defaults.removeObject(forKey: key) } }
        func launch() -> AppModel {
            AppModel(service: SigningService(), monitor: MockReaderMonitor(), vault: MemoryPinVault(),
                     documentVault: MemoryPinVault(), previewVault: MemoryPinVault(),
                     activityStore: MemoryActivityStore(), transportFactory: { _ in throw CardError.noReader })
        }
        let model = launch()
        XCTAssertTrue(model.experimentalTokens)
        XCTAssertTrue(model.service.experimentalTokens)
        XCTAssertFalse(model.service.safeNetClientEnabled)
        XCTAssertFalse(model.service.cryptoMateClientEnabled)
        defaults.set(true, forKey: "safeNetClientEnabled")
        defaults.set(true, forKey: "cryptoMateClientEnabled")
        defaults.removeObject(forKey: "experimentalTokensEnabled")
        let orphaned = launch()
        XCTAssertFalse(orphaned.service.safeNetClientEnabled)
        XCTAssertFalse(orphaned.service.cryptoMateClientEnabled)
        model.experimentalTokens = false
        XCTAssertEqual(defaults.object(forKey: "experimentalTokensEnabled") as? Bool, false)
        defaults.set(true, forKey: "safeNetClientEnabled")
        defaults.set(true, forKey: "cryptoMateClientEnabled")
        let restored = launch()
        XCTAssertFalse(restored.experimentalTokens)
        XCTAssertFalse(restored.service.experimentalTokens)
        XCTAssertFalse(restored.service.safeNetClientEnabled)
        XCTAssertFalse(restored.service.cryptoMateClientEnabled)
        restored.experimentalTokens = true
        let enabled = launch()
        XCTAssertTrue(enabled.service.experimentalTokens)
        XCTAssertFalse(enabled.service.safeNetClientEnabled)
        XCTAssertFalse(enabled.service.cryptoMateClientEnabled)
    }

    private func makeFixture(tokenSigner: TokenSigner? = nil, monitor: MockReaderMonitor = MockReaderMonitor(),
                             certificateReader: (any CertificateReading)? = nil) throws -> Fixture {
        try MacScreenFixture.prepare(demo: false)
        let defaults = AppPreferencesStore.defaults
        for key in ["registeredCardCertificates.v2", "savedPINCardCertificates", "phoneSignerPeers", "macLocalMCP.v1"] {
            defaults.removeObject(forKey: key)
        }
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            .appendingPathComponent("spec/vectors")
        let der = try Data(contentsOf: root.appendingPathComponent("encryption/test-signing-only.der"))
        #if !APP_STORE
        let cryptoMate = tokenSigner?.kind == .cryptoMateClient
        #else
        let cryptoMate = false
        #endif
        let certificate = SigningService.CertificateSummary(der: der, isEPass2003: tokenSigner?.kind == .ePass2003,
                                                            isIDPrime: tokenSigner?.kind == .safeNetUser || tokenSigner?.kind == .safeNetSignature,
                                                            isSafeNetClient: tokenSigner?.kind == .safeNetClient,
                                                            isCryptoMateClient: cryptoMate,
                                                            usesSignaturePIN: tokenSigner?.kind == .safeNetSignature)
        let json = try Data(contentsOf: root.appendingPathComponent("identity-preview.json"))
        let sample = try JSONDecoder().decode(Vector.self, from: json).jpeg
        // No DG11 personal number. The fixture certificate and TD1 are independent.
        let document = try IdentityDocument(dg1: sample.dg1, dg2: sample.dg2, dg11: nil)
        let access = MemoryPinVault(), previews = MemoryPinVault()
        defaults.set(tokenSigner != nil, forKey: "experimentalTokensEnabled")
        defaults.set(tokenSigner?.kind == .safeNetClient, forKey: "safeNetClientEnabled")
        defaults.set(cryptoMate, forKey: "cryptoMateClientEnabled")
        defer {
            defaults.removeObject(forKey: "experimentalTokensEnabled")
            defaults.removeObject(forKey: "safeNetClientEnabled")
            defaults.removeObject(forKey: "cryptoMateClientEnabled")
        }
        let model = AppModel(service: SigningService(), monitor: monitor, vault: MemoryPinVault(),
                             documentVault: access, previewVault: previews, certificateReader: certificateReader,
                             documentSigner: tokenSigner,
                             activityStore: MemoryActivityStore(),
                             transportFactory: { _ in throw CardError.noReader })
        guard !model.demoMode, !model.bridgeEnabled, model.phoneSigner.phones.isEmpty else {
            XCTFail("Offline screen tests require an isolated, unpaired Mac with the bridge disabled.")
            throw CancellationError()
        }
        model.start()
        let slot = CardSlot(reader: "Fixture reader", generation: 1, certificate: certificate)
        model.cards = [slot]
        model.selectCard(slot.reader)
        model.status = .ready(reader: slot.reader, holder: certificate.holder, validUntil: certificate.notAfter)
        return Fixture(model: model, slot: slot, certificate: certificate, document: document,
                       access: access, previews: previews)
    }

    func testSelectingPhoneBlocksPINChangeEvenWhenTheReaderRemainsReady() async throws {
        let monitor = MockReaderMonitor()
        let f = try makeFixture(monitor: monitor)
        monitor.send(.init(slots: [.init(name: f.slot.reader, state: .card, generation: f.slot.generation)]))
        XCTAssertTrue(f.model.canChangeCardPIN(for: f.slot))
        f.model.selectSigningSource(.phone)
        XCTAssertTrue(f.model.cardIsOnPhone)
        XCTAssertNil(f.model.pinChangeCard)
        let current = String(repeating: "x", count: CardPINRules.length)
        let new = String(repeating: "7", count: CardPINRules.length)
        let result = await f.model.changeCardPIN(for: f.slot, current: current, new: new)
        XCTAssertEqual(result, .unavailable)
        f.model.selectSigningSource(.reader)
        XCTAssertTrue(f.model.canChangeCardPIN(for: f.slot))
    }

    private actor TokenSigner: DocumentSigning {
        let failure: CardError?
        nonisolated let kind: USBTokenPIN
        var attempts: [String] = []
        init(_ failure: CardError? = nil, kind: USBTokenPIN = .ePass2003) {
            self.failure = failure
            self.kind = kind
        }
        func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary?,
                  progress: @escaping @Sendable (SigningService.Step) -> Void) async throws -> URL {
            let certificate = try XCTUnwrap(expectedCertificate)
            XCTAssertEqual(certificate.tokenPIN, kind)
            attempts.append(certificate.sha1Hex)
            switch kind {
            case .ePass2003: XCTAssertEqual(pin, "Test!7")
            case .safeNetUser: XCTAssertEqual(pin, "001234")
            case .safeNetSignature: XCTAssertEqual(pin, "0000\(attempts.count)")
            case .safeNetClient: XCTAssertEqual(pin, "Client #\(attempts.count)")
            #if !APP_STORE
            case .cryptoMateClient: XCTAssertEqual(pin, "Client #\(attempts.count)")
            #endif
            }
            XCTAssertEqual(reader, "Fixture reader")
            if let failure { throw failure }
            return item.url.deletingPathExtension().appendingPathExtension("signed")
        }
    }

    private struct TokenReader: CertificateReading {
        let choices: [SigningService.CertificateSummary]
        func readCertificates(reader: String) async throws -> [SigningService.CertificateSummary] { choices }
    }

    private func tokenOptions(idPrime: Bool = false) throws -> [SigningService.CertificateSummary] {
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            .appendingPathComponent("spec/vectors/encryption")
        return try ["test-signing-only.der", "test-recipient.der"].enumerated().map { index, name in
            SigningService.CertificateSummary(der: try Data(contentsOf: root.appendingPathComponent(name)),
                                              isEPass2003: !idPrime, isIDPrime: idPrime,
                                              usesSignaturePIN: idPrime && index == 1)
        }
    }

    private func checkSelector(_ model: AppModel, size: CardSelector.Size, menu: Bool) {
        let selector = CardSelector(size: size).environment(\.accessibilityEnabled, true)
        MacScreenFixture.render(selector, model: model, width: size == .compact ? 300 : 520) { host in
            let hasMenu = (host.accessibilityChildren() ?? []).contains { child in
                let element = child as AnyObject
                return element.accessibilityIdentifier?() == "signing.token.certificate" &&
                    element.accessibilityRole?() == .menuButton
            }
            XCTAssertEqual(hasMenu, menu, "\(size)")
        }
    }

    func testTokenFaceAndCertificateMenuInCompactAndLargeWallets() throws {
        XCTAssertNotNil(USBTokenFace.artworkBundle.image(forResource: "EPass2003"))
        XCTAssertNotNil(USBTokenFace.artworkBundle.image(forResource: "SafeNet"))
        for idPrime in [false, true] { try checkTokenFace(idPrime: idPrime) }
    }

    private func checkTokenFace(idPrime: Bool) throws {
        let options = try tokenOptions(idPrime: idPrime), monitor = MockReaderMonitor()
        let fixture = try makeFixture(tokenSigner: TokenSigner(), monitor: monitor)
        let model = fixture.model
        func insert(_ certificates: [SigningService.CertificateSummary], generation: Int) throws -> CardSlot {
            var slot = CardSlot(reader: fixture.slot.reader, generation: generation)
            try slot.setCertificates(certificates)
            model.cards = [slot]
            monitor.send(.init(slots: [.init(name: slot.reader, state: .card, generation: generation)]))
            return slot
        }
        func checkToken(_ selected: SigningService.CertificateSummary?, menu: Bool) throws {
            XCTAssertEqual(model.signingCertificate, selected)
            XCTAssertEqual(model.status.canSign, selected != nil)
            let slot = try XCTUnwrap(model.selectedCard)
            XCTAssertTrue(slot.isToken)
            XCTAssertFalse(model.canReadIdentityDocument(for: slot))
            let content = USBTokenContent(slot: slot)
            XCTAssertEqual(content.brand, idPrime ? "THALES" : "FEITIAN")
            XCTAssertEqual(content.title, idPrime ? "SafeNet eToken" : "ePass2003")
            XCTAssertEqual(content.artwork, idPrime ? "SafeNet" : "EPass2003")
            for size in [CardSelector.Size.compact, .large] {
                checkSelector(model, size: size, menu: menu)
                // An offscreen NSScrollView doesn't expose its SwiftUI document's children.
                // Host the face directly at the same width to check its VoiceOver element.
                let width = size.faceWidth(available: size == .compact ? 300 : 520)
                let face = USBTokenFace(token: content, width: width).environment(\.accessibilityEnabled, true)
                MacScreenFixture.render(face, model: model, width: width) { host in
                    let element = (host.accessibilityChildren() ?? []).first {
                        ($0 as AnyObject).accessibilityIdentifier?() == "signing.token.face"
                    }
                    guard let element, let label = (element as AnyObject).accessibilityLabel?() else {
                        return XCTFail("Missing accessible token face in \(size) wallet")
                    }
                    XCTAssertTrue(label.contains(content.title))
                    XCTAssertTrue(label.contains(slot.reader))
                    if let selected {
                        XCTAssertTrue(label.contains(selected.holder))
                        XCTAssertTrue(label.contains(selected.signingFingerprint))
                        XCTAssertTrue(label.contains(selected.signingExpiry))
                    } else {
                        XCTAssertTrue(label.contains(L10n.text(.token_choose_certificate)))
                    }
                    for other in options where other != selected {
                        XCTAssertFalse(label.contains(other.signingFingerprint))
                    }
                }
            }
        }
        _ = try insert([options[0]], generation: 2)
        try checkToken(options[0], menu: false)
        let multiple = try insert(options, generation: 3)
        try checkToken(nil, menu: true)
        XCTAssertTrue(model.selectTokenCertificate(options[1], in: multiple))
        try checkToken(options[1], menu: true)

        // The same synthetic DER on an eID must still use the identity card face.
        let eid = try insert([SigningService.CertificateSummary(der: options[0].der)], generation: 4)
        XCTAssertFalse(eid.isToken)
        XCTAssertTrue(IdentityCardContent(card: eid).accessibilityLabel.contains(options[0].holder))
        XCTAssertTrue(model.canReadIdentityDocument(for: eid))
        for size in [CardSelector.Size.compact, .large] {
            checkSelector(model, size: size, menu: false)
        }
    }

    func testBrowserChoosesTheExactTokenReaderAndIdentityWithoutChangingLocalSelection() throws {
        let options = try tokenOptions()
        var slot = CardSlot(reader: "Synthetic USB", generation: 1)
        try slot.setCertificates([options[1]])
        XCTAssertEqual(slot.certificate, options[1])
        try slot.setCertificates(options)
        XCTAssertNil(slot.certificate)
        XCTAssertThrowsError(try slot.setCertificates([options[0], options[0]]))
        let safeNet = try tokenOptions(idPrime: true)
        XCTAssertThrowsError(try slot.setCertificates([options[0], safeNet[1]]))
        slot.certificate = options[0]
        var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf",
                                    format: "PAdES-T", pinIncluded: false)
        request.isEPass2003 = true
        request.requiresNativePIN = true
        request.certificateSHA1 = options[1].sha1Hex
        request.tokenReader = slot.reader
        XCTAssertNil(slot.browserToken(request))
        request.tokenCertificateDER = options[0].der
        XCTAssertNil(slot.browserToken(request))
        request.tokenCertificateDER = options[1].der
        XCTAssertEqual(slot.browserToken(request), options[1])
        var other = CardSlot(reader: slot.reader, generation: 2)
        try other.setCertificates(safeNet)
        XCTAssertNil(other.browserToken(request), "Identical DER on a different family is not the approved token")
        request.isEPass2003 = false
        request.isIDPrime = true
        XCTAssertNil(other.browserToken(request), "The user PIN cannot replace a required signature PIN")
        request.usesSignaturePIN = true
        XCTAssertEqual(other.browserToken(request), safeNet[1])
        request.isEPass2003 = true
        request.isIDPrime = false
        request.usesSignaturePIN = false
        XCTAssertEqual(slot.certificate, options[0])
        XCTAssertTrue(options[1].signingLabel.hasSuffix("SHA-256 " + options[1].der.sha256().hexString.prefix(16).uppercased()))
        XCTAssertNotEqual(options[0].signingFingerprint, options[1].signingFingerprint)
        XCTAssertTrue(options[1].signingLabel.contains(options[1].signingExpiry))
        request.tokenReader = "Different reader"
        XCTAssertNil(slot.browserToken(request))
    }

    func testSafeNetClientRequiresBothOptInsAndForgetsSelectionOnDisable() async throws {
        let choices = try tokenOptions().map { SigningService.CertificateSummary(der: $0.der, isSafeNetClient: true) }
        let monitor = MockReaderMonitor()
        let fixture = try makeFixture(monitor: monitor, certificateReader: TokenReader(choices: choices))
        let model = fixture.model
        defer {
            AppPreferencesStore.defaults.removeObject(forKey: "experimentalTokensEnabled")
            AppPreferencesStore.defaults.removeObject(forKey: "safeNetClientEnabled")
        }
        monitor.send(.init(slots: [.init(name: fixture.slot.reader, state: .card, generation: 1)]))
        XCTAssertFalse(model.safeNetClientEnabled)
        model.safeNetClientEnabled = true
        XCTAssertFalse(model.service.safeNetClientEnabled)
        model.experimentalTokens = true
        XCTAssertFalse(model.safeNetClientEnabled)
        XCTAssertNil(model.signingCertificate)
        model.safeNetClientEnabled = true
        XCTAssertTrue(model.service.safeNetClientEnabled)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.selectedCard?.tokenCertificates.isEmpty == true && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let slot = try XCTUnwrap(model.selectedCard)
        XCTAssertEqual(slot.tokenCertificates, choices)
        XCTAssertTrue(slot.needsCertificateChoice)
        XCTAssertEqual(USBTokenContent(slot: slot).artwork, "SafeNet")
        XCTAssertTrue(model.selectTokenCertificate(choices[1], in: slot))
        XCTAssertEqual(model.signingCertificate, choices[1])
        model.safeNetClientEnabled = false
        XCTAssertNil(model.signingCertificate)
        XCTAssertTrue(model.selectedCard?.tokenCertificates.isEmpty == true)
        XCTAssertFalse(model.selectTokenCertificate(choices[0], in: slot))
        XCTAssertFalse(model.service.safeNetClientEnabled)
        model.safeNetClientEnabled = true
        model.experimentalTokens = false
        XCTAssertFalse(model.safeNetClientEnabled)
        XCTAssertFalse(model.service.safeNetClientEnabled)
        XCTAssertFalse(AppPreferencesStore.defaults.bool(forKey: "safeNetClientEnabled"))
    }

    func testSafeNetClientCannotSubstituteForIDPrimeWithIdenticalDER() throws {
        let options = try tokenOptions(idPrime: true)
        let client = SigningService.CertificateSummary(der: options[0].der, isSafeNetClient: true)
        var slot = CardSlot(reader: "Synthetic reader", generation: 1)
        XCTAssertThrowsError(try slot.setCertificates([client, options[1]]))
        XCTAssertThrowsError(try slot.setCertificates([.init(der: client.der, isIDPrime: true, isSafeNetClient: true)]))
        XCTAssertThrowsError(try slot.setCertificates([.init(der: client.der, isSafeNetClient: true, usesSignaturePIN: true)]))
        var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf",
                                    format: "PAdES-T", pinIncluded: false, isSafeNetClient: true)
        request.tokenReader = slot.reader
        request.tokenCertificateDER = client.der
        request.certificateSHA1 = client.sha1Hex
        try slot.setCertificates(options)
        XCTAssertNil(slot.browserToken(request))
        try slot.setCertificates([client])
        XCTAssertEqual(slot.browserToken(request), client)
        request.isIDPrime = true
        XCTAssertNil(slot.browserToken(request))
        request.isSafeNetClient = false
        XCTAssertNil(slot.browserToken(request))
    }

    func testSafeNetClientPINPolicy() {
        let request = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: true, tokenPIN: .safeNetClient)
        XCTAssertFalse(request.canRemember)
        XCTAssertEqual(request.tokenPIN?.hint, .token_safenet_client_pin_hint)
        XCTAssertEqual(request.tokenPIN?.instructions, .token_safenet_client_pin_description)
        XCTAssertTrue(request.accepts("A! 0"))
        XCTAssertTrue(request.accepts(String(repeating: "~", count: 64)))
        for invalid in ["abc", "１２３４", "abcd\n", String(repeating: "A", count: 65)] {
            XCTAssertFalse(request.accepts(invalid))
        }
    }

    #if !APP_STORE
    func testCryptoMateIsIndependentOfSafeNetAndForgetsTheSelectionWhenDisabled() async throws {
        let choices = try tokenOptions().map { SigningService.CertificateSummary(der: $0.der, isCryptoMateClient: true) }
        let monitor = MockReaderMonitor()
        let fixture = try makeFixture(monitor: monitor, certificateReader: TokenReader(choices: choices))
        let model = fixture.model
        defer {
            for key in ["experimentalTokensEnabled", "safeNetClientEnabled", "cryptoMateClientEnabled"] {
                AppPreferencesStore.defaults.removeObject(forKey: key)
            }
        }
        monitor.send(.init(slots: [.init(name: fixture.slot.reader, state: .card, generation: 1)]))
        XCTAssertFalse(model.cryptoMateClientEnabled)
        model.cryptoMateClientEnabled = true
        XCTAssertFalse(model.service.cryptoMateClientEnabled)
        model.experimentalTokens = true
        model.safeNetClientEnabled = true
        XCTAssertFalse(model.cryptoMateClientEnabled)
        let unsupportedDeadline = ContinuousClock.now + .seconds(3)
        while model.selectedCard?.problemText == nil && ContinuousClock.now < unsupportedDeadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        // The isolated test runner is the main bundle. Check the localization key and its
        // product argument directly, independent of the runner's language and resources.
        XCTAssertEqual(model.selectedCard?.problemText, .formatted(.token_recognized_unsupported, "ACS CryptoMate64"))
        XCTAssertNil(model.signingCertificate)
        model.safeNetClientEnabled = false
        model.cryptoMateClientEnabled = true
        XCTAssertTrue(model.service.cryptoMateClientEnabled)
        XCTAssertFalse(model.service.safeNetClientEnabled)
        let deadline = ContinuousClock.now + .seconds(3)
        while model.selectedCard?.tokenCertificates.isEmpty == true && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        let slot = try XCTUnwrap(model.selectedCard)
        XCTAssertTrue(slot.needsCertificateChoice)
        let content = USBTokenContent(slot: slot)
        XCTAssertEqual(content.brand, "ACS")
        XCTAssertEqual(content.title, "CryptoMate64")
        XCTAssertNil(content.artwork)
        XCTAssertTrue(content.accessibilityLabel.contains("ACS CryptoMate64"))
        XCTAssertTrue(model.selectTokenCertificate(choices[1], in: slot))
        XCTAssertEqual(model.signingCertificate, choices[1])
        model.cryptoMateClientEnabled = false
        XCTAssertFalse(model.service.cryptoMateClientEnabled)
        XCTAssertNil(model.signingCertificate)
        XCTAssertFalse(model.selectTokenCertificate(choices[0], in: slot))
        model.cryptoMateClientEnabled = true
        model.experimentalTokens = false
        XCTAssertFalse(model.cryptoMateClientEnabled)
        XCTAssertFalse(model.service.cryptoMateClientEnabled)
        XCTAssertFalse(AppPreferencesStore.defaults.bool(forKey: "cryptoMateClientEnabled"))
    }

    func testCryptoMateRequiresAnExactClientBindingAndItsOwnManualPIN() throws {
        let options = try tokenOptions()
        let acs = SigningService.CertificateSummary(der: options[0].der, isCryptoMateClient: true)
        let safeNet = SigningService.CertificateSummary(der: acs.der, isSafeNetClient: true)
        var slot = CardSlot(reader: "Synthetic reader", generation: 1)
        XCTAssertThrowsError(try slot.setCertificates([acs, .init(der: options[1].der, isSafeNetClient: true)]))
        XCTAssertThrowsError(try slot.setCertificates([.init(der: acs.der, isSafeNetClient: true, isCryptoMateClient: true)]))
        XCTAssertThrowsError(try slot.setCertificates([.init(der: acs.der, isCryptoMateClient: true, usesSignaturePIN: true)]))
        var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf",
                                    format: "PAdES-T", pinIncluded: false, isCryptoMateClient: true)
        request.tokenReader = slot.reader
        request.tokenCertificateDER = acs.der
        request.certificateSHA1 = acs.sha1Hex
        try slot.setCertificates([safeNet])
        XCTAssertNil(slot.browserToken(request))
        try slot.setCertificates([acs])
        XCTAssertEqual(slot.browserToken(request), acs)
        request.isSafeNetClient = true
        XCTAssertNil(slot.browserToken(request))
        request.isCryptoMateClient = false
        XCTAssertNil(slot.browserToken(request))
        let entry = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: true, tokenPIN: acs.tokenPIN)
        XCTAssertFalse(entry.canRemember)
        XCTAssertEqual(entry.tokenPIN?.hint, .token_cryptomate_client_pin_hint)
        XCTAssertEqual(entry.tokenPIN?.instructions, .token_cryptomate_client_pin_description)
        let rejected = AppModel.describe(CardError.signFailed("CryptoMate64 PIN rejected"))
        XCTAssertEqual(rejected.message, L10n.text(.ui_incorrect_pin))
        XCTAssertEqual(rejected.recovery, L10n.text(.ui_))
        XCTAssertTrue(entry.accepts("A! 0"))
        XCTAssertTrue(entry.accepts(String(repeating: "~", count: 64)))
        for invalid in ["abc", "１２３４", "abcd\n", String(repeating: "A", count: 65)] {
            XCTAssertFalse(entry.accepts(invalid))
        }
    }
    #endif

    func testTwoIdentitiesOnOneTokenNeedAnExplicitChoiceForEachInsertion() async throws {
        let options = try tokenOptions()
        let monitor = MockReaderMonitor()
        let signer = TokenSigner()
        let model = try makeFixture(tokenSigner: signer, monitor: monitor,
                                    certificateReader: TokenReader(choices: options)).model
        func insert(_ generation: Int) async throws -> CardSlot {
            monitor.send(.init(slots: [.init(name: "Fixture reader", state: .card, generation: generation)]))
            let deadline = ContinuousClock.now + .seconds(3)
            while model.selectedCard?.tokenCertificates.isEmpty == true && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(10))
            }
            XCTAssertEqual(model.cards.count, 1)
            let slot = try XCTUnwrap(model.selectedCard)
            XCTAssertEqual(slot.tokenCertificates, options)
            XCTAssertEqual(model.status, .choosingCertificate(reader: slot.reader))
            XCTAssertNil(model.signingCertificate)
            return slot
        }
        let original = try await insert(2)
        model.signItems = [SignItem(url: URL(fileURLWithPath: "/fixture/first.pdf"))]
        XCTAssertFalse(model.canSignDocuments)
        model.presentAuthUI = { [weak model] in
            XCTFail("An unselected token must not prompt for a PIN")
            model?.cancelPIN()
        }
        await model.signAll()
        do {
            _ = try await model.signAgentPDF(Data(), name: "sample.pdf", approve: { _ in
                XCTFail("A caller cannot implicitly choose the first certificate")
                return .rejected
            }, stillAuthorized: { true }, trackPIN: { _ in }, willSign: { XCTFail() })
            XCTFail("Expected a missing selection")
        } catch AppModel.AgentSigningError.noCard {}
        XCTAssertTrue(model.selectTokenCertificate(options[1], in: original))
        XCTAssertEqual(model.signingCertificate, options[1])
        XCTAssertTrue(model.canSignDocuments)
        model.presentAuthUI = { [weak model] in
            defer { model?.cancelPIN() }
            XCTAssertEqual(model?.pinRequest?.holder, options[1].signingLabel)
            if let request = model?.pinRequest { model?.submitPIN("Test!7", remember: false, for: request) }
        }
        await model.signAll()
        let attempts = await signer.attempts
        XCTAssertEqual(attempts, [options[1].sha1Hex])
        monitor.send(.init())
        XCTAssertNil(model.signingCertificate)
        let replacement = try await insert(3)
        XCTAssertFalse(model.selectTokenCertificate(options[0], in: original))
        XCTAssertNil(model.signingCertificate)
        XCTAssertTrue(model.selectTokenCertificate(options[0], in: replacement))
        XCTAssertEqual(model.signingCertificate, options[0])
        model.signItems = [SignItem(url: URL(fileURLWithPath: "/fixture/next.pdf"))]
        model.presentAuthUI = { [weak model] in
            guard let request = model?.pinRequest else { return XCTFail("Missing token PIN request") }
            monitor.send(.init())
            XCTAssertNil(model?.pinRequest)
            model?.submitPIN("Test!7", remember: false, for: request)
        }
        await model.signAll()
        let afterRemoval = await signer.attempts
        XCTAssertEqual(afterRemoval, attempts)
        XCTAssertNil(model.signingCertificate)
        let next = try await insert(4)
        XCTAssertTrue(model.selectTokenCertificate(options[1], in: next))
        model.presentAuthUI = { [weak model] in
            XCTFail("Removing the token during review must cancel before PIN entry")
            model?.cancelPIN()
        }
        do {
            _ = try await model.signAgentPDF(Data(), name: "review.pdf", approve: { certificate in
                XCTAssertEqual(certificate, options[1])
                monitor.send(.init())
                return .approved(nil)
            }, stillAuthorized: { true }, trackPIN: { _ in XCTFail() }, willSign: { XCTFail() })
            XCTFail("The removed token must not sign")
        } catch AppModel.AgentSigningError.noCard {}
        XCTAssertNil(model.signingCertificate)
    }

    func testTokenPINAttemptsFollowInsertionAcrossBrowserAndLocalIdentities() async throws {
        try await checkBrowserPINAttempts(idPrime: false)
        try await checkBrowserPINAttempts(idPrime: true)
    }

    private func checkBrowserPINAttempts(idPrime: Bool) async throws {
        let options = try tokenOptions(idPrime: idPrime), monitor = MockReaderMonitor()
        let signer = TokenSigner(kind: idPrime ? .safeNetSignature : .ePass2003)
        let model = try makeFixture(tokenSigner: signer, monitor: monitor).model
        func insert(_ generation: Int) throws {
            var slot = CardSlot(reader: "Fixture reader", generation: generation)
            try slot.setCertificates(options)
            model.cards = [slot]
            monitor.send(.init(slots: [.init(name: slot.reader, state: .card, generation: generation)]))
            XCTAssertTrue(model.selectTokenCertificate(options[1], in: slot))
        }
        func browser(_ index: Int, expecting remaining: Int?, result: CardError?) async {
            let certificate = options[index]
            var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf",
                                        format: "PAdES-T", pinIncluded: false)
            request.isEPass2003 = certificate.isEPass2003
            request.isIDPrime = certificate.isIDPrime
            request.usesSignaturePIN = certificate.usesSignaturePIN
            request.requiresNativePIN = true
            request.certificateSHA1 = certificate.sha1Hex
            request.tokenReader = "Fixture reader"
            request.tokenCertificateDER = certificate.der
            var prompts = 0
            model.presentAuthUI = { [weak model] in
                if let consent = model?.consentRequest {
                    model?.answerConsent(consent, approved: true, trust: false)
                } else {
                    defer { model?.cancelPIN() }
                    prompts += 1
                    XCTAssertEqual(model?.pinRequest?.attemptsLeft, remaining)
                    XCTAssertEqual(model?.pinRequest?.holder, certificate.signingLabel)
                    XCTAssertEqual(model?.pinRequest?.tokenPIN, certificate.tokenPIN)
                    if let request = model?.pinRequest {
                        model?.submitPIN(idPrime ? "001234" : "Test!7", remember: false, for: request)
                    }
                }
            }
            guard case .allow = await model.authorize(request) else { return XCTFail("Expected approval") }
            XCTAssertEqual(prompts, 1)
            model.handleBrowserTokenResult(request, error: result)
            XCTAssertEqual(model.signingCertificate, options[1])
        }
        try insert(2)
        await browser(0, expecting: nil, result: .wrongPIN(remaining: 2))
        model.presentAuthUI = { [weak model] in
            defer { model?.cancelPIN() }
            XCTAssertEqual(model?.pinRequest?.attemptsLeft, idPrime ? nil : 2)
            if let request = model?.pinRequest {
                model?.submitPIN(idPrime ? "00001" : "Test!7", remember: false, for: request)
            }
        }
        model.signItems = [SignItem(url: URL(fileURLWithPath: "/fixture/local.pdf"))]
        await model.signAll()
        let attempts = await signer.attempts
        XCTAssertEqual(attempts, [options[1].sha1Hex])
        await browser(0, expecting: idPrime ? 2 : nil, result: .wrongPIN(remaining: 1))
        await browser(1, expecting: idPrime ? nil : 1, result: nil)
        await browser(0, expecting: idPrime ? 1 : nil, result: .wrongPIN(remaining: 2))
        monitor.send(.init())
        try insert(3)
        await browser(0, expecting: nil, result: nil)
    }

    func testSignaturePINAndInstalledClientsRequireFreshPINForEachFile() async throws {
        for kind in USBTokenPIN.allCases where kind != .ePass2003 {
            let signer = TokenSigner(kind: kind)
            let f = try makeFixture(tokenSigner: signer)
            let model = f.model
            try model.vault.save("4321", certID: f.id)
            let files = ["a.pdf", "b.xml"]
            model.signItems = files.map { SignItem(url: URL(fileURLWithPath: "/fixture/" + $0)) }
            var prompts: [[String]] = []
            model.presentAuthUI = { [weak model] in
                defer { model?.cancelPIN() }
                guard let request = model?.pinRequest else { return XCTFail("Expected token PIN") }
                prompts.append(request.documentNames)
                XCTAssertEqual(request.tokenPIN, kind)
                XCTAssertFalse(request.canRemember)
                let pin = kind == .safeNetSignature ? "0000\(prompts.count)" : "Client #\(prompts.count)"
                model?.submitPIN(kind == .safeNetUser ? "001234" : pin, remember: true, for: request)
            }
            await model.signAll()
            let attempts = await signer.attempts
            XCTAssertEqual(attempts, [f.id, f.id])
            XCTAssertEqual(prompts, kind == .safeNetUser ? [files] : files.map { [$0] })
            XCTAssertTrue(model.signItems.isEmpty)
            XCTAssertTrue(model.knownSigningCertificates.isEmpty)
            XCTAssertFalse(model.hasStoredPIN)
            let saved = try await model.vault.load(certID: f.id, reason: "Fixture")
            XCTAssertEqual(saved, "4321")
        }
    }

    func testTokenBatchUsesOneManualPINWithoutRegisteringIdentityOrSavingPIN() async throws {
        let signer = TokenSigner()
        let f = try makeFixture(tokenSigner: signer)
        let model = f.model
        model.signItems = ["first.pdf", "second.xml"].map { SignItem(url: URL(fileURLWithPath: "/fixture/" + $0)) }
        var prompts = 0
        model.presentAuthUI = { [weak model] in
            defer { model?.cancelPIN() }
            prompts += 1
            XCTAssertEqual(model?.pinRequest?.documentNames, ["first.pdf", "second.xml"])
            if let request = model?.pinRequest { model?.submitPIN("Test!7", remember: true, for: request) }
        }
        await model.signAll()
        let attempts = await signer.attempts
        XCTAssertEqual(attempts, [f.id, f.id])
        XCTAssertEqual(prompts, 1)
        XCTAssertTrue(model.signItems.isEmpty)
        XCTAssertTrue(model.knownSigningCertificates.isEmpty)
        XCTAssertFalse(model.vault.hasPIN(certID: f.id))
    }

    func testTokenFailureEndsBatchWithoutTouchingTheSavedEIDCredential() async throws {
        for kind in USBTokenPIN.allCases {
            try await checkTokenFailure(kind)
        }
    }

    private func checkTokenFailure(_ kind: USBTokenPIN) async throws {
        let family: String
        switch kind {
        case .ePass2003: family = "ePass2003"
        case .safeNetUser, .safeNetSignature, .safeNetClient: family = "SafeNet"
        #if !APP_STORE
        case .cryptoMateClient: family = "CryptoMate64"
        #endif
        }
        for failure in [CardError.wrongPIN(remaining: 2), .signFailed("\(family) PIN outcome unknown"), .cardNotResponding] {
            let signer = TokenSigner(failure, kind: kind)
            let f = try makeFixture(tokenSigner: signer)
            let model = f.model
            try model.vault.save("1234", certID: f.id)
            XCTAssertFalse(model.hasStoredPIN)
            XCTAssertFalse(model.canSaveSigningPIN(for: f.slot))
            XCTAssertFalse(model.canReadIdentityDocument(for: f.slot))
            model.signItems = ["first.pdf", "second.xml"].map { SignItem(url: URL(fileURLWithPath: "/fixture/" + $0)) }
            model.presentAuthUI = { [weak model] in
                defer { model?.cancelPIN() }
                XCTAssertEqual(model?.pinRequest?.tokenPIN, kind)
                XCTAssertEqual(model?.pinRequest?.canRemember, false)
                guard let request = model?.pinRequest else { return XCTFail("Expected token PIN") }
                switch kind {
                case .ePass2003: model?.submitPIN("Test!7", remember: true, for: request)
                case .safeNetUser: model?.submitPIN("001234", remember: true, for: request)
                case .safeNetSignature: model?.submitPIN("00001", remember: true, for: request)
                case .safeNetClient: model?.submitPIN("Client #1", remember: true, for: request)
                #if !APP_STORE
                case .cryptoMateClient: model?.submitPIN("Client #1", remember: true, for: request)
                #endif
                }
            }
            await model.signAll()
            let attempts = await signer.attempts
            XCTAssertEqual(attempts, [f.id])
            XCTAssertNotNil(model.signItems.first?.signingError)
            XCTAssertNil(model.signItems.last?.signingError)
            if case .signFailed = failure {
                XCTAssertEqual(model.lastError?.message, L10n.text(.token_epass_pin_unknown))
            }
            let saved = try await model.vault.load(certID: f.id, reason: "Fixture")
            XCTAssertEqual(saved, "1234")
        }
    }

    func testIdentityIntroductionOffersAllThreeMethodsWhileCameraSetupIsBlocked() async throws {
        let f = try makeFixture()
        XCTAssertFalse(f.model.hasStoredIdentityPreview(certID: f.id))
        XCTAssertFalse(f.model.hasStoredIdentityAccess(certID: f.id))

        let started = expectation(description: "Camera setup started")
        let resume = DispatchSemaphore(value: 0)
        let setup = Task {
            await IdentityCameraSetup.perform {
                started.fulfill()
                return !Thread.isMainThread && resume.wait(timeout: .now() + 5) == .success
            }
        }
        await fulfillment(of: [started], timeout: 2)

        // Ask SwiftUI to build the in-process accessibility tree even without a
        // screen reader. Never press Camera or Choose, which could open system UI.
        let sheet = IdentityDocumentSheet(card: f.slot).environment(\.accessibilityEnabled, true)
        MacScreenFixture.render(sheet, model: f.model, width: 582) { host in
            var actions = Set<String>()
            for child in host.accessibilityChildren() ?? [] {
                // SwiftUI supplies virtual elements as well as AppKit controls.
                let element = child as AnyObject
                guard let id = element.accessibilityIdentifier?(), id.hasPrefix("identity."),
                      let role = element.accessibilityRole?(), role == .button || role == .link,
                      element.isAccessibilityEnabled?() == true else { continue }
                actions.insert(id)
            }
            XCTAssertEqual(actions, ["identity.camera", "identity.choose", "identity.method"])
        }
        XCTAssertNil(f.model.pinRequest)
        XCTAssertNil(f.model.identityDocument(for: f.slot))
        resume.signal()
        let finished = await setup.value
        XCTAssertEqual(finished, true, "The sheet must render before camera setup finishes")
    }

    func testCameraSetupTimesOutAndIgnoresLateResults() async {
        let resume = DispatchSemaphore(value: 0)
        let timedOut = await IdentityCameraSetup.perform(timeout: .milliseconds(100)) {
            _ = resume.wait(timeout: .now() + 3)
            return "late"
        }
        XCTAssertNil(timedOut)
        resume.signal()
        let retry = await IdentityCameraSetup.perform { "new" }
        XCTAssertEqual(retry, "new")
    }

    func testClosingSheetCancelsCameraSetupWithoutWaitingForService() async {
        let started = expectation(description: "Camera setup started")
        let resume = DispatchSemaphore(value: 0)
        let setup = Task {
            await IdentityCameraSetup.perform {
                started.fulfill()
                return resume.wait(timeout: .now() + 5) == .success
            }
        }
        await fulfillment(of: [started], timeout: 2)
        setup.cancel()
        let result = await setup.value
        XCTAssertNil(result)
        resume.signal()
    }

    private final class ProbeToken: CardTransport {
        let readerName = "Synthetic reader with private serial ABCDEF0123"
        let atr: Data?
        var usesPCSCT0 = false
        private(set) var commands = [Data]()
        private(set) var disconnected = false
        private(set) var prepared = false

        init(atr: String) { self.atr = Data(hex: atr) }
        func prepareForTokenSigning() { prepared = true }
        func transmit(_ apdu: Data) throws -> Data {
            commands.append(apdu)
            return Data([0x6A, 0x82])
        }
        func disconnect() { disconnected = true }
    }

    func testGatedTransportForwardsTokenPreparationOnlyWhileConnected() throws {
        let gate = DemoHardwareGate(demo: false)
        XCTAssertTrue(gate.begin())
        let base = ProbeToken(atr: "3B00")
        let wrapper = GatedCardTransport(base: base, gate: gate)
        XCTAssertFalse(wrapper.usesPCSCT0)
        base.usesPCSCT0 = true
        XCTAssertTrue(wrapper.usesPCSCT0)
        XCTAssertEqual(wrapper.atr, base.atr)
        try wrapper.prepareForTokenSigning()
        XCTAssertTrue(base.prepared)
        wrapper.disconnect()
        XCTAssertFalse(wrapper.usesPCSCT0)
        XCTAssertFalse(gate.isBusy)
        XCTAssertThrowsError(try wrapper.prepareForTokenSigning())
        XCTAssertTrue(base.commands.isEmpty)
    }

    func testDiagnosticsRecognizeTokensWithoutEnablingSigningOrLeavingAStaleReport() async throws {
        let model = try makeFixture().model
        let session = DeviceReportSession()
        func renderReport() {
            MacScreenFixture.render(DeviceReportSheet(session: session), model: model, width: 560, height: 520)
        }
        let form = Form { DiagnosticsSettings(showsReport: .constant(false)) }
            .deviceReportSheet(isPresented: .constant(false))
        MacScreenFixture.render(form, model: model, width: 540, height: 480)
        renderReport()
        XCTAssertNil(session.report)
        XCTAssertFalse(session.failed)
        XCTAssertFalse(AppDiagnostics.isRecording)

        for (atr, match, signing) in [
            ("3BD518008131FE7D68BF81AA4547", "exact", "unsupported"),
            ("3BBE96000041052000A1B2C3D4E5F600009000", "masked", "unsupported"),
            ("3BFF1800008131804380318065B0A1B2C3D412021082900055", "masked", "unsupported"),
            ("3B9F958131FE9F006646530540081871DF000000000053", "masked", "experimental"),
            ("3B9F958131FE9F006646530540301871DF00000000006B", "masked", "experimental")
        ] {
            let token = ProbeToken(atr: atr)
            model.service.transportFactory = { _ in token }
            await session.read(using: model)
            XCTAssertFalse(session.reading)
            XCTAssertFalse(session.failed)
            let text = try XCTUnwrap(session.report)
            XCTAssertTrue(text.contains("atr-match " + match))
            XCTAssertTrue(text.contains("token-signing " + signing))
            XCTAssertFalse(text.uppercased().contains("A1B2C3D4"))
            XCTAssertFalse(text.contains("ABCDEF0123"))
            if atr.hasPrefix("3BBE") {
                XCTAssertTrue(text.contains("family " + TokenFamily.cryptoMate64.rawValue))
                XCTAssertTrue(token.commands.isEmpty, "ACS diagnostics use only the reader's ATR")
            } else {
                XCTAssertFalse(token.commands.isEmpty)
            }
            XCTAssertTrue(token.commands.allSatisfy(DeviceProbe.allows))
            XCTAssertTrue(token.disconnected)
            XCTAssertNil(model.pinRequest)
            renderReport()
            let attachment = TextFile(data: Data(text.utf8))
            XCTAssertEqual(attachment.name, "esemnbun-device-report.txt")
            XCTAssertEqual(String(decoding: attachment.data, as: UTF8.self), text)
        }

        model.service.transportFactory = { _ in throw CardError.noReader }
        await session.read(using: model)
        XCTAssertTrue(session.failed)
        XCTAssertFalse(session.reading)
        XCTAssertNil(session.report, "An unplugged token must not leave its predecessor available to share")
        renderReport()
        XCTAssertFalse(AppDiagnostics.isRecording)
        XCTAssertNil(model.pinRequest)
    }

    func testOlderScanAndSavedCopyConvergeOnlyAfterSuccessfulUnlock() async throws {
        let f = try makeFixture()
        let model = f.model
        let index = SavedCardIdentityStore(defaults: AppPreferencesStore.defaults)
        AppPreferencesStore.defaults.set([f.id: f.certificate.der], forKey: "savedPINCardCertificates")
        let fields = try XCTUnwrap(IdentityAccessFields(document: f.document, certificateDER: f.certificate.der))
        try f.access.save(fields.encoded(), certID: f.id)
        MacScreenFixture.render(IdentityDocumentSheet(card: f.slot), model: model, width: 582)
        let copy = try f.document.savedPreview(certificateDER: f.certificate.der)
        try f.previews.save(copy.base64EncodedString(), certID: f.id)
        model.restoreSavedCards()
        XCTAssertTrue(index.isRegistered(f.certificate.der))
        XCTAssertEqual(model.registeredCards.count, 1)
        XCTAssertEqual(model.registeredCards.first?.certificateDER, f.certificate.der)
        XCTAssertEqual(model.savedAccessAccounts, [f.id])
        XCTAssertEqual(model.savedPreviewAccounts, [f.id])
        XCTAssertNil(model.identityDocument(for: f.slot))
        XCTAssertNil(model.resumableReaderCard)
        try await model.restoreIdentityPreview(for: f.slot)
        XCTAssertTrue(model.identityFromSavedPreview)
        XCTAssertEqual(model.identityDocument(for: f.slot)?.documentReference, f.document.documentReference)
        XCTAssertTrue(model.savedAccessAccounts.isEmpty)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        XCTAssertTrue(model.canLockIdentityDetails)
        XCTAssertThrowsError(try model.saveIdentityPreview(for: f.slot))
        MacScreenFixture.render(IdentityDocumentSheet(card: f.slot), model: model, width: 632)
        MacScreenFixture.render(MacSavedCardsView(), model: model, width: 560, height: 530)
        model.selectSigningSource(.phone)
        XCTAssertTrue(model.cardIsOnPhone)
        XCTAssertNil(model.identityDocument(for: f.slot))
        XCTAssertNil(model.signingCertificate)
        model.selectSigningSource(.reader)
        XCTAssertEqual(model.identityDocument(for: f.slot)?.portrait, f.document.portrait)
        model.cards = []
        XCTAssertNil(model.identityDocument(for: f.slot))
        let reinserted = CardSlot(reader: f.slot.reader, generation: 2, certificate: f.certificate)
        model.cards = [reinserted]
        XCTAssertEqual(model.resumableReaderCard, reinserted)
        await model.resumeReaderPreview(f.slot)
        XCTAssertNil(model.identityDocument(for: reinserted))
        await model.resumeReaderPreview(reinserted)
        XCTAssertEqual(model.identityDocument(for: reinserted)?.documentReference, f.document.documentReference)
        model.clearCardDetails(reinserted, onPhone: false)
        XCTAssertNil(model.resumableReaderCard)
        XCTAssertFalse(model.canLockIdentityDetails)
        XCTAssertEqual(model.savedPreviewAccounts, [f.id])
    }

    func testDisconnectedSettingsPreviewDoesNotAuthorizeAReaderOrSurviveLock() async throws {
        let f = try makeFixture()
        let model = f.model
        model.cards = []
        let bytes = try f.document.savedPreview(certificateDER: f.certificate.der)
        try f.previews.save(bytes.base64EncodedString(), certID: f.id)
        XCTAssertTrue(model.knownSigningCertificates.isEmpty)
        XCTAssertEqual(model.registeredCards.first?.hasPreview, true)
        let local = try await model.loadRegisteredPreview(certID: f.id)
        XCTAssertEqual(local.documentReference, f.document.documentReference)
        XCTAssertNil(model.registeredPreview(for: "other"))
        XCTAssertEqual(model.registeredPreview(for: f.id)?.portrait, f.document.portrait)
        XCTAssertTrue(model.knownSigningCertificates.isEmpty)
        model.cards = [f.slot]
        XCTAssertNil(model.resumableReaderCard)
        XCTAssertNil(model.identityDocument(for: f.slot))
        model.identityUnlockMinutes = 5
        XCTAssertEqual(model.identityUnlockMinutes, 5)
        XCTAssertNil(model.registeredPreview(for: f.id))
        XCTAssertFalse(model.canLockIdentityDetails)
        model.identityUnlockMinutes = 999
        XCTAssertEqual(model.identityUnlockMinutes, 15)
        let bound = try await model.loadRegisteredPreview(certID: f.id)
        XCTAssertEqual(bound.documentReference, local.documentReference)
        XCTAssertEqual(model.knownSigningCertificates, [f.certificate])
        XCTAssertEqual(model.resumableReaderCard, f.slot)
        model.lockIdentityDetails()
        XCTAssertNil(model.registeredPreview(for: f.id))
        XCTAssertNil(model.resumableReaderCard)
        XCTAssertTrue(model.forgetIdentityPreview(certID: f.id))
        XCTAssertEqual(model.registeredCards.first?.hasPreview, false)
        XCTAssertEqual(model.signingCertificate, f.certificate)
    }

    func testInvalidAndMismatchedCopiesDoNotEraseOldScanOrGrantAccess() async throws {
        let f = try makeFixture()
        let model = f.model
        let fields = try XCTUnwrap(IdentityAccessFields(document: f.document, certificateDER: f.certificate.der))
        try f.access.save(fields.encoded(), certID: f.id)
        let wrong = try f.document.savedPreview(certificateDER: Data([1, 2, 3]))
        for text in ["invalid", wrong.base64EncodedString()] {
            try f.previews.save(text, certID: f.id)
            do {
                try await model.restoreIdentityPreview(for: f.slot)
                XCTFail("The preview must belong to this certificate")
            } catch AppModel.CardStorageError.invalidAccess {}
            XCTAssertNil(model.identityDocument(for: f.slot))
            XCTAssertNil(model.resumableReaderCard)
            XCTAssertFalse(model.readingIdentityDocument)
            XCTAssertTrue(model.hasStoredIdentityAccess(certID: f.id))
            XCTAssertTrue(model.canChangeSigningMethod)
        }
        XCTAssertTrue(model.forgetIdentityPreview(certID: f.id))
        XCTAssertTrue(model.savedAccessAccounts.isEmpty)
        XCTAssertTrue(model.savedPreviewAccounts.isEmpty)
    }

    func testFailedChipRefreshKeepsTheSavedFieldsForAnotherAttempt() async throws {
        let f = try makeFixture()
        let model = f.model
        let fields = try XCTUnwrap(IdentityAccessFields(document: f.document, certificateDER: f.certificate.der))
        try f.access.save(fields.encoded(), certID: f.id)
        // The QA transport always refuses to connect. Neither source of the
        // printed fields may be discarded because this reader is unavailable.
        for savedCopy in [false, true] {
            if savedCopy {
                let bytes = try f.document.savedPreview(certificateDER: f.certificate.der)
                try f.previews.save(bytes.base64EncodedString(), certID: f.id)
                try await model.restoreIdentityPreview(for: f.slot)
            }
            do {
                try await model.readUsingSavedAccess(for: f.slot)
                XCTFail("The offline transport cannot read a chip")
            } catch TravelDocumentReader.Failure.connectionLost {}
            XCTAssertEqual(model.hasStoredIdentityAccess(certID: f.id), !savedCopy)
            XCTAssertEqual(model.hasStoredIdentityPreview(certID: f.id), savedCopy)
            XCTAssertTrue(model.canReadIdentityDocument(for: f.slot))
            XCTAssertFalse(model.readingIdentityDocument)
            XCTAssertNil(model.identityDocument(for: f.slot))
            XCTAssertNil(model.pinRequest)
        }
    }

    func testOfflinePhoneCannotImportOrRegisterACachedCard() async throws {
        let f = try makeFixture()
        let model = f.model
        model.selectSigningSource(.phone)
        let card = PhoneIdentityPreview.Card(id: UUID(), certificate: f.certificate, supportsImport: true)
        model.phoneSigner.preview.connect(card)
        XCTAssertNil(model.livePhoneCard)
        XCTAssertNil(model.phoneDetailsAction(for: card))
        XCTAssertFalse(model.registerPhoneCard(card))
        XCTAssertThrowsError(try model.savePhonePreview(card))
        for source in [PhoneIdentityPreview.Source.keychain, .phone] {
            do {
                try await model.openPhoneDetails(card, from: source)
                XCTFail("A cached certificate is insufficient without a paired session")
            } catch is CancellationError {}
        }
        MacScreenFixture.render(CardScreen(inSettings: true), model: model, width: 560, height: 530)
        MacScreenFixture.render(PhoneSignerPanel(placement: .addCard), model: model, width: 400)
        MacScreenFixture.render(SigningSourcePicker(), model: model, width: 320)
        XCTAssertTrue(model.registeredCards.isEmpty)
        XCTAssertNil(model.phoneSigner.preview.document)
        model.selectSigningSource(.reader)
        XCTAssertEqual(model.signingCertificate, f.certificate)
    }

    func testSavePINDoesNotReadPhotoAndForgetRemovesOnlyThisCard() throws {
        let f = try makeFixture()
        let model = f.model
        MacScreenFixture.render(CardScreen(), model: model, width: 640, height: 560)
        XCTAssertTrue(model.canSaveSigningPIN(for: f.slot))
        XCTAssertThrowsError(try model.saveSigningPIN("x", for: f.slot))
        try model.saveSigningPIN(String(Int.random(in: 1000...9999)), for: f.slot)
        XCTAssertTrue(model.hasStoredPIN)
        XCTAssertFalse(model.canSaveSigningPIN(for: f.slot))
        XCTAssertTrue(model.savedPreviewAccounts.isEmpty)
        XCTAssertEqual(model.registeredCards.map(\.id), [f.id])
        let other = String(repeating: "b", count: 40)
        try model.vault.save("fixture-only", certID: other)
        let copy = try f.document.savedPreview(certificateDER: f.certificate.der)
        try f.previews.save(copy.base64EncodedString(), certID: f.id)
        XCTAssertEqual(model.registeredCards.count, 2)
        MacScreenFixture.render(MacSavedCardsView(), model: model, width: 560, height: 530)
        XCTAssertTrue(model.forgetCard(certID: f.id))
        model.restoreSavedCards()
        XCTAssertFalse(model.hasStoredPIN)
        XCTAssertTrue(model.savedPreviewAccounts.isEmpty)
        XCTAssertEqual(model.registeredCards.map(\.id), [other])
        XCTAssertEqual(model.selectedCard, f.slot)
        XCTAssertTrue(model.deleteSavedPIN(certID: other))
        XCTAssertTrue(model.registeredCards.isEmpty)
    }

    func testMCPClientManagementLeavesListenerDisabledAndInvalidatesOldFolderGrants() throws {
        let model = try makeFixture().model
        let service = MacMCPService.shared
        guard !service.enabled, !service.hasFolder else {
            XCTFail("Expected an unconfigured service")
            return
        }
        service.start(model: model)
        defer { service.forgetFolder() }
        MacScreenFixture.render(MacMCPSettingsRow(), model: model, width: 520)
        MacScreenFixture.render(MacMCPSettings(), model: model, width: 528)
        XCTAssertThrowsError(try service.createClient(name: "Test"))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let replacement = folder.appendingPathComponent("Replacement", isDirectory: true)
        try FileManager.default.createDirectory(at: replacement, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try service.chooseFolder(folder)
        XCTAssertTrue(service.hasFolder)
        XCTAssertEqual(service.status, .off)
        MacScreenFixture.render(MacMCPSettings(), model: model, width: 528)
        MacScreenFixture.render(MacMCPAddClient(), model: model, width: 446)
        XCTAssertTrue(service.clients.isEmpty, "Opening setup must not issue a credential")
        let token = try service.createClient(name: "  Example  ")
        let client = try XCTUnwrap(service.clients.first)
        XCTAssertTrue(client.accepts(token))
        XCTAssertEqual(client.name, "Example")
        XCTAssertNil(service.availableClientName("example"))
        XCTAssertThrowsError(try service.createClient(name: "Example"))
        for config in MacMCPConfig.allCases {
            let snippet = config.snippet(token: token)
            XCTAssertTrue(snippet.contains("Bearer " + token))
            if config != .other { XCTAssertTrue(snippet.contains(MacMCPConfig.endpoint)) }
            XCTAssertFalse(snippet.contains(folder.path))
            XCTAssertFalse(snippet.contains(model.selectedReaderName ?? "Fixture reader"))
        }
        service.revoke(client.id)
        XCTAssertTrue(service.clients.isEmpty)
        // The settings sheet should stop growing after three clients. A fourth
        // should scroll into view without moving the footer or resizing the window.
        var heights: [CGFloat] = []
        for format in MacMCPConfig.allCases.prefix(4) {
            _ = try service.createClient(name: format.title)
            heights.append(MacScreenFixture.render(MacMCPSettings(), model: model, width: 528).height)
        }
        XCTAssertGreaterThan(heights[2], heights[0])
        XCTAssertEqual(heights[2], heights[3], accuracy: 1)
        MacScreenFixture.render(MacMCPAddClient(), model: model, width: 446)
        XCTAssertEqual(service.clients.count, 4)
        try service.chooseFolder(replacement)
        XCTAssertTrue(service.clients.isEmpty)
        XCTAssertFalse(service.enabled)
        XCTAssertEqual(service.status, .off)
    }

    func testAgentBatchReviewsOnceAndCancelsOnePINForAllDocuments() async throws {
        let fixture = try makeFixture()
        let model = fixture.model
        let names = ["First.pdf", "Second.pdf", "Third.pdf"]
        var reviews = 0, prompts = 0
        var cancel: (() -> Void)?
        model.presentAuthUI = { [weak model] in
            prompts += 1
            XCTAssertEqual(model?.pinRequest?.documentNames, names)
            XCTAssertEqual(model?.pinRequest?.canRemember, false)
            if let cancel { cancel() } else { XCTFail("Missing cancellation handler"); model?.cancelPIN() }
        }
        defer { model.presentAuthUI = nil }
        do {
            try await model.signAgentDocuments(names.map { ($0, Data()) }, approve: { certificate in
                reviews += 1
                XCTAssertEqual(certificate, fixture.certificate)
                XCTAssertFalse(model.canChangeSigningMethod)
                return .approvedBatch([nil, nil, nil])
            }, stillAuthorized: { true }, trackPIN: { cancel = $0 }, willSign: {
                XCTFail("A cancelled PIN request must never start signing")
            }, signed: { _, _ in XCTFail("No PDF should have been signed") })
            XCTFail("A cancelled batch must not succeed")
        } catch AppModel.AgentSigningError.cancelled {}
        XCTAssertEqual(reviews, 1)
        XCTAssertEqual(prompts, 1)
        XCTAssertNil(cancel)
        XCTAssertNil(model.pinRequest)
        XCTAssertTrue(model.canChangeSigningMethod)
    }

    func testAgentCancellationStopsBeforeAnyPINOrCardOperation() async throws {
        let f = try makeFixture()
        let model = f.model
        var reviewed = false
        do {
            _ = try await model.signAgentPDF(Data(), name: "Fixture.pdf", approve: { certificate in
                reviewed = true
                XCTAssertEqual(certificate, f.certificate)
                XCTAssertFalse(model.canChangeSigningMethod)
                XCTAssertFalse(model.forgetCard(certID: f.id))
                return .rejected
            }, stillAuthorized: { true }, trackPIN: { _ in XCTFail() }, willSign: { XCTFail() })
            XCTFail("Rejected review allowed signing")
        } catch AppModel.AgentSigningError.cancelled {}
        XCTAssertTrue(reviewed)
        XCTAssertTrue(model.canChangeSigningMethod)
        XCTAssertNil(model.pinRequest)
        XCTAssertNil(model.currentStep)
    }
}
#endif
