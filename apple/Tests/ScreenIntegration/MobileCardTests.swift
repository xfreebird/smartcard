#if os(iOS) && DEBUG && targetEnvironment(simulator)
import UIKit
import SwiftUI
import MoldSignKit
import XCTest

/// The simulator runs the real app model and SwiftUI hierarchies, with the scheme's
/// fictional readers, memory-only credentials and a private document directory.
final class MobileCardTests: XCTestCase {
    @MainActor
    private func makeModel(files: DemoServices? = nil) throws -> AppModel {
        let env = ProcessInfo.processInfo.environment
        guard env["MSIGN_DEMO_CARDS"] == "2", env["MSIGN_QA_NO_HARDWARE"] == "1",
              env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
              AppPreferencesStore.defaults !== UserDefaults.standard,
              env["MSIGN_SIMULATOR_BRIDGE"] != "1", env["MSIGN_DEMO_FILES"] == nil else {
            throw XCTSkip("Requires the isolated two-card screen test scheme")
        }
        let model = AppModel(service: SigningService(), monitor: MockReaderMonitor(), vault: MemoryPinVault(),
                             activityStore: MemoryActivityStore(), demoServices: files)
        XCTAssertTrue(model.demoMode)
        XCTAssertTrue(model.identityOffline)
        model.start()
        XCTAssertEqual(model.cards.count, 2)
        XCTAssertEqual(model.knownSigningCertificates.count, 2)
        return model
    }

    /// Render offscreen. Appearance transitions activate SwiftUI's onAppear handlers
    /// without installing a key window or interacting with the simulator's UI.
    @MainActor @discardableResult
    private func render<Content: View>(_ content: Content, model: AppModel, preview: MobileIdentityPreview,
                                       width: CGFloat = 375, large: Bool = false) throws -> CGSize {
        let size = CGSize(width: width, height: 812)
        let controller = UIHostingController(rootView: content
            .environment(model)
            .environment(preview)
            .environment(\.horizontalSizeClass, width < 600 ? .compact : .regular)
            .environment(\.dynamicTypeSize, large ? .accessibility1 : .large)
            .environment(\.colorScheme, .light))
        let view = try XCTUnwrap(controller.view)
        view.frame = CGRect(origin: .zero, size: size)
        controller.beginAppearanceTransition(true, animated: false)
        controller.endAppearanceTransition()
        defer {
            controller.beginAppearanceTransition(false, animated: false)
            controller.endAppearanceTransition()
        }
        view.setNeedsLayout()
        view.layoutIfNeeded()
        let layout = controller.sizeThatFits(in: size)
        XCTAssertGreaterThan(layout.width, 0)
        XCTAssertGreaterThan(layout.height, 0)
        XCTAssertEqual(view.bounds.size, size)
        return layout
    }

    @MainActor
    func testSavedCardChoiceIsSharedByReaderNFCAndComputerSigning() throws {
        let model = try makeModel()
        let preview = MobileIdentityPreview()
        let first = try XCTUnwrap(model.cards.first?.certificate)
        let second = try XCTUnwrap(model.cards.last?.certificate)
        XCTAssertNotEqual(first.sha1Hex, second.sha1Hex)
        XCTAssertTrue(model.isDefaultSigningCard(first))
        XCTAssertEqual(model.signingMethod, .nfc)
        XCTAssertEqual(model.nfcCertificate, first)
        let original = try render(SigningCardChoice(compact: true, inlineReaderCards: true), model: model, preview: preview)
        model.selectNFCCard(second.sha1Hex)
        XCTAssertEqual(model.defaultSigningCertificate, second)
        XCTAssertEqual(model.computerSigner.certificate(), second.der)
        XCTAssertEqual(model.signingCertificate, second)
        model.selectSigningMethod(.reader)
        XCTAssertEqual(model.selectedCard, model.cards.last)
        XCTAssertEqual(model.signingCertificate, second)
        let reader = try render(SigningCardChoice(compact: true, inlineReaderCards: true), model: model, preview: preview)
        XCTAssertGreaterThan(reader.height, original.height, "The reader must reserve space for its inline card carousel")

        model.selectCard(try XCTUnwrap(model.cards.first?.reader))
        XCTAssertEqual(model.defaultSigningCertificate, first)
        model.useReaderCardWithNFC()
        XCTAssertEqual(model.signingMethod, .nfc)
        XCTAssertEqual(model.signingCertificate, first)
        model.useAnotherNFCCard()
        XCTAssertTrue(model.usingAnotherNFCCard)
        XCTAssertNil(model.signingCertificate)
        XCTAssertNil(model.computerSigner.certificate())
        XCTAssertEqual(model.defaultSigningCertificate, first)
        model.selectNFCCard("unknown")
        XCTAssertNil(model.signingCertificate)
        model.selectNFCCard(second.sha1Hex)
        XCTAssertFalse(model.usingAnotherNFCCard)
        XCTAssertEqual(model.nfcCertificate, second)
        XCTAssertNil(preview.copy)
        XCTAssertFalse(preview.unlocking)
        XCTAssertNil(model.pinRequest)
    }

