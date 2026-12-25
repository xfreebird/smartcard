@testable import MoldSignKit
import PDFKit
import SwiftUI
import XCTest

/// Exercise the same view trees used by the Apple apps with a local, two-card wallet.
final class SharedScreenTests: XCTestCase {
    private func token(_ kind: USBTokenPIN) -> SigningService.CertificateSummary {
        #if os(macOS)
        let client = kind == .safeNetClient
        #else
        let client = false
        #endif
        #if os(macOS) && !APP_STORE
        let cryptoMate = kind == .cryptoMateClient
        #else
        let cryptoMate = false
        #endif
        return SigningService.CertificateSummary(der: Data(), holder: "Fixture", subjectDN: "CN=Fixture",
                                          issuer: "CN=Test", issuerName: "Test", serialDecimal: "1",
                                          sha1Hex: String(repeating: "a", count: 40), notAfter: nil,
                                          isEPass2003: kind == .ePass2003,
                                          isIDPrime: kind == .safeNetUser || kind == .safeNetSignature,
                                          isSafeNetClient: client, isCryptoMateClient: cryptoMate,
                                          usesSignaturePIN: kind == .safeNetSignature)
    }

    #if os(iOS) || APP_STORE
    @MainActor func testCryptoMateIsRecognizedWithoutACredentialOrPINPrompt() async {
        let unsupported = AppModel.describe(UnsupportedTokenError(family: .cryptoMate64))
        XCTAssertEqual(unsupported.messageText, .formatted(.token_recognized_unsupported, "ACS CryptoMate64"))
        let certificate = SigningService.CertificateSummary(der: ChainCerts.mdQSign, isCryptoMateClient: true)
        XCTAssertNil(certificate.tokenPIN)
        var slot = CardSlot(reader: "Fixture", generation: 1)
        XCTAssertThrowsError(try slot.setCertificates([certificate]))
        let coordinator = BridgeAuthorizationCoordinator()
        var incoming = BridgeRequest(origin: nil, operation: .signPDF, documentName: "fixture.pdf",
                                     format: "PAdES-T", pinIncluded: false, isCryptoMateClient: true)
        incoming.tokenReader = slot.reader
        incoming.tokenCertificateDER = certificate.der
        incoming.certificateSHA1 = certificate.sha1Hex
        let decision = await coordinator.authorize(incoming, target: certificate, vault: MemoryPinVault(), present: {
            XCTFail("No ACS consent should be requested on this build")
            coordinator.answer(approved: false, trust: false)
        }, obtainPIN: { _, _ in XCTFail("Unexpected ACS PIN prompt"); return nil })
        guard case .deny = decision else { return XCTFail("Unsupported ACS request was allowed") }
    }
    #endif

    @MainActor func testTokenBrowserRequestAlwaysNeedsFreshConsentAndNativePIN() async throws {
        for kind in USBTokenPIN.allCases {
            try await checkTokenConsent(token(kind))
        }
    }

