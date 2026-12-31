import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

/// The phone as the card on the Sign page (PS-12): the source choice, when Bluetooth is used, pairing and what
/// each state shows. The protocol itself is covered in the core (PhoneSignerComputerControllerTests).
final class PhoneSignerAppTests: GnomeTestCase {
    private var harness: ControllerHarness!

    override func setUp() {
        super.setUp()
        L10n.language = "en"
    }

    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        L10n.language = nil
        super.tearDown()
    }

    private func make(phones: [PhoneSignerPeer] = [], settings: AppSettings = TestSettings.defaults) -> ControllerHarness {
        harness = ControllerHarness(settings: settings, phones: phones)
        return harness
    }

    private func certificate() -> SigningService.CertificateSummary { Fixtures.cardData(1).certificates.values.first! }

    // MARK: - Source choice and Bluetooth

    /// Ending the phone side changes state. The window is usually closed by then and its widgets destroyed:
    /// a redraw after `shutdown()` once spun forever in a freed step list.
    func testNothingIsRedrawnAfterShutdown() {
        let h = make(phones: [Fixtures.phone()])
        h.controller.setWindowVisible(true)
        h.controller.setSigningSource(phone: true, remember: false)
        h.settle()
        var redraws = 0
        _ = h.controller.observe { redraws += 1 }
        h.controller.beginPhonePairing()   // leaves a redraw queued
        h.controller.shutdown()
        let before = redraws
        GTKTest.pump(0.1)
        XCTAssertEqual(redraws, before)
        XCTAssertFalse(h.phoneCentral.scanning)
    }

    func testTheReaderIsTheDefaultAndBluetoothIsNeverTouched() {
        let h = make(phones: [Fixtures.phone()])
        h.controller.setWindowVisible(true)
        h.settle()
        XCTAssertFalse(h.controller.usesPhone)
        XCTAssertTrue(h.controller.offersPhone)
        XCTAssertEqual(h.phoneCentral.created, 0, "Nothing creates the Bluetooth side before the owner chooses Phone")
        XCTAssertEqual(h.phoneStore.prepares, 0, "The key is not read from the keyring either")
        XCTAssertEqual(h.controller.signStatusLight, h.controller.statusLight)
    }

    func testChoosingPhoneIsRememberedAndScansOnlyBehindAnOpenWindow() {
        let h = make(phones: [Fixtures.phone()])
        h.controller.setSigningSource(phone: true)
        XCTAssertTrue(h.controller.usesPhone)
        XCTAssertTrue(h.settings.value.signWithPhone)
        h.settle()
        XCTAssertFalse(h.phoneCentral.scanning, "No window yet: nothing looks for the phone")

        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }))
        XCTAssertEqual(h.controller.phonePanel.kind, .searching)
        XCTAssertEqual(h.controller.phonePanel.phone, "iPhone 13 Pro")
        XCTAssertEqual(h.controller.signStatusLight.light, .reader)
        XCTAssertEqual(h.controller.signStatusLight.text, "Open eSemnBun on iPhone 13 Pro")

        h.controller.setWindowVisible(false)
        XCTAssertFalse(h.phoneCentral.scanning, "Closed to the background: scanning stops at once")
        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }))

        h.controller.setSigningSource(phone: false)
        XCTAssertFalse(h.phoneCentral.scanning)
        XCTAssertFalse(h.settings.value.signWithPhone)
        XCTAssertEqual(h.controller.signStatusLight, h.controller.statusLight)
    }

    func testTheRememberedChoiceComesBackAtStart() {
        var settings = TestSettings.defaults
        settings.signWithPhone = true
        let h = make(phones: [Fixtures.phone()], settings: settings)
        XCTAssertTrue(h.controller.usesPhone)
        let saves = h.settings.saves
        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }))
        XCTAssertEqual(h.settings.saves, saves, "Restoring the choice does not write the settings again")
    }

    func testSigningNeedsAConnectedPhoneAndNeverAsksForAPINHere() throws {
        let h = make(phones: [Fixtures.phone()])
        let folder = TestEnvironment.directory()
        h.controller.addFiles([try Fixtures.file(in: folder, name: "contract.pdf", contents: "%PDF-1.4").path])
        XCTAssertTrue(h.controller.canSign, "The reader's card can sign")
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        h.settle(until: { h.phoneCentral.scanning })
        XCTAssertFalse(h.controller.canSign, "The phone is not connected: the reader's card does not stand in for it")
        h.controller.signAll()
        h.settle()
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.pinRequests.isEmpty, "The PIN of the phone's card is typed on the phone only")
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertFalse(h.controller.canCancelSigning)
    }

    func testBluetoothProblemsAreNamed() {
        let h = make(phones: [Fixtures.phone()])
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }))
        for (radio, kind, text) in [(PhoneSignerRadio.poweredOff, PhoneSignerPanel.Kind.bluetoothOff, "Turn on Bluetooth"),
                                    (.unauthorized, .bluetoothDenied, "Allow Bluetooth access"),
                                    (.unsupported, .noBluetooth, "This computer has no Bluetooth")] {
            h.phoneCentral.radioChanged?(radio)
            XCTAssertTrue(h.settle(until: { h.controller.phonePanel.kind == kind }))
            XCTAssertEqual(h.controller.signStatusLight, StatusLight(light: .error, text: text))
        }
        h.phoneCentral.radioChanged?(.ready)
        XCTAssertTrue(h.settle(until: { h.controller.phonePanel.kind == .searching }))
    }

    // MARK: - Pairing and forgetting

    func testNoPhoneYetShowsTheIntroductionAndAConnectionCodeOnRequest() {
        let h = make()
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        h.settle()
        XCTAssertEqual(h.controller.phonePanel.kind, .intro)
        XCTAssertEqual(h.controller.signStatusLight, StatusLight(light: .idle, text: "No phone connected"))
        XCTAssertEqual(h.phoneCentral.created, 0, "Nothing to look for without a paired phone")
        XCTAssertEqual(h.phoneStore.prepares, 0, "…and the keyring is not asked for a key nobody needs yet")
        XCTAssertNil(h.controller.phonePairing)

        h.controller.beginPhonePairing()
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .scan }))
        XCTAssertEqual(h.controller.phonePairing?.url?.scheme, "esemnbun")
        XCTAssertTrue(h.phoneCentral.scanning, "The phone that scans the code must be able to connect")

        h.controller.endPhonePairing()
        XCTAssertNil(h.controller.phonePairing)
        XCTAssertFalse(h.phoneCentral.scanning)
    }

    func testClosingTheDialogBeforeTheKeyArrivesShowsNoCode() {
        let h = make()
        h.controller.beginPhonePairing()
        h.controller.endPhonePairing()
        h.settle()
        XCTAssertNil(h.controller.phonePairing)
        XCTAssertFalse(h.phoneCentral.scanning)
    }

    func testAKeyringThatRefusesMakesPairingUnavailable() {
        let h = make()
        h.phoneStore.available = false
        h.controller.beginPhonePairing()
        XCTAssertTrue(h.settle(until: { h.controller.phonePairing?.kind == .unavailable }))
        XCTAssertFalse(h.phoneCentral.scanning)
        h.controller.endPhonePairing()
    }

    func testForgettingTheLastPhoneDropsTheKeyAndReturnsToTheIntroduction() {
        let phone = Fixtures.phone()
        let h = make(phones: [phone])
        h.controller.setSigningSource(phone: true)
        h.controller.setWindowVisible(true)
        XCTAssertTrue(h.settle(until: { h.phoneCentral.scanning }))
        h.controller.forgetPhone(phone)
        XCTAssertEqual(h.controller.phonePanel.kind, .intro)
        XCTAssertEqual(h.phoneStore.resets, 1)
        XCTAssertTrue(h.phoneStore.peers.isEmpty)
        XCTAssertFalse(h.phoneCentral.scanning)
        XCTAssertTrue(h.controller.usesPhone, "The choice stays: the panel offers to connect a phone")
    }

    func testTheDemoHasNoPhone() {
        let demo = AppController(vault: FakeVault(), monitor: FakeMonitor(), settingsStore: TestSettings(),
                                 bridge: FakeBridge(), phoneCentral: { XCTFail("The demo never uses Bluetooth"); return FakePhoneCentral() },
                                 demo: DemoMode("1"))
        demo.start()
        XCTAssertFalse(demo.offersPhone)
        demo.setSigningSource(phone: true)
        demo.setWindowVisible(true)
        demo.beginPhonePairing()
        GTKTest.pump()
        XCTAssertFalse(demo.usesPhone)
        XCTAssertNil(demo.phonePairing)
        demo.shutdown()
    }

    // MARK: - What each state shows

    func testPanelContentForEveryState() {
        let card = certificate()
        let intro = PhonePanelContent(panel: PhoneSignerPanel(kind: .intro), stage: nil, busy: false)
        XCTAssertNil(intro.face)
        XCTAssertTrue(intro.offersConnect)
        XCTAssertFalse(intro.offersOptions)
        XCTAssertEqual(intro.title, "Sign with your phone")

        let searching = PhonePanelContent(panel: PhoneSignerPanel(kind: .searching, phone: "Pixel"), stage: nil, busy: false)
        XCTAssertNil(searching.face)
        XCTAssertEqual(searching.title, "Open eSemnBun on Pixel")
        XCTAssertEqual(searching.indicator, .working)
        XCTAssertTrue(searching.offersOptions)
        XCTAssertFalse(searching.offersConnect)

        let away = PhonePanelContent(panel: PhoneSignerPanel(kind: .searching, phone: "Pixel", certificate: card), stage: nil, busy: false)
        XCTAssertEqual(away.face?.state, .away("Pixel"))
        XCTAssertTrue(away.away)
        XCTAssertEqual(away.face?.showsReader, false)

        let choose = PhonePanelContent(panel: PhoneSignerPanel(kind: .chooseCard, phone: "Pixel"), stage: nil, busy: false)
        XCTAssertNil(choose.face)
        XCTAssertEqual(choose.title, "Choose the card or token on the phone")
        XCTAssertEqual(choose.placeholderStatus, "Pixel is connected")
        XCTAssertEqual(choose.indicator, .light(.ready))

        let connected = PhoneSignerPanel(kind: .connected, phone: "Pixel", certificate: card)
        let ready = PhonePanelContent(panel: connected, stage: nil, busy: false)
        XCTAssertEqual(ready.face?.state, .ready)
        XCTAssertEqual(ready.face?.showsReader, false, "The line under the card names the phone once")
        XCTAssertEqual(ready.title, "Pixel is connected")
        XCTAssertEqual(ready.indicator, .light(.ready))
        XCTAssertFalse(ready.away)
        XCTAssertTrue(ready.label.contains(card.holder))

        let stages: [(PhoneSignerStage, String)] = [(.waitingForApproval, "Confirm on your phone"), (.waitingForCard, "Hold the card to the phone"),
                                                    (.signing, "Signing… keep the card still")]
        for (stage, text) in stages {
            let asked = PhonePanelContent(panel: connected, stage: stage, busy: true)
            XCTAssertEqual(asked.title, text)
            XCTAssertEqual(asked.indicator, .working)
            XCTAssertEqual(asked.face?.state, .busy)
            XCTAssertEqual(StatusLight.from(phone: connected, stage: stage, busy: true), StatusLight(light: .busy, text: text))
        }
        XCTAssertEqual(PhonePanelContent(panel: connected, stage: nil, busy: true).indicator, .working,
                       "Between two documents of a batch (timestamp, saving) the panel still shows work")

        for (kind, title) in [(PhoneSignerPanel.Kind.bluetoothOff, "Turn on Bluetooth"), (.bluetoothDenied, "Allow Bluetooth access"),
                              (.noBluetooth, "This computer has no Bluetooth")] {
            let content = PhonePanelContent(panel: PhoneSignerPanel(kind: kind, phone: "Pixel", certificate: card), stage: nil, busy: false)
            XCTAssertNil(content.face, "A Bluetooth problem is not hidden behind the card")
            XCTAssertEqual(content.title, title)
            XCTAssertEqual(content.icon, "bluetooth-disabled-symbolic")
            XCTAssertFalse(content.offersOptions)
            XCTAssertFalse(content.hint.isEmpty)
        }
    }

    func testATokenInThePhoneIsDrawnAndNamedAsAToken() {
        let card = certificate()
        for (family, drawn, name) in [(TokenFamily.ePass2003, CardArt.USBToken.ePass2003, "Feitian ePass2003"), (.idPrime, .safeNet, "SafeNet IDPrime")] {
            let connected = PhoneSignerPanel(kind: .connected, phone: "Pixel", certificate: card, token: family)
            let ready = PhonePanelContent(panel: connected, stage: nil, busy: false)
            XCTAssertEqual(ready.face?.token, drawn)
            XCTAssertEqual(ready.face?.tokenHolder, card.holder)
            XCTAssertEqual(ready.face?.state, .ready)
            XCTAssertTrue(ready.label.hasPrefix("\(name), \(card.holder)"), ready.label)
            let away = PhonePanelContent(panel: PhoneSignerPanel(kind: .searching, phone: "Pixel", certificate: card, token: family),
                                         stage: nil, busy: false)
            XCTAssertEqual(away.face?.token, drawn)
            XCTAssertEqual(away.face?.state, .away("Pixel"))
            for stage in [PhoneSignerStage.waitingForCard, .signing] {
                let text = "Signing… keep the token connected"
                XCTAssertEqual(PhonePanelContent(panel: connected, stage: stage, busy: true).title, text)
                XCTAssertEqual(StatusLight.from(phone: connected, stage: stage, busy: true).text, text)
            }
            XCTAssertEqual(PhonePanelContent(panel: connected, stage: .waitingForApproval, busy: true).title, "Confirm on your phone")
        }
        XCTAssertNil(PhonePanelContent(panel: PhoneSignerPanel(kind: .connected, phone: "Pixel", certificate: card), stage: nil, busy: false).face?.token)
    }

    func testPhoneFailuresHaveTheirOwnWords() {
        func message(_ error: Error) -> String { UserFacingError.describePhone(error).message }
        XCTAssertEqual(message(PhoneSignerFailure(.busy)), "The phone is busy")
        XCTAssertEqual(message(PhoneSignerFailure(.noCard)), "No card is chosen on the phone")
        XCTAssertEqual(message(PhoneSignerFailure(.unsupported)), "Update eSemnBun on the phone and on the computer")
        XCTAssertEqual(message(PhoneSignerFailure(.connectionLost)), "The connection to the phone was interrupted")
        XCTAssertEqual(message(PhoneSignerFailure(.cancelled)), "The phone did not answer in time")
        XCTAssertEqual(message(PhoneSignerFailure(.cardError)), "The card could not sign")
        XCTAssertEqual(message(PhoneSignerFailure(.invalidRequest)), "The card could not sign")
        XCTAssertEqual(message(CardError.cardChanged), "Another card was held to the phone. Use the card shown here.")
        XCTAssertEqual(message(CardError.wrongPIN(remaining: 2)), UserFacingError.describe(CardError.wrongPIN(remaining: 2)).message)
        XCTAssertEqual(message(CardError.pinBlocked), UserFacingError.describe(CardError.pinBlocked).message)
    }

    func testSettingsWrittenBeforeThePhoneExistedStillLoad() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"bridgeEnabled":false,"theme":"dark"}"#.utf8))
        XCTAssertFalse(old.signWithPhone)
        XCTAssertEqual(old.theme, "dark")
        var changed = old
        changed.signWithPhone = true
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(changed)).signWithPhone)
    }

    func testStoppedProducerSendsNothingMore() {
        let cancel = PhoneSigningCancel()
        XCTAssertFalse(cancel.isSet)
        cancel.set()
        XCTAssertTrue(cancel.isSet)
    }

    func testQRCodeForAConnectionLinkHasTheQuietZoneRoom() throws {
        let link = "esemnbun://pair?v=1&k=A2V4YW1wbGUtb25seS1ub3QtYS1yZWFsLWtleS0wMTIzNDU2&s=ZXhhbXBsZS1vbmx5LTAxMjM0NQ&n=Fedora"
        let code = try XCTUnwrap(QRCode(text: link))
        XCTAssertGreaterThanOrEqual(208 / (code.size + 2 * QRCode.quietZone), 3, "At least 3 px per module in the dialog's 208 px tile")
    }
}
