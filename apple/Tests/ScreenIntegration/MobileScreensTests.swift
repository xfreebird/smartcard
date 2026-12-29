#if os(iOS) && DEBUG && targetEnvironment(simulator)
import UIKit
import SwiftUI
import MoldSignKit
import XCTest

/// Mount the destinations directly. A navigation link or sheet alone does not
/// instantiate its destination, and the normal demo hides the live identity sheet.
final class MobileScreensTests: XCTestCase {
    @MainActor private func wallet() throws -> AppModel {
        let env = ProcessInfo.processInfo.environment
        guard env["MSIGN_DEMO_CARDS"] == "2", env["MSIGN_QA_NO_HARDWARE"] == "1",
              env["MSIGN_DEMO_PREFERENCES_SUITE"]?.hasPrefix("md.esemnbun.qa.") == true,
              AppPreferencesStore.defaults !== UserDefaults.standard,
              env["MSIGN_QA_IDENTITY"] == nil else {
            throw XCTSkip("Requires the isolated two-card screen test scheme")
        }
        let model = AppModel(service: SigningService(), monitor: MockReaderMonitor(),
                             vault: MemoryPinVault(), activityStore: MemoryActivityStore())
        model.start()
        XCTAssertTrue(model.demoMode && model.identityOffline)
        XCTAssertEqual(model.registeredCards.count, 2)
        return model
    }