    @MainActor private func checkTokenConsent(_ target: SigningService.CertificateSummary) async throws {
        let coordinator = BridgeAuthorizationCoordinator()
        let vault = MemoryPinVault()
        try vault.save("1234", certID: target.sha1Hex)
        let page = BridgeRequest(origin: "https://example.invalid", operation: .signPDF,
                                 documentName: "sample.pdf", format: "PAdES-T", pinIncluded: true)
        var tagged = page
        tagged.isEPass2003 = target.isEPass2003
        tagged.isIDPrime = target.isIDPrime
        tagged.isSafeNetClient = target.isSafeNetClient
        tagged.isCryptoMateClient = target.isCryptoMateClient
        tagged.usesSignaturePIN = target.usesSignaturePIN
        tagged.requiresNativePIN = true
        tagged.certificateSHA1 = target.sha1Hex
        tagged.tokenReader = "Synthetic USB"
        tagged.tokenCertificateDER = target.der

        var approvals = 0, prompts = 0
        func authorize(_ request: BridgeRequest) async {
            let result = await coordinator.authorize(request, target: request.isUSBToken ? target : nil,
                                                     vault: vault, present: {
                approvals += 1
                XCTAssertEqual(coordinator.request?.hasStoredPIN, false)
                coordinator.answer(approved: true, trust: true)
            }, obtainPIN: { id, _ in
                prompts += 1
                XCTAssertEqual(id, target.sha1Hex)
                return "012345"
            })
            guard case .allow(let pin, let selected) = result else { return XCTFail("Expected approval") }
            if request.isUSBToken {
                XCTAssertEqual(pin, "012345")
                XCTAssertEqual(selected, target.sha1Hex)
            }
        }
        await authorize(page)
        await authorize(page)
        XCTAssertEqual(approvals, 1)
        await authorize(tagged)
        await authorize(tagged)
        XCTAssertEqual(approvals, 3)
        XCTAssertEqual(prompts, 2)
        coordinator.resetTrust()
        await authorize(tagged)
        await authorize(page)
        XCTAssertEqual(approvals, 5, "Approving a token request must not grant trust to the website")
    }

