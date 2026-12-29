#if DEBUG
import SwiftUI
import XCTest
@testable import MoldSignKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Hosted, offscreen UI fixtures. MemoryPinVault and synthetic certificates do not
/// establish real keyboard, biometric, Keychain or hardware acceptance.
@MainActor
final class TokenSettingsFixtureTests: XCTestCase {
    func testUSBExpiryMatchesIDCardDayMonthYearAcrossAppLanguages() throws {
        let defaults = AppPreferencesStore.defaults
        guard defaults !== UserDefaults.standard else { throw XCTSkip("Requires isolated screen-test preferences") }
        let previousLanguage = defaults.object(forKey: "appLanguage")
        defer {
            if let previousLanguage { defaults.set(previousLanguage, forKey: "appLanguage") }
            else { defaults.removeObject(forKey: "appLanguage") }
        }
        let calendar = Calendar(identifier: .gregorian)
        let expiry = try XCTUnwrap(calendar.date(from: DateComponents(year: 2027, month: 12, day: 29, hour: 12)))
        func certificate(_ family: Int, expiry: Date?) -> SigningService.CertificateSummary {
            .init(der: Data([1]), holder: "Synthetic identity", subjectDN: "", issuer: "", issuerName: "Fixture",
                  serialDecimal: "1", sha1Hex: String(repeating: "a", count: 40), notAfter: expiry,
                  isEPass2003: family == 1, isIDPrime: family == 2 || family == 3,
                  isSafeNetClient: family == 4, isCryptoMateClient: family == 5,
                  usesSignaturePIN: family == 3)
        }
        for language in ["en", "ro", "ru"] {
            defaults.set(language, forKey: "appLanguage")
            let identity = IdentityCardContent(certificate: certificate(0, expiry: expiry))
            XCTAssertEqual(identity.validUntil, "29 12 2027")
            XCTAssertEqual(identity.validUntil, IdentityCardContent.documentExpiryDate("20271229"))
            for family in 1...5 {
                let token = certificate(family, expiry: expiry)
                XCTAssertEqual(token.signingExpiryDate, identity.validUntil)
                let content = USBTokenContent(slot: CardSlot(reader: "Fixture reader", generation: 1, certificate: token))
                XCTAssertEqual(content.selection?.expiryDate, "29 12 2027")
                XCTAssertEqual(content.selection?.expiry, token.pinPromptIdentity.expiry)
                XCTAssertTrue(token.signingLabel.contains("29 12 2027"))
                XCTAssertEqual(certificate(family, expiry: nil).signingExpiryDate, "—")
            }
        }
    }

    private func fixture() throws -> (AppModel, SigningService.CertificateSummary) {
        let env = ProcessInfo.processInfo.environment
        guard env["MSIGN_QA_NO_HARDWARE"] == "1",
              env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
              AppPreferencesStore.defaults !== UserDefaults.standard else {
            throw XCTSkip("Requires an isolated no-hardware screen-test suite")
        }
        guard env["MSIGN_DEMO_CARDS"] == nil else {
            throw XCTSkip("Native saved-token fixtures use the offline screen-test configuration")
        }
        let defaults = AppPreferencesStore.defaults
        for key in ["savedNativeTokenCertificates.v1", "registeredCardCertificates.v2", "savedPINCardCertificates"] {
            defaults.removeObject(forKey: key)
        }
        defaults.set(false, forKey: "demoModeEnabled")
        defaults.set(false, forKey: "bridgeEnabled")
        defaults.set("en", forKey: "appLanguage")
        defaults.set("light", forKey: "appTheme")
        defaults.set(true, forKey: "nativeTokensEnabled")
        defaults.set(false, forKey: "experimentalTokensEnabled")
        defaults.set(false, forKey: "safeNetMPassEnabled")
        let model = AppModel(service: SigningService(), monitor: MockReaderMonitor(), vault: MemoryPinVault(),
            activityStore: MemoryActivityStore(), transportFactory: { _ in XCTFail("No fixture may use a token"); throw CardError.noReader })
        let root = (0..<4).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
        let der = try Data(contentsOf: root.appendingPathComponent("spec/vectors/encryption/test-signing-only.der"))
        let certificate = SigningService.CertificateSummary(der: der, isIDPrime: true, usesSignaturePIN: true)
        XCTAssertFalse(model.demoMode)
        return (model, certificate)
    }

