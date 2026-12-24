#if os(macOS)
import AppKit
import MoldSignKit
import PDFKit
import SwiftUI
import XCTest

/// Host the actual SwiftUI views without activating the app or opening a visible window.
@MainActor
enum MacScreenFixture {
    static func prepare(demo: Bool) throws {
        let env = ProcessInfo.processInfo.environment
        let suite = try XCTUnwrap(env["MSIGN_DEMO_PREFERENCES_SUITE"])
        guard suite.hasPrefix("md.esemnbun.qa."), env["MSIGN_QA_NO_HARDWARE"] == "1",
              env["MSIGN_SIMULATOR_BRIDGE"] != "1", env["MSIGN_DEMO_FILES"] == nil,
              AppPreferencesStore.defaults !== UserDefaults.standard else {
            XCTFail("Screen tests require an isolated QA suite and mock hardware.")
            throw CancellationError()
        }
        guard env["MSIGN_DEMO_CARDS"] == (demo ? "2" : nil) else {
            throw XCTSkip("This scenario runs in the other Mac screen test configuration.")
        }
        _ = NSApplication.shared
        let defaults = AppPreferencesStore.defaults
        defaults.set(false, forKey: AppDiagnostics.enabledKey)
        defaults.set(false, forKey: "bridgeEnabled")
        defaults.set(false, forKey: "demoModeEnabled")
        defaults.set("reader", forKey: "signingSource")
        defaults.set(15, forKey: "identityUnlockMinutes")
    }

    @discardableResult
    static func render(_ screen: some View, model: AppModel, width: CGFloat, height: CGFloat? = nil,
                       inspect: (NSView) -> Void = { _ in }) -> NSSize {
        let host = NSHostingView(rootView: screen.environment(model).appPreferences()
            .frame(width: width, height: height))
        let size = host.fittingSize
        XCTAssertGreaterThan(size.height, 0)
        XCTAssertEqual(size.width, width, accuracy: 1)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        inspect(host)
        window.contentView = nil
        window.close()
        return size
    }
}

@MainActor
final class MacCardTests: XCTestCase {
    private func wallet() throws -> AppModel {
        try MacScreenFixture.prepare(demo: true)
        let model = AppModel(service: SigningService(), monitor: MockReaderMonitor(), vault: MemoryPinVault(),
                             documentVault: MemoryPinVault(), previewVault: MemoryPinVault(),
                             activityStore: MemoryActivityStore(), transportFactory: { _ in throw CardError.noReader })
        guard model.demoMode else { throw XCTSkip("Demo fixture required") }
        model.start()
        guard model.cards.count == 2 else {
            XCTFail("Expected two demo cards")
            throw CancellationError()
        }
        model.selectCard(model.cards[0].reader)
        return model
    }

    func testMenuAndAccountScreensKeepEachPortraitBoundToItsOwnCard() throws {
        let model = try wallet()
        let first = model.cards[0], second = model.cards[1]
        let a = try XCTUnwrap(first.certificate), b = try XCTUnwrap(second.certificate)
        let document = try XCTUnwrap(model.identityDocument(for: first))
        XCTAssertEqual(document.fullName, a.holder.uppercased())
        XCTAssertEqual(IdentityCardContent.documentBirthDate(try XCTUnwrap(document.fullBirthDate)), "15 09 1990")
        XCTAssertEqual(IdentityCardContent.documentExpiryDate(document.expiryDate), "13 05 2035")
        XCTAssertNotNil(NSImage(data: document.portrait))
        XCTAssertNil(model.identityDocument(for: second))
        XCTAssertEqual(model.savedPreviewAccounts, [a.sha1Hex])
        MacScreenFixture.render(CardScreen(), model: model, width: 720, height: 640)
        MacScreenFixture.render(CardSelector(size: .compact), model: model, width: 376)
        MacScreenFixture.render(IdentityDocumentSheet(card: first), model: model, width: 632)
        XCTAssertEqual(model.identityDocument(for: first)?.portrait, document.portrait)

        model.selectCard(second.reader)
        XCTAssertEqual(model.signingCertificate, b)
        MacScreenFixture.render(IdentityDocumentSheet(card: second), model: model, width: 632)
        XCTAssertNil(model.identityDocument(for: second), "Opening a result does not opt in to saving")
        model.saveDemoIdentity(b.sha1Hex)
        let other = try XCTUnwrap(model.identityDocument(for: second))
        XCTAssertNotEqual(document.portrait, other.portrait)
        XCTAssertEqual(document.documentNumber, "EA000001")
        XCTAssertEqual(other.documentNumber, "EA000002")
        XCTAssertEqual(document.personalNumber, "TEST-01")
        XCTAssertEqual(other.personalNumber, "TEST-02")
        XCTAssertEqual(other.fullBirthDate, "19900915")
        XCTAssertEqual(other.expiryDate, "350513")
        XCTAssertEqual(other.fullName, b.holder.uppercased())
        XCTAssertEqual(model.registeredCards.filter(\.hasPreview).count, 2)
        model.selectSigningSource(.phone)
        XCTAssertNil(model.livePhoneCard)
        model.selectSigningSource(.reader)
        XCTAssertEqual(model.selectedCard, second)
        XCTAssertEqual(model.identityDocument(for: second)?.portrait, other.portrait)
        model.selectCard(first.reader)
        XCTAssertEqual(model.identityDocument(for: first)?.portrait, document.portrait)
    }