    @MainActor
    private func mount<Content: View>(_ content: Content, _ model: AppModel,
                                      _ preview: MobileIdentityPreview) async throws {
        let root = content.environment(model).environment(preview)
            .environment(\.horizontalSizeClass, .compact)
            .environment(\.colorScheme, .light)
            .appPreferences()
        let host = UIHostingController(rootView: root)
        let view = try XCTUnwrap(host.view)
        view.frame = CGRect(x: 0, y: 0, width: 375, height: 812)
        host.beginAppearanceTransition(true, animated: false)
        host.endAppearanceTransition()
        defer {
            host.beginAppearanceTransition(false, animated: false)
            host.endAppearanceTransition()
        }

        // List applies its data source snapshot on the next main run-loop turn.
        // Give onAppear and state changes time to lay out the actual rows.
        for _ in 0..<3 {
            _ = host.sizeThatFits(in: view.bounds.size)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(view.bounds.size, CGSize(width: 375, height: 812))
        XCTAssertGreaterThan(host.sizeThatFits(in: view.bounds.size).height, 0)
        XCTAssertNil(model.pinRequest)
        XCTAssertFalse(model.readingCardDetails)
        XCTAssertFalse(preview.unlocking)
    }

    @MainActor func testDiagnosticsAndPINSetupCannotReadOrSaveDemoCredentials() async throws {
        let model = try wallet()
        let preview = MobileIdentityPreview()
        let certificate = try XCTUnwrap(model.cards.first?.certificate)
        let selection = model.selectedCard
        let before = model.registeredCards.map(\.id)
        XCTAssertFalse(AppDiagnostics.isRecording)
        let form = Form { DiagnosticsSettings(showsReport: .constant(false)) }
            .deviceReportSheet(isPresented: .constant(false))
        try await mount(form, model, preview)
        XCTAssertFalse(AppDiagnostics.isRecording)
        XCTAssertFalse(model.canSaveMobilePIN(for: certificate))
        try await mount(MobileSavePINSheet(certificate: certificate), model, preview)
        XCTAssertThrowsError(try model.saveMobilePIN("1234", for: certificate, authority: model.pinSaveAuthority(for: certificate)))
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        XCTAssertEqual(model.selectedCard, selection)
        XCTAssertEqual(model.registeredCards.map(\.id), before)
        XCTAssertNil(preview.copy)
    }

    @MainActor func testSavedSettingsListAndDetailReflectDefaultAndPINRemoval() async throws {
        let model = try wallet()
        let preview = MobileIdentityPreview()
        let first = try XCTUnwrap(model.cards.first?.certificate)
        let second = try XCTUnwrap(model.cards.last?.certificate)
        try await mount(SavedCardPINsView(), model, preview)
        XCTAssertEqual(Set(model.registeredCards.map(\.id)), [first.sha1Hex, second.sha1Hex])
        XCTAssertTrue(model.isDefaultSigningCard(first))
        let detail = RegisteredMobileCardView(id: second.sha1Hex)
        try await mount(detail, model, preview)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
        XCTAssertFalse(model.isDefaultSigningCard(second))
        XCTAssertTrue(model.setDefaultSigningCard(second))
        try model.vault.save("fictional", certID: second.sha1Hex)
        try await mount(detail, model, preview)
        XCTAssertEqual(model.registeredCards.filter(\.hasPIN).map(\.id), [second.sha1Hex])
        XCTAssertTrue(SavedCardRemoval.pin(second.sha1Hex).apply(to: model))
        try await mount(detail, model, preview)
        XCTAssertFalse(model.registeredCards.contains(where: \.hasPIN))
        XCTAssertTrue(model.isDefaultSigningCard(second))
        XCTAssertTrue(SavedCardRemoval.card(second.sha1Hex).apply(to: model))
        try await mount(SavedCardPINsView(), model, preview)
        XCTAssertEqual(model.registeredCards.map(\.id), [first.sha1Hex])
        XCTAssertTrue(model.isDefaultSigningCard(first))
        XCTAssertNil(preview.copy)
    }

    @MainActor func testEntryViaNFCReaderAndTargetedRereadNeverStartsHardware() async throws {
        let model = try wallet()
        let preview = MobileIdentityPreview()
        let reader = try XCTUnwrap(model.selectedCard)
        try await mount(IdentitySession(source: .nfc), model, preview)
        XCTAssertTrue(preview.checkedAccounts)
        try await mount(IdentitySession(source: .reader(reader)), model, preview)
        let sample = try MobileIdentitySample.copy(0)
        preview.show(sample, accounts: [sample.account])
        let reread = IdentitySession(source: .read(expected: sample.account), initialResult: .empty,
                                     accounts: [sample.account])
        try await mount(reread, model, preview)
        try await mount(IdentitySession(source: .reader(reader), initialResult: .empty, accounts: [],
                                        reading: true), model, MobileIdentityPreview())
        XCTAssertEqual(preview.copy?.account, sample.account)
        XCTAssertEqual(model.selectedCard, reader)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
    }

    @MainActor func testReviewBecomesSavedDetailsOnlyForTheExactDocument() async throws {
        let model = try wallet()
        let preview = MobileIdentityPreview()
        let sample = try MobileIdentitySample.copy(0)
        let other = try MobileIdentitySample.copy(1)
        let review = IdentitySession(source: .settings, initialResult: .chip(sample), accounts: [other.account])
        try await mount(review, model, preview)
        XCTAssertFalse(preview.index.containsDocument(sample))
        XCTAssertEqual(preview.accounts, [other.account])
        XCTAssertNil(preview.copy)
        let both = [sample.account, other.account]
        let saved = IdentitySession(source: .settings, initialResult: .chip(sample), accounts: both)
        try await mount(saved, model, preview)
        XCTAssertEqual(preview.accounts, both.sorted())
        XCTAssertTrue(preview.index.confirmsSave(sample))
        XCTAssertNil(preview.copy)
        let list = IdentitySession(source: .settings, initialResult: .empty, accounts: both)
        try await mount(list, model, preview)
        XCTAssertEqual(preview.accounts, both.sorted())
        XCTAssertNil(preview.copy)
        preview.show(other, accounts: both)
        let reopen = IdentitySession(source: .saved(other.account), initialResult: .empty, accounts: both)
        try await mount(reopen, model, preview)
        XCTAssertEqual(preview.copy?.account, other.account)
        XCTAssertEqual(preview.copy?.document.portrait, other.document.portrait)
        XCTAssertTrue(model.savedPINAccounts.isEmpty)
    }
}
#endif