    #if os(macOS)
    func testMacSidebarAndInstalledClientChoices() async throws {
        let (model, certificate) = try fixture()
        model.selectSigningSource(.reader)
        let token = CardSlot(reader: "Synthetic token", generation: 1, certificate: certificate)
        let card = CardSlot(reader: "Synthetic reader", generation: 2, certificate: .init(der: certificate.der))
        model.cards = [token, card]
        model.selectedReaderName = token.reader
        for language in ["en", "ro", "ru"] {
            AppPreferencesStore.defaults.set(language, forKey: "appLanguage")
            let settings = Form {
                Section(L10n.text(.token_installed_clients_section)) { ExperimentalTokenSettings() }
            }.formStyle(.grouped)
            try await capture(SidebarCardStatus(), model: model, name: "sidebar-mixed-\(language)",
                              size: CGSize(width: 190, height: 120))
            try await capture(settings, model: model, name: "client-links-\(language)",
                              size: CGSize(width: 500, height: 405))
            XCTAssertTrue(model.nativeTokensEnabled)
            XCTAssertFalse(model.experimentalTokens || model.safeNetClientEnabled || model.safeNetMPassEnabled)
            XCTAssertEqual(model.selectedCard, token)
        }
    }

    func testMacSettingsDistinguishConnectedTokensFromIDCards() async throws {
        let (model, certificate) = try fixture()
        AppPreferencesStore.defaults.set("reader", forKey: "signingSource")
        model.selectSigningSource(.reader)
        let token = CardSlot(reader: "SafeNet eToken Fusion", generation: 1, certificate: certificate)
        let unselected = CardSlot(reader: "USB token", generation: 1, tokenCertificates: [certificate])
        let identity = CardSlot(reader: "Card reader", generation: 2,
                                certificate: .init(der: certificate.der))
        let request = ReaderRequest()
        XCTAssertTrue(request.identityCards(in: [token, unselected]).isEmpty)
        XCTAssertEqual(request.identityCards(in: [token, identity, unselected]), [identity])
        model.cards = [token]
        model.selectedReaderName = token.reader
        for language in ["en", "ro", "ru"] {
            AppPreferencesStore.defaults.set(language, forKey: "appLanguage")
            try await capture(MacSavedCardsView(), model: model, name: "mac-devices-\(language)",
                              size: CGSize(width: 560, height: 530))
            try await capture(ReaderRequestSheet(request: request), model: model, name: "mac-add-id-token-\(language)",
                              size: CGSize(width: 448, height: 400))
            XCTAssertEqual(model.selectedCard, token, "Opening settings must preserve the current signer")
        }
        AppPreferencesStore.defaults.set("en", forKey: "appLanguage")
        model.cards = [token, identity]
        try await capture(ReaderRequestSheet(request: request), model: model, name: "mac-add-id-mixed",
                          size: CGSize(width: 448, height: 360))
        XCTAssertEqual(model.selectedCard, token)
    }