    func testForgetCopyAndForgetCardHaveDifferentEffectsAcrossReaderRemoval() throws {
        let model = try wallet()
        let first = model.cards[0], second = model.cards[1]
        let a = try XCTUnwrap(first.certificate), b = try XCTUnwrap(second.certificate)
        model.saveDemoIdentity(b.sha1Hex)
        model.saveDemoIdentity(b.sha1Hex)
        model.saveDemoIdentity("unknown")
        XCTAssertEqual(model.registeredCards.count, 2)
        MacScreenFixture.render(MacSavedCardsView(), model: model, width: 560, height: 530)
        XCTAssertTrue(model.forgetIdentityPreview(certID: a.sha1Hex))
        XCTAssertNil(model.identityDocument(for: first))
        XCTAssertTrue(model.registeredCards.contains { $0.id == a.sha1Hex && !$0.hasPreview })
        XCTAssertEqual(model.signingCertificate, a)
        model.selectCard(second.reader)
        model.cards = [first]
        XCTAssertEqual(model.selectedCard, first)
        XCTAssertEqual(model.savedPreviewAccounts, [b.sha1Hex])
        MacScreenFixture.render(MacDemoDocumentSheet(account: b.sha1Hex), model: model, width: 632)
        model.cards = [first, second]
        XCTAssertEqual(model.selectedCard, second)
        XCTAssertTrue(model.forgetCard(certID: b.sha1Hex))
        XCTAssertEqual(model.registeredCards.map(\.id), [a.sha1Hex])
        XCTAssertEqual(model.signingCertificate, b, "Forgetting a card must not eject it")
        XCTAssertNil(model.identityDocument(for: second))
        XCTAssertTrue(model.forgetCard(certID: a.sha1Hex))
        model.cards = []
        model.selectedReaderName = nil
        model.restoreSavedCards()
        XCTAssertTrue(model.registeredCards.isEmpty)
        XCTAssertFalse(model.status.canSign)
        MacScreenFixture.render(MacSavedCardsView(), model: model, width: 560, height: 530)
        MacScreenFixture.render(CardScreen(inSettings: true), model: model, width: 520, height: 484)
    }

    func testInProgressOperationFreezesSavedCardActions() throws {
        let model = try wallet()
        let a = try XCTUnwrap(model.cards[0].certificate)
        let b = try XCTUnwrap(model.cards[1].certificate)
        let records = model.registeredCards
        model.currentStep = .readingCertificate
        XCTAssertFalse(model.canChangeSigningMethod)
        model.selectSigningSource(.phone)
        model.saveDemoIdentity(b.sha1Hex)
        XCTAssertFalse(model.forgetCard(certID: a.sha1Hex))
        XCTAssertFalse(model.forgetIdentityPreview(certID: a.sha1Hex))
        XCTAssertFalse(model.deleteSavedPIN(certID: a.sha1Hex))
        XCTAssertEqual(model.signingSource, .reader)
        XCTAssertEqual(model.registeredCards, records)
        model.currentStep = nil
        XCTAssertTrue(model.canChangeSigningMethod)
        model.saveDemoIdentity(b.sha1Hex)
        XCTAssertTrue(model.registeredCards.allSatisfy(\.hasPreview))
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        XCTAssertTrue(model.savedAccessAccounts.isEmpty)
    }