    @MainActor
    func testAnActiveSignatureFreezesSelectionAndDeletion() throws {
        let model = try makeModel()
        let first = try XCTUnwrap(model.cards.first)
        let second = try XCTUnwrap(model.cards.last)
        let card = try XCTUnwrap(second.certificate)
        model.selectSigningMethod(.reader)
        model.currentStep = .signing
        XCTAssertFalse(model.canChangeSigningMethod)
        model.selectSigningMethod(.nfc)
        model.selectCard(second.reader)
        XCTAssertFalse(model.setDefaultSigningCard(card))
        XCTAssertFalse(SavedCardRemoval.card(card.sha1Hex).apply(to: model))
        XCTAssertEqual(model.signingMethod, .reader)
        XCTAssertEqual(model.selectedCard, first)
        XCTAssertEqual(model.registeredCards.count, 2)
        model.currentStep = nil
        XCTAssertTrue(model.setDefaultSigningCard(card))
        XCTAssertEqual(model.selectedCard, second)
        XCTAssertFalse(model.setDefaultSigningCard(MobileIdentitySample.readerCertificate()))
        XCTAssertEqual(model.defaultSigningCertificate, card)
    }

    @MainActor
    func testRemovingDefaultCardKeepsOtherCredentialsAndSignedDocuments() async throws {
        let services = DemoServices()
        defer { try? FileManager.default.removeItem(at: services.files.directory) }
        let model = try makeModel(files: services)
        let preview = MobileIdentityPreview()
        let first = try XCTUnwrap(model.cards.first?.certificate)
        let second = try XCTUnwrap(model.cards.last?.certificate)
        XCTAssertTrue(model.vault is MemoryPinVault)
        try model.vault.save("fictional", certID: first.sha1Hex)
        try model.vault.save("fictional", certID: second.sha1Hex)
        XCTAssertTrue(model.registeredCards.allSatisfy(\.hasPIN))
        XCTAssertTrue(SavedCardRemoval.pin(first.sha1Hex).apply(to: model))
        XCTAssertFalse(model.hasStoredPIN(certID: first.sha1Hex))
        XCTAssertEqual(model.registeredCards.count, 2)
        XCTAssertTrue(model.isDefaultSigningCard(first))
        try model.vault.save("fictional", certID: first.sha1Hex)
        XCTAssertTrue(model.setDefaultSigningCard(second))
        try render(MobileSettingsSheet(destination: .pins), model: model, preview: preview)

        let input = try XCTUnwrap(services.files.inputs().first)
        model.addFiles([input])
        XCTAssertTrue(model.canSignDocuments)
        await model.signAll()
        let output = try XCTUnwrap(model.lastSigned.first)
        let bytes = try Data(contentsOf: output)
        XCTAssertFalse(bytes.isEmpty)
        XCTAssertTrue(model.savedDocuments.contains { $0.fileURL == output && $0.isSignedDocument })
        XCTAssertNil(preview.copy)
        XCTAssertNil(model.pinRequest)
        XCTAssertTrue(SavedCardRemoval.card(second.sha1Hex).apply(to: model))
        XCTAssertFalse(model.hasStoredPIN(certID: second.sha1Hex))
        XCTAssertTrue(model.hasStoredPIN(certID: first.sha1Hex))
        XCTAssertEqual(model.registeredCards.map(\.id), [first.sha1Hex])
        XCTAssertEqual(model.defaultSigningCertificate, first)
        XCTAssertEqual(model.nfcCertificate, first)
        XCTAssertTrue(SavedCardRemoval.card(first.sha1Hex).apply(to: model))
        XCTAssertNil(model.defaultSigningCertificate)
        XCTAssertNil(model.nfcCertificate)
        XCTAssertTrue(model.registeredCards.isEmpty)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        try render(MobileSettingsSheet(destination: .pins), model: model, preview: preview, width: 768)
        XCTAssertEqual(try Data(contentsOf: output), bytes)
        XCTAssertEqual(model.lastSigned, [output])
        XCTAssertTrue(model.savedDocuments.contains { $0.fileURL == output })
    }

