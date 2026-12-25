import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

final class ApplicationTests: GnomeTestCase {
    func testBackgroundCannotSuppressFirstPresentation() {
        let store = LaunchMemory()
        let policy = ActivationPolicy(store: store)
        XCTAssertEqual(policy.destination(backgroundRequested: true, backgroundAllowed: true), .mainWindow)
        XCTAssertFalse(store.hasPresentedMainWindow)
        policy.mainWindowDidPresent()
        XCTAssertTrue(store.hasPresentedMainWindow)
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: true, backgroundAllowed: true), .background)
    }

    func testExplicitLaunchAlwaysPresentsWindow() {
        let store = LaunchMemory(); store.hasPresentedMainWindow = true
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: false, backgroundAllowed: true), .mainWindow)
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: true, backgroundAllowed: false), .mainWindow)
    }

    func testOnlyTheFirstPlainActivationIsALaunch() {
        typealias Policy = LaunchWindowPolicy
        XCTAssertEqual(Policy.activation(first: true, backgroundArgument: false, service: false), .launch)
        XCTAssertEqual(Policy.activation(first: true, backgroundArgument: true, service: false), .backgroundLaunch)
        XCTAssertEqual(Policy.activation(first: true, backgroundArgument: true, service: true), .backgroundLaunch)
        XCTAssertEqual(Policy.activation(first: true, backgroundArgument: false, service: true), .request,
                       "A D-Bus service is activated by whoever wants the window")
        XCTAssertEqual(Policy.activation(first: false, backgroundArgument: false, service: false), .request)
        XCTAssertEqual(Policy.activation(first: false, backgroundArgument: true, service: false), .request,
                       "Starting the running app again shows the window")
    }

    func testPlainLaunchStaysHiddenOnlyWithTheChoiceOffWhereTheAppCanBeOpenedAgain() {
        typealias Policy = LaunchWindowPolicy
        XCTAssertFalse(Policy.asksForBackground(.launch, showWindowAtLaunch: true, canReopen: true), "The default shows the window")
        XCTAssertTrue(Policy.asksForBackground(.launch, showWindowAtLaunch: false, canReopen: true))
        XCTAssertFalse(Policy.asksForBackground(.launch, showWindowAtLaunch: false, canReopen: false),
                       "Without the session bus a hidden app could not be opened again")
        for shown in [true, false] {
            for reopen in [true, false] {
                XCTAssertTrue(Policy.asksForBackground(.backgroundLaunch, showWindowAtLaunch: shown, canReopen: reopen),
                              "--background keeps its own rule")
                XCTAssertFalse(Policy.asksForBackground(.request, showWindowAtLaunch: shown, canReopen: reopen),
                               "A request for the window is never answered in the background")
            }
        }
        // The choice goes through the same gate as --background: background work, and never before the first window.
        let store = LaunchMemory()
        let asked = Policy.asksForBackground(.launch, showWindowAtLaunch: false, canReopen: true)
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: asked, backgroundAllowed: true), .mainWindow)
        store.hasPresentedMainWindow = true
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: asked, backgroundAllowed: false), .mainWindow)
        XCTAssertEqual(ActivationPolicy(store: store).destination(backgroundRequested: asked, backgroundAllowed: true), .background)
    }

    func testLaunchWindowObstacleNamesWhyTheWindowStillComes() {
        XCTAssertNil(LaunchWindowPolicy.obstacle(canReopen: true, backgroundAllowed: true))
        XCTAssertEqual(LaunchWindowPolicy.obstacle(canReopen: true, backgroundAllowed: false), .noBackgroundWork)
        XCTAssertEqual(LaunchWindowPolicy.obstacle(canReopen: false, backgroundAllowed: true), .cannotReopen)
        XCTAssertEqual(LaunchWindowPolicy.obstacle(canReopen: false, backgroundAllowed: false), .cannotReopen)
        XCTAssertEqual(launchWindowDetail(shown: true, obstacle: nil), .startup_show_main_window_detail)
        XCTAssertEqual(launchWindowDetail(shown: false, obstacle: nil), .startup_show_main_window_detail)
        XCTAssertEqual(launchWindowDetail(shown: true, obstacle: .noBackgroundWork), .startup_show_main_window_detail,
                       "Nothing to explain while the window is wanted anyway")
        XCTAssertEqual(launchWindowDetail(shown: false, obstacle: .noBackgroundWork), .startup_show_main_window_needs_background)
        XCTAssertEqual(launchWindowDetail(shown: true, obstacle: .cannotReopen), .startup_show_main_window_unavailable)
        XCTAssertEqual(launchWindowDetail(shown: false, obstacle: .cannotReopen), .startup_show_main_window_unavailable)
    }

    func testShowWindowAtLaunchDefaultsOnPersistsAndNeedsBackground() throws {
        XCTAssertTrue(AppSettings().showWindowAtLaunch)
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).showWindowAtLaunch,
                      "Settings saved before the choice existed keep showing the window")
        let store = SettingsMemory()
        let settings = SettingsCoordinator(store: store)
        settings.update { $0.runInBackground = false }
        settings.setShowWindowAtLaunch(false)
        XCTAssertFalse(store.value.showWindowAtLaunch)
        XCTAssertTrue(store.value.runInBackground, "A start without the window needs the background")
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(store.value)).showWindowAtLaunch)
        settings.update { $0.runInBackground = false }
        settings.setShowWindowAtLaunch(true)
        XCTAssertTrue(store.value.showWindowAtLaunch)
        XCTAssertFalse(store.value.runInBackground, "Showing the window asks nothing of the background")
    }

    func testMissingCorruptAndRecordedLaunchState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = JSONLaunchStateStore(url: directory.appendingPathComponent("launch.json"))
        XCTAssertFalse(store.hasPresentedMainWindow)
        store.recordMainWindowPresentation()
        XCTAssertTrue(store.hasPresentedMainWindow)
        try Data("broken".utf8).write(to: store.url)
        XCTAssertFalse(store.hasPresentedMainWindow)
    }

    func testSettingsEnableRequiredBackgroundAndPersist() {
        let store = SettingsMemory()
        let settings = SettingsCoordinator(store: store)
        settings.update { $0.runInBackground = false }
        settings.setLaunchAtLogin(true)
        XCTAssertTrue(store.value.launchAtLogin)
        XCTAssertTrue(store.value.runInBackground)
        settings.setLaunchAtLogin(false)
        settings.update { $0.runInBackground = false }
        settings.setShowOnCardInsertion(true)
        XCTAssertTrue(store.value.showOnCardInsertion)
        XCTAssertTrue(store.value.runInBackground)
    }

    func testOnboardingCompletionPersistsAndSurvivesRoundtrip() throws {
        let store = SettingsMemory()
        let settings = SettingsCoordinator(store: store)
        XCTAssertFalse(settings.settings.onboardingCompleted)
        settings.completeOnboarding()
        XCTAssertTrue(store.value.onboardingCompleted)
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(store.value)).onboardingCompleted)
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).onboardingCompleted)
    }

    func testBatchUsesFrozenIdentityAndStoresOnceAfterSuccess() {
        let signer = SignerSpy(); let vault = VaultSpy()
        let batch = BatchSigningService(signer: signer, vault: vault)
        var completed = 0
        let failure = batch.sign(items, pin: "0000", remember: true, cert: certificate, reader: "frozen-reader", progress: { _ in }) { _, result, stored in
            if case .failure(let error) = result { XCTFail("Unexpected error: \(error)") }
            XCTAssertTrue(stored)
            completed += 1
        }
        XCTAssertNil(failure)
        XCTAssertEqual(completed, 3)
        XCTAssertEqual(vault.saves, 1)
        XCTAssertEqual(signer.readers, Array(repeating: "frozen-reader", count: 3))
        XCTAssertEqual(signer.certificates, Array(repeating: "test-certificate", count: 3))
    }

    func testWrongPINStopsBatchDeletesStoredPINAndNeverRetries() {
        let signer = SignerSpy(); signer.failure = CardError.wrongPIN(remaining: 2)
        let vault = VaultSpy()
        let result = BatchSigningService(signer: signer, vault: vault).sign(items, pin: "0000", remember: true,
            cert: certificate, reader: "test", progress: { _ in }, completed: { _, _, _ in })
        XCTAssertNotNil(result)
        XCTAssertEqual(signer.readers.count, 1)
        XCTAssertEqual(vault.saves, 0)
        XCTAssertEqual(vault.deleted, ["test-certificate"])
    }

    func testUnavailableVaultDoesNotRepeatSaveOrStopAcceptedBatch() {
        let signer = SignerSpy(); let vault = VaultSpy(); vault.saveFails = true
        let result = BatchSigningService(signer: signer, vault: vault).sign(items, pin: "0000", remember: true,
            cert: certificate, reader: "test", progress: { _ in }) { _, _, stored in XCTAssertFalse(stored) }
        XCTAssertNil(result)
        XCTAssertEqual(signer.readers.count, 3)
        XCTAssertEqual(vault.saves, 1)
    }

    func testKeyedTranslationsKeepUserDataLiteral() {
        defer { L10n.language = nil }
        for language in ["ro", "en", "ru"] {
            L10n.language = language
            let filename = "report-%1$s.pdf"
            XCTAssertTrue(localized(.ui_document_signed_value, filename).contains(filename))
            XCTAssertFalse(localized(.linux_bridge_active, "18480", "18443").contains("%"))
        }
    }

    func testCertificateDateFollowsSelectedLanguage() {
        defer { L10n.language = nil }
        let date = Date(timeIntervalSince1970: 1_793_404_800)
        var rendered = Set<String>()
        for language in ["ro", "en", "ru"] {
            L10n.language = language
            rendered.insert(Format.longDate(date))
        }
        XCTAssertEqual(rendered.count, 3)
    }

    func testUpdateVersionComparisonIsNumericAndRejectsMalformedVersions() {
        XCTAssertTrue(UpdateChecker.isNewer("0.10.0", than: "0.2.0"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0.0", than: "0.99.99"))
        XCTAssertFalse(UpdateChecker.isNewer("0.2.0", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("0.1.9", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1..0", than: "0.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.0.0-beta", than: "0.2.0"))
    }

    func testLegacyClientCompatibilityDefaultsOffAndSurvivesSettingsRoundtrip() throws {
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(settings.legacyDesktopClientEnabled)
        settings.legacyDesktopClientEnabled = true
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings)).legacyDesktopClientEnabled)
    }

    private var items: [SignItem] { (1...3).map { SignItem(url: URL(fileURLWithPath: "/tmp/test-\($0).pdf")) } }
    private var certificate: SigningService.CertificateSummary {
        .init(der: Data(), holder: "TEST", subjectDN: "", issuer: "", issuerName: "", serialDecimal: "", sha1Hex: "test-certificate", notAfter: nil)
    }
}

private final class LaunchMemory: LaunchStateStoring {
    var hasPresentedMainWindow = false
    func recordMainWindowPresentation() { hasPresentedMainWindow = true }
}
private final class SettingsMemory: SettingsStoring {
    var value = AppSettings()
    func load() -> AppSettings { value }
    func save(_ settings: AppSettings) { value = settings }
}
private final class SignerSpy: DocumentSigning {
    var failure: Error?
    var readers: [String] = []
    var certificates: [String] = []
    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
              progress: @escaping (SigningService.Step) -> Void) throws -> URL {
        readers.append(reader); certificates.append(expectedCertificate.sha1Hex)
        if let failure { throw failure }
        return item.url.appendingPathExtension("signed")
    }
}
private final class VaultSpy: PINStoring {
    var saves = 0
    var deleted: [String] = []
    var saveFails = false
    func save(_ pin: String, certID: String, holder: String) throws {
        saves += 1
        if saveFails { throw NSError(domain: "test", code: 1) }
    }
    func load(certID: String) -> PINLookup { .missing }
    func hasPIN(certID: String) -> Bool { false }
    func delete(certID: String) -> Bool { deleted.append(certID); return true }
    func deleteAll() -> Bool { true }
    func availabilityProblem() -> String? { nil }
}
