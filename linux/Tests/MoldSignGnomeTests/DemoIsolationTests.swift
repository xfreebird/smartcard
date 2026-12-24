import XCTest
@testable import MoldSignGnome

final class DemoIsolationTests: GnomeTestCase {
    func testPreviewPreferencesDisableExternalServicesWithoutChangingOriginal() {
        var real = AppSettings()
        real.bridgeEnabled = true; real.mcp.enabled = true
        real.launchAtLogin = true; real.showOnCardInsertion = true; real.showWindowAtLaunch = false
        let preview = MemorySettingsStore(real)
        let settings = preview.load()
        XCTAssertFalse(settings.bridgeEnabled)
        XCTAssertFalse(settings.mcp.enabled)
        XCTAssertFalse(settings.launchAtLogin)
        XCTAssertFalse(settings.runInBackground)
        XCTAssertFalse(settings.showOnCardInsertion)
        XCTAssertTrue(settings.showWindowAtLaunch)
        XCTAssertTrue(settings.onboardingCompleted)
        XCTAssertTrue(real.bridgeEnabled)
        XCTAssertTrue(real.launchAtLogin)
    }

    func testPreviewPINStoreNeverRetainsCredentials() throws {
        let vault = DemoPINStore()
        try vault.save("test-only", certID: "fictional", holder: "Demo")
        XCTAssertFalse(vault.hasPIN(certID: "fictional"))
        if case .missing = vault.load(certID: "fictional") {} else { XCTFail("Demo must never return a credential") }
    }

    func testFictionalWalletSupportsReadSaveLockAndForgetInMemoryOnly() throws {
        let vault = FakeVault(), monitor = FakeMonitor(), bridge = FakeBridge()
        let controller = AppController(vault: vault, monitor: monitor, settingsStore: TestSettings(),
                                       bridge: bridge, demo: DemoMode("2"))
        controller.start()
        defer { controller.shutdown() }
        let wallet = controller.identityCards
        XCTAssertEqual(wallet.demoCards.count, 2)
        let first = try XCTUnwrap(wallet.demoCards.first)
        let second = try XCTUnwrap(wallet.demoCards.last)
        let a = first.certificate.sha1Hex, b = second.certificate.sha1Hex
        XCTAssertNotEqual(a, b)
        XCTAssertEqual(wallet.index.preferred, a)
        XCTAssertEqual(wallet.index.cards, [.init(id: a, preview: true), .init(id: b)])
        XCTAssertEqual(first.document.fullName, first.certificate.holder)
        XCTAssertEqual(first.document.fullName, "POPESCU ION")
        XCTAssertEqual(second.document.fullName, "RUSU ANA")
        XCTAssertEqual(first.document.documentNumber, "EA000001")
        XCTAssertEqual(second.document.documentNumber, "EA000002")
        XCTAssertEqual(wallet.expiry(for: a), "13 05 2035")
        XCTAssertEqual(first.document.fullBirthDate, "19900915")
        XCTAssertTrue(first.document.portrait.starts(with: [0xff, 0xd8]))
        XCTAssertNotEqual(first.document.portrait, second.document.portrait)
        XCTAssertEqual(wallet.portrait(for: a), first.document.portrait)
        XCTAssertNil(wallet.portrait(for: b))
        wallet.save(second) { XCTAssertTrue($0) }
        XCTAssertTrue(wallet.hasSaved(for: b))
        wallet.lock()
        XCTAssertNil(wallet.portrait(for: a))
        wallet.unlock(b, matching: first.certificate.der) { XCTAssertNil($0) }
        wallet.unlock(b, matching: second.certificate.der) { if let copy = $0 { wallet.reveal(copy) } }
        XCTAssertEqual(wallet.portrait(for: b), second.document.portrait)
        controller.removeIdentity(a, entireCard: true) { XCTAssertTrue($0) }
        XCTAssertEqual(wallet.index.preferred, b)
        controller.removeIdentity(b, entireCard: false) { XCTAssertTrue($0) }
        XCTAssertFalse(wallet.unlocked)
        XCTAssertEqual(wallet.index.cards, [.init(id: b)])
        XCTAssertTrue(vault.saves.isEmpty)
        XCTAssertTrue(vault.deleted.isEmpty)
        XCTAssertEqual(monitor.started, 0)
        XCTAssertEqual(bridge.starts, 0)
    }
}