    @MainActor
    func testHomeSettingsAndDetailsUseTheSelectedPortraitAndDocumentExpiry() throws {
        let model = try makeModel()
        let preview = MobileIdentityPreview()
        let first = try XCTUnwrap(MobileDemoCard(model.signingCertificate, model: model))
        let second = try XCTUnwrap(MobileDemoCard(model.cards.last?.certificate, model: model))
        XCTAssertNotEqual(first.id, second.id)
        XCTAssertNotNil(first.illustration)
        XCTAssertNotNil(second.illustration)
        XCTAssertFalse(first.document.portrait == second.document.portrait)
        XCTAssertEqual(UIImage(data: first.document.portrait)?.size, CGSize(width: 220, height: 280))
        let face = IdentityCardContent.mobile(first.document, saved: true)
        let artwork = IDCardFace(card: face, illustration: first.illustration).frame(width: 320)
        let pixels = try XCTUnwrap(ImageRenderer(content: artwork).cgImage)
        XCTAssertEqual(CGFloat(pixels.height), 320 / IDCardFace.ratio, accuracy: 1)
        XCTAssertEqual(face.validUntil, "15 03 2035")
        XCTAssertEqual(face.surname, first.document.surname)
        XCTAssertEqual(IdentityCardContent.documentBirthDate(try XCTUnwrap(first.document.fullBirthDate)), "15 03 1990")
        XCTAssertEqual(IdentityCardContent.mobile(second.document, saved: false).validUntil, "23 10 2036")
        try render(NavigationStack { MobileSettingsView() }, model: model, preview: preview)
        try render(SigningCardChoice(signing: true, homeIdle: true), model: model, preview: preview)
        try render(MobileDemoCardSheet(sample: first), model: model, preview: preview, width: 320, large: true)
        model.selectSigningMethod(.reader)
        model.selectCard(try XCTUnwrap(model.cards.last?.reader))
        try render(SigningCardChoice(signing: true, homeIdle: true), model: model, preview: preview)
        try render(MobileSettingsSheet(destination: .details), model: model, preview: preview)
        try render(MobileSettingsSheet(destination: .cards), model: model, preview: preview, width: 768)
        XCTAssertEqual(model.defaultSigningCertificate?.sha1Hex, second.id)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        XCTAssertFalse(preview.unlocking)
    }