    func testMPassProviderSettingsConsentAndManualPINFixtures() async throws {
        let (model, signature) = try fixture()
        let certificate = SigningService.CertificateSummary(der: signature.der, isIDPrime: true)
        let settings = Form {
            Section { SafeNetMPassSettings() }
        }.formStyle(.grouped)
        XCTAssertFalse(model.safeNetMPassEnabled || model.service.safeNetMPassEnabled)
        try await capture(settings, model: model, name: "mpass-settings-default-off", size: CGSize(width: 560, height: 440))
        model.safeNetMPassEnabled = true
        XCTAssertFalse(model.experimentalTokens || model.service.safeNetClientEnabled)
        try await capture(settings, model: model, name: "mpass-settings-opted-in", size: CGSize(width: 560, height: 440))
        model.nativeTokensEnabled = false
        XCTAssertTrue(model.safeNetMPassEnabled)
        XCTAssertFalse(model.service.safeNetMPassEnabled)
        try await capture(settings, model: model, name: "mpass-settings-native-usb-off", size: CGSize(width: 560, height: 440))
        model.nativeTokensEnabled = true
        var request = BridgeRequest(origin: "https://mpass.gov.md", operation: .signData, documentName: "MPass login",
                                    contentBytes: 64, format: "XAdES-T", pinIncluded: false, algorithm: "SHA-1", isIDPrime: true)
        request.tokenReader = "Synthetic fixture reader"
        request.tokenCertificateDER = certificate.der
        request.certificateSHA1 = certificate.sha1Hex
        request.usesIDPrimeMPassProvider = true
        let consent = ConsentRequest(request: request, holder: certificate.signingLabel, canTrust: false, hasStoredPIN: false)
        try await capture(ConsentView(consent: consent, onAnswer: { _, _ in XCTFail("Fixture never approves") }),
                          model: model, name: "mpass-provider-consent", size: CGSize(width: 440, height: 760))
        let pin = PinRequest(holder: certificate.signingLabel, attemptsLeft: nil, canRemember: true,
                             documentNames: ["MPass login"], tokenPIN: .safeNetUser, origin: request.origin,
                             usesIDPrimeMPassProvider: true, identity: certificate.pinPromptIdentity)
        XCTAssertTrue(pin.canRemember)
        XCTAssertFalse(pin.savePINSelectedByDefault)
        try await capture(PinEntryView(request: pin, onSubmit: { _, _ in XCTFail("Fixture never submits") }, onCancel: {}),
                          model: model, name: "mpass-manual-user-pin", size: CGSize(width: 440, height: 760))
        XCTAssertTrue(model.savedTokenCertificates.isEmpty)
        XCTAssertNil(model.pinRequest)
        XCTAssertNil(model.consentRequest)
        XCTAssertTrue(model.cards.isEmpty)
    }
    #endif

    func testDisconnectedTokenPINManagementAndRoleSpecificInputFixtures() async throws {
        let (model, certificate) = try fixture()
        let account = try XCTUnwrap(certificate.savedPINCredentialID)
        let publicIdentities = SavedTokenIdentityStore(defaults: AppPreferencesStore.defaults)
        XCTAssertTrue(publicIdentities.remember(.init(certificateDER: certificate.der, family: .idPrime, signaturePIN: true)))
        try model.vault.save("fixture-only", certID: account)
        XCTAssertTrue(model.cards.isEmpty)
        XCTAssertEqual(model.savedTokenCertificates, [certificate])
        XCTAssertFalse(model.savedTokenPINIsVerified(for: certificate))
        XCTAssertTrue(model.registeredCards.isEmpty)
        try await capture(USBTokenSettingsView(), model: model, name: "usb-settings-disconnected-unverified", size: pageSize)
        for native in [SigningService.CertificateSummary(der: certificate.der, isEPass2003: true),
                       SigningService.CertificateSummary(der: certificate.der, isIDPrime: true), certificate] {
            let context = try XCTUnwrap(TokenPINHelpContext(certificate: native))
            try await capture(TokenPINHelpSheet(context: context), model: model,
                              name: "pin-change-help-\(context.role)", size: pageSize)
        }
        try await capture(NavigationStack { TokenPINHelpView(showsManagementLink: false) }, model: model,
                          name: "pin-change-help-settings", size: pageSize)
        XCTAssertTrue(model.vault.hasPIN(certID: account), "Reading help must not delete a saved credential")
        XCTAssertEqual(model.savedTokenCertificates, [certificate])
        XCTAssertFalse(model.savedTokenPINIsVerified(for: certificate), "Guidance must not verify a saved PIN")
        for role in USBTokenPIN.allCases {
            let request = PinRequest(holder: "Synthetic test identity", attemptsLeft: nil, canRemember: true,
                documentNames: ["Fixture.pdf"], tokenPIN: role, identity: certificate.pinPromptIdentity)
            XCTAssertTrue(request.canRemember)
            XCTAssertFalse(request.savePINSelectedByDefault)
            try await capture(PinEntryView(request: request, onSubmit: { _, _ in XCTFail("Fixture never submits a PIN") }, onCancel: {}),
                model: model, name: "pin-input-\(role)", size: pinSize)
        }
        XCTAssertTrue(SavedCardRemoval.pin(account).apply(to: model))
        XCTAssertTrue(model.savedTokenCertificates.isEmpty)
        XCTAssertFalse(model.vault.hasPIN(certID: account))
        try await capture(USBTokenSettingsView(), model: model, name: "usb-settings-after-remove", size: pageSize)
        let card = CardSlot(reader: "Synthetic fixture reader", generation: 1, certificate: certificate)
        model.cards = [card]
        model.selectCard(card.reader)
        model.status = .ready(reader: card.reader, holder: certificate.holder, validUntil: certificate.notAfter)
        #if os(macOS)
        try await capture(SaveSigningPINSheet(card: card), model: model, name: "manual-save-signature-confirmation", size: CGSize(width: 440, height: 560))
        #else
        // Offline safety intentionally disables persistence; this mounts the actual
        // confirmation UI without opening a keyboard, Keychain or token session.
        try await capture(MobileSavePINSheet(certificate: certificate), model: model,
                          name: "manual-save-signature-confirmation", size: pageSize)
        #endif
        XCTAssertFalse(model.vault.hasPIN(certID: account))
        XCTAssertNil(model.pinRequest)
        XCTAssertNil(model.consentRequest)
    }