    @MainActor func testUntaggedBrowserRequestCannotBorrowTokenOrWebsitePIN() async {
        let coordinator = BridgeAuthorizationCoordinator()
        for suppliedPIN in [false, true] {
            let request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "sample.pdf",
                                        format: "PAdES-T", pinIncluded: suppliedPIN)
            let decision = await coordinator.authorize(request, target: token(.ePass2003), vault: MemoryPinVault(), present: {
                XCTFail("An unbound request cannot ask for token consent")
                coordinator.answer(approved: false, trust: false)
            }, obtainPIN: { _, _ in
                XCTFail("An unbound request cannot ask for a PIN")
                return nil
            })
            guard case .deny = decision else { return XCTFail("Expected a stale request to be denied") }
        }
    }

    @MainActor func testSafeNetConsentRejectsChangesOfFamilyOrPINReferenceBeforePrompting() async {
        let coordinator = BridgeAuthorizationCoordinator()
        let target = token(.safeNetSignature)
        for wrong in [USBTokenPIN.safeNetUser, .ePass2003] {
            var request = BridgeRequest(origin: nil, operation: .signPDF, documentName: "sample.pdf",
                                        format: "PAdES-T", pinIncluded: true)
            request.requiresNativePIN = true
            request.isIDPrime = wrong == .safeNetUser
            request.isEPass2003 = wrong == .ePass2003
            request.tokenReader = "Synthetic USB"
            request.certificateSHA1 = target.sha1Hex
            request.tokenCertificateDER = target.der
            let decision = await coordinator.authorize(request, target: target, vault: MemoryPinVault(), present: {
                XCTFail("A changed token binding must fail before consent")
                coordinator.answer(approved: false, trust: false)
            }, obtainPIN: { _, _ in XCTFail("Unexpected PIN prompt"); return nil })
            guard case .deny = decision else { return XCTFail("Changed binding was allowed") }
        }
    }

    @MainActor func testSafeNetUsesOnlyManualASCIIDigitsAndDistinguishesSignaturePIN() async throws {
        let coordinator = PINCoordinator()
        let vault = MemoryPinVault()
        try vault.save("1234", certID: "fixture")
        for kind in [USBTokenPIN.safeNetUser, .safeNetSignature] {
            let entry = await coordinator.obtain(certID: "fixture", holder: "Test", allowRemember: true,
                                                 tokenPIN: kind, vault: vault, attemptsLeft: 2) {
                defer { coordinator.cancelPIN() }
                guard let request = coordinator.request else { return XCTFail("Missing token PIN request") }
                XCTAssertEqual(request.tokenPIN, kind)
                XCTAssertEqual(kind.hint, kind == .safeNetUser ? .token_safenet_pin_hint : .token_safenet_signature_pin_hint)
                XCTAssertFalse(request.canRemember)
                XCTAssertTrue(request.accepts("0000"))
                XCTAssertTrue(request.accepts(String(repeating: "0", count: 16)))
                for invalid in ["123", "１２３４", "12a4", "0123 ", "1234\n", String(repeating: "1", count: 17)] {
                    coordinator.submitPIN(invalid, remember: true)
                    XCTAssertEqual(coordinator.request?.id, request.id)
                }
                coordinator.submitPIN("001234", remember: true)
            }
            XCTAssertEqual(entry?.pin, "001234")
            XCTAssertEqual(entry?.remember, false)
        }
    }

    @MainActor func testEPassPINRequiresManualUnmodifiedInputAndNeverOffersToRemember() async throws {
        let coordinator = PINCoordinator()
        let vault = MemoryPinVault()
        try vault.save("1234", certID: "fixture")
        let entry = await coordinator.obtain(certID: "fixture", holder: "Test", allowRemember: true,
                                             tokenPIN: .ePass2003, vault: vault, attemptsLeft: 2) {
            defer { coordinator.cancelPIN() }
            guard let request = coordinator.request else { return XCTFail("Missing token PIN request") }
            XCTAssertEqual(request.tokenPIN, .ePass2003)
            XCTAssertFalse(request.canRemember)
            XCTAssertEqual(request.attemptsLeft, 2)
            XCTAssertTrue(request.accepts("aB 9"))
            XCTAssertTrue(request.accepts(String(repeating: "!", count: 16)))
            for invalid in ["abc", "é1234", "1234\n", String(repeating: "a", count: 17)] {
                coordinator.submitPIN(invalid, remember: true)
                XCTAssertEqual(coordinator.request?.id, request.id)
            }
            coordinator.submitPIN(" A-9! ", remember: true)
        }
        XCTAssertEqual(entry?.pin, " A-9! ")
        XCTAssertEqual(entry?.remember, false)
        XCTAssertNil(coordinator.request)
        let stored = await coordinator.obtain(certID: "fixture", holder: "Test", allowRemember: true,
                                              vault: vault, attemptsLeft: nil) { XCTFail("Expected eID PIN reuse") }
        XCTAssertEqual(stored?.pin, "1234")
    }

    @MainActor private func wallet() throws -> AppModel {
        let env = ProcessInfo.processInfo.environment
        guard env["MSIGN_QA_NO_HARDWARE"] == "1", env["MSIGN_DEMO_CARDS"] == "2",
              env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true else {
            throw XCTSkip("Requires the isolated two-card screen test environment.")
        }
        guard AppPreferencesStore.defaults !== UserDefaults.standard else {
            XCTFail("Refusing to run screen tests with the standard preferences store")
            throw CancellationError()
        }
        #if os(macOS)
        _ = NSApplication.shared
        #endif
        let model = AppModel(service: SigningService(), monitor: MockReaderMonitor(), vault: MemoryPinVault(),
                             documentVault: MemoryPinVault(), previewVault: MemoryPinVault(),
                             transportFactory: { _ in
                                 XCTFail("A demo screen attempted to access a reader")
                                 throw CardError.noReader
                             })
        guard model.demoMode else { throw XCTSkip("Requires a DEBUG demo build") }
        model.start()
        XCTAssertEqual(model.cards.count, 2)
        #if os(iOS)
        model.selectSigningMethod(.reader)
        #else
        model.selectSigningSource(.reader)
        #endif
        return model
    }

    /// Keep the view mounted across model changes and async PDF/artwork loading.
    @MainActor private func host<Content: View>(
        _ content: Content, model: AppModel, size: CGSize, exercise: () async throws -> Void = {}
    ) async throws {
        let root = content.environment(model).appPreferences()
        let bounds = CGRect(origin: .zero, size: size)
        #if os(macOS)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: root)
        view.sizingOptions = []
        window.contentView = view
        defer {
            window.contentView = nil
            window.close()
        }
        @MainActor func layout() { view.layoutSubtreeIfNeeded() }
        #else
        let controller = UIHostingController(rootView: root)
        let view = try XCTUnwrap(controller.view)
        view.frame = bounds
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        defer {
            controller.beginAppearanceTransition(false, animated: false)
            controller.endAppearanceTransition()
        }
        @MainActor func layout() { view.layoutIfNeeded() }
        #endif
        layout()
        try await exercise()
        layout()
        XCTAssertEqual(view.bounds.size, size)
    }

    @MainActor func testTokenPromptAndReaderCardStaySeparateFromSavedIdentities() async throws {
        let model = try wallet()
        for kind in USBTokenPIN.allCases {
            try await checkReaderToken(kind, model: model)
        }
    }

    @MainActor private func checkReaderToken(_ kind: USBTokenPIN, model: AppModel) async throws {
        let token = self.token(kind)
        let request = PinRequest(holder: "Fixture", attemptsLeft: nil, canRemember: true, tokenPIN: kind)
        try await host(PinEntryView(request: request, onSubmit: { _, _ in XCTFail() }, onCancel: {}),
                       model: model, size: CGSize(width: 390, height: 600))
        let slot = CardSlot(reader: "Fixture USB", generation: 1, certificate: token)
        model.cards = [slot]
        model.selectCard(slot.reader)
        XCTAssertFalse(model.hasStoredPIN)
        #if os(iOS)
        XCTAssertFalse(model.canSaveMobilePIN(for: token))
        XCTAssertEqual(model.computerSigner.certificate(), token.der)
        XCTAssertFalse(model.computerSigner.canSharePreview())
        model.useReaderCardWithNFC()
        XCTAssertEqual(model.signingMethod, .reader)
        XCTAssertFalse(model.knownSigningCertificates.contains(token))
        #else
        XCTAssertFalse(model.canSaveSigningPIN(for: slot))
        #endif
        try await host(CardScreen(detailsOnly: true), model: model, size: CGSize(width: 540, height: 620))
    }

    @MainActor func testReaderChoiceAndDocumentExpiryOnCardFace() async throws {
        let model = try wallet()
        let first = try XCTUnwrap(model.cards.first)
        let second = try XCTUnwrap(model.cards.last)
        XCTAssertNotEqual(first.reader, second.reader)
        XCTAssertEqual([first.certificate?.holder, second.certificate?.holder], ["Popescu Ion", "Rusu Ana"])
        XCTAssertEqual(first.certificate?.issuerName, "DEMO ONLY")
        XCTAssertNotEqual(first.certificate?.sha1Hex.suffix(8), second.certificate?.sha1Hex.suffix(8))
        model.selectCard(first.reader)
        #if os(macOS)
        let screen = CardScreen(inSettings: true)
        #else
        let screen = NavigationStack { CardScreen() }
        #endif
        try await host(screen, model: model, size: CGSize(width: 560, height: 720)) {
            XCTAssertEqual(model.selectedCard, first)
            model.selectCard(second.reader)
            await Task.yield()
            XCTAssertEqual(model.selectedCard, second)
            XCTAssertEqual(model.signingCertificate?.sha1Hex, second.certificate?.sha1Hex)
            XCTAssertTrue(model.status.canSign)
        }

        let certificate = IdentityCardContent(card: second)
        let document = IdentityCardContent(card: second, documentExpiry: "351213")
        XCTAssertNotEqual(certificate.labels.validUntil, document.labels.validUntil)
        XCTAssertEqual(document.validUntil, "13 12 2035")
        XCTAssertTrue(document.accessibilityLabel.contains("13 12 2035"))
        let width: CGFloat = 320
        let face = IDCardFace(card: document, disclosureWidth: 72, inUse: true)
        let image = try XCTUnwrap(ImageRenderer(content: face.frame(width: width)).cgImage)
        XCTAssertEqual(CGFloat(image.width), width, accuracy: 1)
        XCTAssertEqual(CGFloat(image.height), width / IDCardFace.ratio, accuracy: 1)
        let wrapped = IDCardFace(card: document, busy: true, wrappingWidth: width)
        let larger = try XCTUnwrap(ImageRenderer(content: wrapped.dynamicTypeSize(.accessibility1)).cgImage)
        XCTAssertGreaterThanOrEqual(larger.height, image.height - 1)
    }

    @MainActor func testSettingsStampDefaultsStaySeparateFromWebsiteReason() async throws {
        let model = try wallet()
        let previous = (StampPreferences.reason, StampPreferences.emblem, StampPreferences.showsAppName)
        defer {
            StampPreferences.reason = previous.0
            StampPreferences.emblem = previous.1
            StampPreferences.showsAppName = previous.2
        }
        #if os(macOS)
        let selection = SettingsSelection.shared
        let original = selection.tab
        defer { selection.tab = original }
        selection.tab = .general
        try await host(SettingsView(), model: model, size: CGSize(width: 560, height: 530)) {
            selection.tab = .stamp
            await Task.yield()
        }
        #else
        try await host(NavigationStack { MobileSettingsView() }, model: model, size: CGSize(width: 375, height: 812))
        #endif
        try await host(Form { StampSettings() }, model: model, size: CGSize(width: 500, height: 620)) {
            StampPreferences.remember(PDFStampPlacement(reason: .custom("Internal approval"), emblem: .none,
                                                       showsAppName: false))
            await Task.yield()
            var local = PDFStampPlacement()
            StampPreferences.apply(to: &local)
            XCTAssertEqual(local.reason, .custom("Internal approval"))
            let remote = StampPreferences.requestStamp
            XCTAssertNil(remote.reason)
            XCTAssertEqual(remote.emblem, PDFStampEmblem.none)
            XCTAssertFalse(remote.showsAppName)
        }
    }

    @MainActor private func pages(_ sizes: [CGSize]) throws -> Data {
        let pdf = PDFDocument()
        for size in sizes {
            let page = PDFPage()
            page.setBounds(CGRect(origin: .zero, size: size), for: .mediaBox)
            pdf.insert(page, at: pdf.pageCount)
        }
        return try XCTUnwrap(pdf.dataRepresentation())
    }

    @MainActor func testDemoVerificationReplacesInputAndNeverRecordsAVerdict() async throws {
        let model = try wallet()
        let external = FileManager.default.temporaryDirectory.appendingPathComponent("private.pdf")
        await model.verify(external)
        XCTAssertEqual(model.verifyFile?.lastPathComponent, "contract.pdf")
        XCTAssertEqual(model.verifiedDocuments.count, 1)
        XCTAssertTrue(try XCTUnwrap(model.verifyReports).isEmpty)
        XCTAssertEqual(model.activity.first?.title, "contract.pdf")
        XCTAssertEqual(model.activity.first?.subtitle, L10n.text(.demo_verify_success))
        XCTAssertNil(model.activity.first?.fileURL)
        XCTAssertTrue(model.savedDocuments.isEmpty)
        model.clearVerification()
        XCTAssertTrue(model.verifiedDocuments.isEmpty)
        XCTAssertNil(model.verifyFile)
    }

    @MainActor func testSignQueueAndMixedOrientationStampEditor() async throws {
        let model = try wallet()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let mixed = folder.appendingPathComponent("Mixed.pdf")
        let single = folder.appendingPathComponent("Single.pdf")
        let portrait = CGSize(width: 600, height: 840)
        let data = try pages([portrait, CGSize(width: 840, height: 600)])
        try data.write(to: mixed)
        try pages([portrait]).write(to: single)
        let sizes = try XCTUnwrap(PDFStampDocument.pageSizes(data))
        XCTAssertEqual(sizes.count, 2)
        let holder = try XCTUnwrap(model.certificate?.holder)
        #if os(macOS)
        let compact = CGSize(width: 820, height: 620)
        #else
        let compact = CGSize(width: 375, height: 812)
        #endif
        try await host(SignScreen(), model: model, size: compact) {
            XCTAssertTrue(model.signItems.isEmpty)
            model.addFiles([mixed, single])
            XCTAssertTrue(model.signItems.isEmpty)
            XCTAssertEqual(model.lastError?.message, L10n.text(.demo_fixture_only))
            model.addDemoInputs()
            await Task.yield()
            model.addDemoInputs()
            XCTAssertEqual(model.signItems.map { $0.url.lastPathComponent }, ["contract.pdf", "note.txt"])
            // Only the test harness can inject these synthetic, mixed-layout PDFs into the editor.
            model.signItems = [mixed, single].map(SignItem.init)
            XCTAssertEqual(model.signItems.map(\.url), [mixed, single])
        }
        var editing = StampEditing(PDFStampPlacement(page: 1, otherPages: [0]))
        editing.placement.preservesArtworkAspectRatio = true
        editing.setSamePlace(false, pageInView: 1)
        let moved = editing.place(on: 1).moved(toX: 0.35, y: 0.85)
        editing.set(moved, on: 1)
        XCTAssertNotEqual(editing.place(on: 0), moved)
        let stamp = editing.saved(listed: [0, 1]).bound(to: data)
        let bitmap = try XCTUnwrap(StampPreview.bitmap(stamp, holder: holder)?.image)
        for (index, size) in sizes.enumerated() {
            let box = stamp.place(on: index, displayedSize: size)
            XCTAssertEqual(box.width * size.width / (box.height * size.height),
                           Double(bitmap.width) / Double(bitmap.height), accuracy: 0.001)
            XCTAssertLessThanOrEqual(box.y + box.height, 1.000001)
        }
        let editor = PDFStampEditor(url: mixed, initial: stamp, holder: holder,
                                   save: { _ in XCTFail("Opening the editor must not apply a stamp") },
                                   onBatch: { _ in XCTFail("No batch action was requested") })
        try await host(editor, model: model, size: compact) {
            await Task.yield()
            XCTAssertTrue(model.signItems.allSatisfy { $0.stamp == nil })
        }
        let source = try XCTUnwrap(model.signItems.first)
        model.signItems.stampEveryPDF(stamp, placedOn: source.id)
        try await host(SignScreen(), model: model, size: CGSize(width: 1024, height: 720)) {
            XCTAssertEqual(model.signItems.first?.stamp, stamp)
            let other = try XCTUnwrap(model.signItems.last?.stamp)
            XCTAssertNil(other.documentSHA256)
            XCTAssertEqual(other.stampedPages(pageCount: 1), [0])
            model.remove(source)
            await Task.yield()
            XCTAssertEqual(model.signItems.map(\.url), [single])
        }
        XCTAssertEqual(try Data(contentsOf: mixed), data)
    }

    #if os(macOS)
    @MainActor func testReviewRequiresRenderedArtworkAndPreservesSuggestedPages() async throws {
        let model = try wallet()
        let data = try pages([CGSize(width: 600, height: 840), CGSize(width: 840, height: 600)])
        let suggestion = PDFStampPlacement(page: 1, otherPages: [0], emblem: .none)
        var approved: PDFStampPlacement?
        var readiness: [Bool] = []
        let editor = PDFStampEditor(reviewData: data, filename: "Review.pdf", initial: suggestion,
                                    holder: try XCTUnwrap(model.certificate?.holder)) { ready, stamp in
            readiness.append(ready)
            if ready { approved = stamp } else { XCTAssertNil(stamp) }
        }
        try await host(editor, model: model, size: CGSize(width: 900, height: 680)) {
            let deadline = ContinuousClock.now + .seconds(5)
            while approved == nil, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertEqual(readiness.first, false)
            let result = try XCTUnwrap(approved)
            XCTAssertEqual(result.stampedPages(pageCount: 2), [1, 0])
            XCTAssertEqual(result.documentSHA256, suggestion.bound(to: data).documentSHA256)
            XCTAssertEqual(result.emblem, PDFStampEmblem.none)
            XCTAssertTrue(result.preservesArtworkAspectRatio)
        }
    }
    #endif
}