    func testCardFaceActionDistinguishesReadingUnlockingAndViewing() throws {
        let model = try wallet()
        for visible in [false, true] {
            for copy in [false, true] {
                for access in [false, true] {
                    let expected: CardDetailsAction = visible ? .view : copy ? .unlock : access ? .readWithAccess : .setup
                    let action = CardDetailsAction(visible: visible, savedCopy: copy, savedAccess: access)
                    XCTAssertEqual(action, expected)
                    XCTAssertEqual(action.requiresAuthentication, !visible && (copy || access))
                    XCTAssertFalse(L10n.text(action.hint).isEmpty)
                    if action.requiresAuthentication {
                        XCTAssertEqual(action.symbol(touchID: true), "touchid")
                        XCTAssertEqual(action.symbol(touchID: false), "lock.fill")
                    }
                }
            }
        }
        let certificate = try XCTUnwrap(model.certificate)
        MacScreenFixture.render(VStack { MacCertificateFields(cert: certificate) }
            .labeledContentStyle(CardScreen.CertificateRow()), model: model, width: 425)
        XCTAssertEqual(CardSelector.Size.compact.faceWidth(available: 376, multiple: true), 288)
        XCTAssertEqual(CardSelector.Size.large.faceWidth(available: 640, multiple: true), 400)
    }

    func testPairingExplainsBluetoothBeforeShowingTheCode() throws {
        let model = try wallet()
        let cases: [(PhoneSignerComputer.Connection, L10n.Key, L10n.Key, String?)] = [
            (.bluetoothOff, .phone_bluetooth_off, .phone_bluetooth_off_hint,
             "x-apple.systempreferences:com.apple.BluetoothSettings"),
            (.bluetoothDenied, .phone_bluetooth_denied, .phone_bluetooth_denied_hint,
             "x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth"),
            (.unsupported, .phone_bluetooth_unsupported, .phone_bluetooth_off_hint, nil)
        ]
        for (state, title, hint, destination) in cases {
            let issue = try XCTUnwrap(PhoneBluetoothIssue(state))
            XCTAssertEqual(issue.title, title)
            XCTAssertEqual(issue.hint, hint)
            XCTAssertEqual(issue.settings?.absoluteString, destination)
            MacScreenFixture.render(VStack { PhonePairingUnavailable(issue: issue) }, model: model, width: 480)
        }
        XCTAssertNil(PhoneBluetoothIssue(.searching))
        XCTAssertNil(PhoneBluetoothIssue(.connected))
        XCTAssertNil(PhoneBluetoothIssue(.off))
    }

    func testMCPSettingsAndRequestsStayDisabledInDemo() async throws {
        let model = try wallet()
        let service = MacMCPService.shared
        service.start(model: model)
        defer { service.stop() }
        MacScreenFixture.render(MacMCPSettingsRow(), model: model, width: 520)
        XCTAssertThrowsError(try service.chooseFolder(FileManager.default.temporaryDirectory))
        XCTAssertThrowsError(try service.createClient(name: "Test"))
        service.setEnabled(true)
        XCTAssertEqual(service.status, .off)
        XCTAssertFalse(service.enabled)
        do {
            _ = try await model.signAgentPDF(Data(), name: "Fixture.pdf", approve: { _ in
                XCTFail("Demo mode should decline before review")
                return .rejected
            }, stillAuthorized: { true }, trackPIN: { _ in XCTFail() }, willSign: { XCTFail() })
            XCTFail("Demo mode accepted an agent request")
        } catch AppModel.AgentSigningError.busy {}
        XCTAssertNil(model.pinRequest)
    }

    func testMCPReviewHandlesMixedPageSizesAndRejectsKeyboardApproval() throws {
        let model = try wallet()
        let holder = try XCTUnwrap(model.certificate?.holder)
        let pdf = PDFDocument()
        for size in [CGSize(width: 600, height: 800), CGSize(width: 800, height: 600)] {
            let page = PDFPage()
            page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
            pdf.insert(page, at: pdf.pageCount)
        }
        let bytes = try XCTUnwrap(pdf.dataRepresentation())
        for stamped in [false, true] {
            let review = MacMCPReview(document: pdf, filename: "Example.pdf", client: "Example", holder: holder,
                                      documentHash: bytes.sha256().hexString, certificateHash: String(repeating: "a", count: 64),
                                      phone: stamped ? "Test phone" : nil,
                                      stampedPDF: stamped ? (bytes, PDFStampPlacement(allPages: true)) : nil)
            defer { review.close() }
            let view = try XCTUnwrap(review.contentView)
            view.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(review.minSize.width, stamped ? 860 : 560)
            for code: UInt16 in [36, 76, 53] {
                let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: 0, windowNumber: review.windowNumber, context: nil, characters: "",
                    charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
                XCTAssertTrue(review.performKeyEquivalent(with: event))
            }
            XCTAssertFalse(review.windowShouldClose(review))
            XCTAssertFalse(review.isVisible)
            XCTAssertNil(model.pinRequest)
        }
    }
}
#endif