    @MainActor
    func testOptionalReadReviewAndSaveUseOneDocumentAcrossBothMethods() async throws {
        let model = try makeModel()
        let preview = MobileIdentityPreview()
        let first = try MobileIdentitySample.copy(0)
        let other = try MobileIdentitySample.copy(1)
        let card = try XCTUnwrap(model.signingCertificate)
        let before = model.registeredCards
        let fields = try XCTUnwrap(IdentityDocumentScan.manual(documentNumber: first.document.documentNumber,
                                                             birthDate: "15.03.1990", expiryDate: "15.03.2035"))
        XCTAssertEqual(fields.birthDate, first.document.birthDate)
        XCTAssertEqual(fields.expiryDate, first.document.expiryDate)
        let draft = MobileIdentityDraft()
        for nfc in [true, false] {
            let entry = MobileIdentityEntry(expectedHolderID: nfc ? nil : first.document.personalNumber,
                                            isNFC: nfc, ready: true,
                                            read: { _ in XCTFail("A prefilled form must wait for an explicit read") },
                                            savedDocument: nfc ? nil : first.document, draft: draft)
            try render(ScrollView { entry }, model: model, preview: preview)
            let source: MobileIdentitySource = nfc ? .nfc : .reader(try XCTUnwrap(model.selectedCard))
            XCTAssertFalse(source.fromRegistry)
            XCTAssertNil(source.expected)
            do {
                _ = try await model.readMobileIdentity(fields, reader: nfc ? nil : model.selectedCard, unlocked: nil)
                XCTFail("Offline test sessions cannot start hardware reads")
            } catch TravelDocumentReader.Failure.readerBusy { }
        }
        draft.clearSavedFields()
        XCTAssertFalse(model.readingCardDetails)
        XCTAssertFalse(model.canSaveMobilePIN(for: card))
        XCTAssertFalse(model.registerMobileIdentity(first))
        do {
            _ = try await model.saveMobileIdentity(first)
            XCTFail("Demo mode cannot save a real Keychain record")
        } catch MobileIdentityVault.Failure.unavailable { }

        // The simulator exercises the same serialization and state transitions in memory.
        var result = MobileIdentityResult.chip(first)
        XCTAssertEqual(result.page(accounts: [other.account], adding: true), .review)
        result.background()
        XCTAssertEqual(result.copy?.account, first.account)
        let saved = try MobileIdentityVault.encode(first.document)
        let restored = try MobileIdentityVault.decode(saved, account: first.account)
        XCTAssertThrowsError(try MobileIdentityVault.decode(saved, account: other.account))
        XCTAssertEqual(restored.document.portrait, first.document.portrait)
        XCTAssertEqual(restored.document.fullBirthDate, first.document.fullBirthDate)
        let index = MobileIdentityIndex([first.account: "", other.account: ""])
        XCTAssertTrue(index.confirmsSave(first))
        preview.refresh(index)
        preview.show(restored, accounts: index.accounts)
        XCTAssertEqual(result.page(accounts: preview.accounts, adding: false), .savedCard)
        XCTAssertEqual(preview.matching(requiresHolder: true, holder: first.document.personalNumber)?.account, first.account)
        XCTAssertNil(preview.matching(requiresHolder: true, holder: other.document.personalNumber))
        let source = MobileIdentitySource.read(expected: first.account)
        XCTAssertTrue(source.fromRegistry)
        XCTAssertEqual(source.expected, first.account)
        try render(VStack {
            MobileDetailRow(key: .identity_address, value: first.document.address ?? "", copied: .constant(nil))
            MobilePhotoExportButton(portrait: restored.document.portrait, error: .constant(nil))
        }, model: model, preview: preview, width: 320, large: true)
        result = .saved(restored)
        result.background()
        XCTAssertNil(result.copy)
        XCTAssertEqual(result.takeLockedAccount(in: preview.accounts), first.account)
        XCTAssertNil(result.takeLockedAccount(in: preview.accounts))
        preview.refresh([other.account])
        XCTAssertNil(preview.copy)
        XCTAssertEqual(model.registeredCards, before)
        XCTAssertEqual(model.signingCertificate, card)
        XCTAssertNil(model.pinRequest)
    }