    private var pageSize: CGSize {
        #if os(macOS)
        CGSize(width: 560, height: 760)
        #else
        CGSize(width: 390, height: 844)
        #endif
    }
    private var pinSize: CGSize {
        #if os(macOS)
        CGSize(width: 440, height: 510)
        #else
        CGSize(width: 390, height: 844)
        #endif
    }

    private func capture(_ content: some View, model: AppModel, name: String, size: CGSize) async throws {
        // The hosted fixture models an active foreground presentation; production
        // persistence still remains disabled by the no-hardware/identity-offline gate.
        let root = content.environment(model).environment(\.colorScheme, .light)
            .environment(\.scenePhase, .active).appPreferences()
            .frame(width: size.width, height: size.height).background(Color.white)
        #if os(macOS)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.contentView = nil; window.close() }
        host.frame = CGRect(origin: .zero, size: size)
        for _ in 0..<3 { host.layoutSubtreeIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        #else
        let controller = UIHostingController(rootView: root)
        let view = try XCTUnwrap(controller.view)
        let previousKeyWindow = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first(where: \.isKeyWindow)
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        view.frame = CGRect(origin: .zero, size: size)
        defer {
            view.endEditing(true)
            window.isHidden = true
            window.rootViewController = nil
            previousKeyWindow?.makeKey()
        }
        for _ in 0..<3 { view.setNeedsLayout(); view.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(20)) }
        let format = UIGraphicsImageRendererFormat()
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let rendered = renderer.image { _ in
            XCTAssertTrue(view.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: true))
        }
        let pixels = try XCTUnwrap(rendered.cgImage)
        let bytes = try XCTUnwrap(pixels.dataProvider?.data) as Data
        let stride = pixels.bitsPerPixel / 8
        XCTAssertGreaterThanOrEqual(stride, 3)
        var visiblePixels = 0
        for row in 0..<pixels.height {
            for column in 0..<pixels.width {
                let offset = row * pixels.bytesPerRow + column * stride
                if bytes[offset] < 200 || bytes[offset + 1] < 200 || bytes[offset + 2] < 200 { visiblePixels += 1 }
            }
        }
        XCTAssertGreaterThan(visiblePixels, 100, "A blank hosted capture is not visual evidence")
        let png = try XCTUnwrap(rendered.pngData())
        #endif
        XCTAssertFalse(png.isEmpty)
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "hosted-\(name)-fixture"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