    @MainActor
    func testLegacyPINAndDocumentOnlyCardsRejoinTheSameWalletAfterRestart() throws {
        let suite = "md.esemnbun.qa.mobile-cards.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // Only the store's opaque certificate bytes matter in this migration.
        let pinCard = Data("synthetic public certificate A".utf8)
        let photoCard = Data("synthetic public certificate B".utf8)
        let pinID = SavedCardIdentityStore.account(for: pinCard)
        let photoID = SavedCardIdentityStore.account(for: photoCard)
        let document = try MobileIdentitySample.copy(1)
        let link = MobileIdentityVault.account(for: photoCard)
        defaults.set([pinID: pinCard, photoID: photoCard], forKey: "savedPINCardCertificates")
        defaults.set(false, forKey: "browserAuthenticationNFC")
        let store = SavedCardIdentityStore(defaults: defaults)
        let recovered = store.registeredCertificates(linkedDocuments: [link]) { $0 == pinID }
        XCTAssertEqual(Set(recovered), [pinCard, photoCard])
        for card in recovered { XCTAssertTrue(store.remember(card)) }
        XCTAssertNil(store.defaultNFCAccount(among: recovered), "Never guess a default for a migrated collection")
        XCTAssertTrue(store.setDefaultSigningCard(photoCard))
        XCTAssertFalse(store.prefersNFC(available: true, demo: false))
        store.saveSigningMethod(nfc: true, available: true, demo: false)

        let reopened = SavedCardIdentityStore(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        let cards = reopened.registeredCertificates { _ in false }
        XCTAssertTrue(reopened.prefersNFC(available: true, demo: false))
        XCTAssertEqual(reopened.defaultNFCAccount(among: cards), photoID)
        let index = MobileIdentityIndex([document.account: link], certificates: cards)
        XCTAssertTrue(index.confirmsLink(account: document.account, certificate: photoCard))
        XCTAssertEqual(index.candidates(for: pinCard), [])
        let wallet = CardRecord.aggregate(certificates: cards, pins: [pinID], access: [], previews: [],
                                          documents: index.links)
        XCTAssertEqual(wallet.count, 2)
        XCTAssertEqual(wallet.filter(\.hasPIN).map(\.id), [pinID])
        XCTAssertEqual(wallet.filter(\.hasPreview).map(\.id), [photoID])
        XCTAssertEqual(wallet.flatMap(\.documentAccounts), [document.account])
        XCTAssertTrue(reopened.remove(account: photoID))
        let remaining = reopened.registeredCertificates(linkedDocuments: [link]) { _ in true }
        XCTAssertEqual(remaining, [pinCard])
        XCTAssertEqual(reopened.defaultNFCAccount(among: remaining), pinID)
    }

    @MainActor
    func testOnlyTheMatchingSavedCopyUnlocksAndNoRepeatedUnlockAfterCancellation() async throws {
        let first = try MobileIdentitySample.copy(0)
        let other = try MobileIdentitySample.copy(1)
        let firstKey = Data("synthetic public certificate A".utf8)
        let otherKey = Data("synthetic public certificate B".utf8)
        let links = [first.account: MobileIdentityVault.account(for: firstKey),
                     other.account: MobileIdentityVault.account(for: otherKey)]
        let index = MobileIdentityIndex(links, certificates: [firstKey, otherKey])
        let preview = MobileIdentityPreview()
        func waitForUnlock() async throws {
            let deadline = ContinuousClock.now + .seconds(2)
            while preview.unlocking && ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            XCTAssertFalse(preview.unlocking)
        }
        var attempts: [String] = []
        preview.check(index, certificate: nil) { _ in XCTFail("Ambiguous selection"); return nil }
        XCTAssertFalse(preview.unlocking)
        preview.check(index, certificate: firstKey) { account in attempts.append(account); return nil }
        try await waitForUnlock()
        XCTAssertNil(preview.copy)
        preview.check(index, certificate: firstKey) { _ in XCTFail("Repeated unlock"); return first }
        XCTAssertFalse(preview.unlocking)
        preview.clear()
        preview.check(index, certificate: otherKey) { account in attempts.append(account); return other }
        try await waitForUnlock()
        XCTAssertEqual(attempts, [first.account, other.account])
        XCTAssertEqual(preview.copy?.account, other.account)
        XCTAssertNil(preview.matching(requiresHolder: false, holder: nil, certificate: firstKey))
        XCTAssertEqual(preview.matching(requiresHolder: false, holder: nil, certificate: otherKey)?.account, other.account)
        preview.clear()
        preview.suppressAutomaticUnlock()
        preview.check(index, certificate: otherKey) { _ in XCTFail("Computer request triggered unlock"); return nil }
        XCTAssertFalse(preview.unlocking)
        XCTAssertNil(preview.copy)
    }
}
#endif
