// The phone's side signs with the simulated card, which exists only where Security makes its test key.
#if canImport(Security)
import XCTest
@testable import MoldSignKit

/// The computer's phone controller without Bluetooth or a UI: a fake central hands it in-memory links,
/// the phone's side is the real phone session, and "home" is a serial queue standing in for the UI thread.
final class PhoneSignerComputerControllerTests: XCTestCase {
    private final class FakeCentral: PhoneSignerScanning, @unchecked Sendable {
        private let lock = NSLock()
        private var isRunning = false
        private var log: [(phone: String, seconds: TimeInterval)] = []
        var radioChanged: ((PhoneSignerRadio) -> Void)?
        var connected: ((PhoneSignerCarrierLink, String) -> Void)?

        var running: Bool { lock.withLock { isRunning } }
        var ignored: [(phone: String, seconds: TimeInterval)] { lock.withLock { log } }
        func start() { lock.withLock { isRunning = true } }
        func stop() { lock.withLock { isRunning = false } }
        func resetDiscoveryBackoff() { lock.withLock { log.removeAll() } }
        func ignore(_ phone: String, for seconds: TimeInterval) { lock.withLock { log.append((phone, seconds)) } }
    }

    private final class MemoryStore: PhoneSignerPeerStoring, @unchecked Sendable {
        var peers: [PhoneSignerPeer] = []
        var broken = false
        var refusesWrites = false
        private(set) var resets = 0
        private var key: PhoneSignerIdentityKey?

        func save(_ peers: [PhoneSignerPeer]) {
            if !refusesWrites { self.peers = peers }
        }
        func identity() -> PhoneSignerIdentityKey? {
            guard !broken else { return nil }
            if key == nil { key = PhoneSignerIdentityKey() }
            return key
        }
        func reset() {
            key = nil
            peers = []
            resets += 1
        }
    }

    /// A Bluetooth-like pair: the computer may drop the connection, the phone can only end its conversation.
    private static func carrier() -> (computer: PhoneSignerRecordLink, phone: PhoneSignerRecordLink) {
        final class Ends: @unchecked Sendable {
            var computer: PhoneSignerRecordLink?
            var phone: PhoneSignerRecordLink?
        }
        let ends = Ends()
        let computer = PhoneSignerRecordLink(write: { ends.phone?.received($0) }, closing: { ends.phone?.close() })
        let phone = PhoneSignerRecordLink(write: { ends.computer?.received($0) }, closing: {})
        ends.computer = computer
        ends.phone = phone
        return (computer, phone)
    }

    private let home = DispatchQueue(label: "phone-signer-test-home")
    private let store = MemoryStore()
    private let phoneKey = PhoneSignerIdentityKey()
    private let card = SimulatedCardState()
    private let identity = TestIdentity.shared
    private var centrals: [FakeCentral] = []

    private var central: FakeCentral { centrals[centrals.count - 1] }

    private func make(pairingLifetime: TimeInterval = PhoneSignerPairingOffer.lifetime) -> PhoneSignerComputerController {
        let home = home
        return home.sync {
            PhoneSignerComputerController(store: store, central: { [unowned self] in
                let created = FakeCentral()
                self.centrals.append(created)
                return created
            }, computerName: "Test PC", pairingLifetime: pairingLifetime, home: { block in home.async(execute: block) })
        }
    }

    private func at<T>(_ body: () -> T) -> T { home.sync(execute: body) }

    private func eventually(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ reached: @escaping () -> Bool) async {
        for _ in 0..<400 {
            if at(reached) { return }
            try? await Task.sleep(nanoseconds: 15_000_000)
        }
        XCTFail("Never happened: \(what)", file: file, line: line)
    }

    /// A phone whose owner always approves and enters the right PIN on the simulated card.
    private func host(certificate: TestBox<Data>? = nil) -> PhoneSignerPhoneHost {
        let card = card, identity = identity
        return PhoneSignerPhoneHost(phoneName: "Telefonul Anei", certificate: { certificate == nil ? identity.certDER : certificate?.value },
                                    sign: { request, _, progress in
            progress(.waitingForCard)
            let service = SigningService()
            service.transportFactory = { _ in SimulatedCosmoXCard(state: card, identity: identity) }
            progress(.signing)
            return try service.signDigestInfo(request.digestInfo, pin: "1234", expectedCertificateDER: identity.certDER)
        })
    }

    /// A phone paired in an earlier run of the app.
    private func pairedEarlier() {
        let computer = store.identity()!
        _ = computer
        store.peers = [PhoneSignerPeer(key: phoneKey.publicKey, name: "Telefonul Anei", certificate: identity.certDER)]
    }

    private var computerPeer: PhoneSignerPeer { PhoneSignerPeer(key: store.identity()!.publicKey, name: "Test PC") }

    func testNothingUsesBluetoothUntilTheOwnerAsks() {
        let computer = make()
        at { computer.setWanted(true) }
        XCTAssertTrue(centrals.isEmpty)
        XCTAssertEqual(at { computer.connection }, .off)
        XCTAssertEqual(at { PhoneSignerPanel(computer) }, PhoneSignerPanel(kind: .intro))
        XCTAssertNil(at { PhoneSignerPairingView(computer) })
        XCTAssertFalse(at { computer.canSign })
    }

    func testPairingShowsTheCodeAfterAScanAndRemembersThePhone() async throws {
        let computer = make()
        let changes = TestBox<Int>(0)
        at {
            computer.onChange = { changes.set((changes.value ?? 0) + 1) }
            computer.setWanted(true)
            computer.beginPairing()
        }
        let pairing = try XCTUnwrap(at { computer.pairing })
        XCTAssertEqual(pairing.stage, .waiting)
        XCTAssertTrue(central.running)
        XCTAssertEqual(at { PhoneSignerPairingView(computer) }, PhoneSignerPairingView(kind: .scan, url: pairing.url))
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: try XCTUnwrap(pairing.url)))
        XCTAssertEqual(scanned.computerName, "Test PC")
        XCTAssertNotNil(QRCode(text: try XCTUnwrap(pairing.url).absoluteString))

        let tries = TestBox<Int>(0)
        var host = host()
        host.pairingCode = { [self] _, attemptsLeft in
            let attempt = tries.value ?? 0
            tries.set(attempt + 1)
            await eventually("the code on screen") {
                PhoneSignerPairingView(computer).map { $0.kind == .code && $0.attemptsLeft == attemptsLeft } ?? false
            }
            let view = at { PhoneSignerPairingView(computer) }
            XCTAssertEqual(view?.phone, "Telefonul Anei")
            XCTAssertEqual(view?.spacedCode.count, 7)
            let code = view?.code ?? ""
            return attempt == 0 ? (code == "111111" ? "222222" : "111111") : code
        }
        let (link, phoneLink) = Self.carrier()
        let phone = Task { [host, phoneKey] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [], pairing: scanned, host: host)
        }
        central.connected?(link, "phone-1")

        await eventually("pairing finished") { computer.pairing?.stage == .connected("Telefonul Anei") }
        XCTAssertEqual(tries.value, 2)
        XCTAssertEqual(at { PhoneSignerPairingView(computer)?.kind }, .done)
        XCTAssertTrue(at { computer.canSign })
        let panel = at { PhoneSignerPanel(computer) }
        XCTAssertEqual(panel.kind, .connected)
        XCTAssertEqual(panel.phone, "Telefonul Anei")
        XCTAssertEqual(panel.certificate?.der, identity.certDER)
        XCTAssertEqual(store.peers.map(\.key), [phoneKey.publicKey])
        XCTAssertEqual(store.peers.first?.certificate, identity.certDER)
        XCTAssertGreaterThan(changes.value ?? 0, 3)

        // Closing the dialog keeps the link; leaving "Phone" ends it and stops Bluetooth.
        at { computer.endPairing() }
        XCTAssertTrue(at { computer.canSign })
        at { computer.setWanted(false) }
        XCTAssertEqual(at { computer.connection }, .off)
        XCTAssertFalse(central.running)
        XCTAssertFalse(link.isOpen)
        phone.cancel()
    }

    func testAPairedPhoneReconnectsSignsAndItsCardIsShownWhileAway() async throws {
        pairedEarlier()
        // The app starts again: the card announced last time is known before any Bluetooth.
        let computer = make()
        XCTAssertEqual(at { computer.certificate?.der }, identity.certDER)
        XCTAssertTrue(centrals.isEmpty)
        at { computer.setWanted(true) }
        XCTAssertEqual(at { computer.connection }, .searching)
        let away = at { PhoneSignerPanel(computer) }
        XCTAssertEqual(away.kind, .searching)
        XCTAssertEqual(away.certificate?.der, identity.certDER)
        XCTAssertFalse(away.canSign)

        let announced = TestBox<Data>(identity.certDER)
        let changes = AsyncStream<Void>.makeStream()
        var host = host(certificate: announced)
        host.identityChanges = { changes.stream }
        let (link, phoneLink) = Self.carrier()
        let serving = Task { [host, phoneKey, computerPeer] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [computerPeer], host: host)
        }
        central.connected?(link, "phone-1")
        await eventually("connected") { computer.canSign }

        // A second phone that turns up while one is connected is not talked to.
        let (extra, _) = Self.carrier()
        central.connected?(extra, "phone-2")
        await eventually("second link closed") { !extra.isOpen }

        // One document: built here, signed by the card on the phone, checked against the announced certificate.
        let session = try XCTUnwrap(at { computer.liveSession })
        let digestInfo = XAdESSigner.DigestAlgorithm.sha256.digestInfo(of: Data("contract".utf8))
        let stages = StageLog()
        let certificate = identity.certDER
        let signature = try await Task.detached {
            try session.signature(for: digestInfo, certificateDER: certificate, batch: PhoneSignerBatch(documents: ["contract.pdf"])) {
                if let stage = $0 { stages.add(stage) }
            }
        }.outcome
        XCTAssertTrue(PhoneSignerDigestPolicy.verify(signature: signature, digestInfo: digestInfo, certificateDER: certificate))
        XCTAssertEqual(stages.values.last, .signing)

        // The phone switches to no card, then goes out of reach.
        announced.clear()
        changes.continuation.yield()
        await eventually("no card") { computer.connection == .connected && computer.certificate == nil }
        XCTAssertEqual(at { PhoneSignerPanel(computer) }, PhoneSignerPanel(kind: .chooseCard, phone: "Telefonul Anei"))
        link.close()
        await eventually("searching again") { computer.connection == .searching }
        XCTAssertNil(at { computer.liveSession })
        XCTAssertTrue(central.ignored.isEmpty)
        serving.cancel()
    }

    func testATokenInThePhoneIsShownAsATokenAlsoWhileAway() async throws {
        pairedEarlier()   // by a version that did not name the device
        let computer = make()
        XCTAssertNil(at { PhoneSignerPanel(computer).token })
        at { computer.setWanted(true) }
        let token = TestBox<TokenFamily>(.ePass2003)
        let changes = AsyncStream<Void>.makeStream()
        var host = host()
        host.tokenFamily = { _ in token.value }
        host.identityChanges = { changes.stream }
        host.sharePreview = { _, _ in throw PhoneSignerFailure(.declined) }
        let (link, phoneLink) = Self.carrier()
        let serving = Task { [host, phoneKey, computerPeer] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [computerPeer], host: host)
        }
        central.connected?(link, "phone-1")
        await eventually("connected") { computer.canSign }
        XCTAssertEqual(at { PhoneSignerPanel(computer) },
                       PhoneSignerPanel(kind: .connected, phone: "Telefonul Anei", certificate: SigningService.CertificateSummary(der: identity.certDER),
                                        token: .ePass2003))
        XCTAssertEqual(at { computer.liveSession?.supportsPreview }, false, "A token has no identity document")
        XCTAssertEqual(store.peers.first?.tokenFamily, .ePass2003)
        XCTAssertEqual(at { computer.certificate?.isUSBToken }, false, "The driver flags belong to tokens in this computer's readers")

        link.close()
        await eventually("searching") { computer.connection == .searching }
        XCTAssertEqual(at { PhoneSignerPanel(computer).token }, .ePass2003)
        serving.cancel()
        // The next start draws the same device before any Bluetooth.
        let restarted = make()
        XCTAssertEqual(at { PhoneSignerPanel(restarted).certificate?.der }, identity.certDER)
        XCTAssertEqual(at { restarted.tokenFamily }, .ePass2003)
        // Forgetting the certificate forgets the device with it.
        XCTAssertTrue(at { restarted.forgetCard(certID: identity.certDER.sha1().hexString) })
        XCTAssertNil(at { restarted.tokenFamily })
    }

    func testAnEIDAfterATokenAndSavedPhonesOfOtherVersions() async throws {
        pairedEarlier()
        let computer = make()
        at { computer.setWanted(true) }
        let token = TestBox<TokenFamily>(.idPrime)
        let changes = AsyncStream<Void>.makeStream()
        var host = host()
        host.tokenFamily = { _ in token.value }
        host.identityChanges = { changes.stream }
        let (link, phoneLink) = Self.carrier()
        let serving = Task { [host, phoneKey, computerPeer] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [computerPeer], host: host)
        }
        central.connected?(link, "phone-1")
        await eventually("token") { computer.tokenFamily == .idPrime }
        token.clear()
        changes.continuation.yield()
        await eventually("identity card") { computer.canSign && computer.tokenFamily == nil }
        XCTAssertNil(store.peers.first?.token)
        link.close()
        serving.cancel()

        // Saved without the field, or with a family of a later version: the pairing stays readable.
        let old = try JSONEncoder().encode([PhoneSignerPeer(key: phoneKey.publicKey, name: "A", certificate: identity.certDER)])
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("token"))
        var later = PhoneSignerPeer(key: phoneKey.publicKey, name: "B", certificate: identity.certDER)
        later.token = "future-token"
        let read = try JSONDecoder().decode([PhoneSignerPeer].self, from: JSONEncoder().encode([later]))
        XCTAssertEqual(read.first?.name, "B")
        XCTAssertNil(read.first?.tokenFamily)
        guard case .identity(let certificate, _, _, let family, _) = try PhoneSignerMessage(
            encoded: Data(#"{"type":"identity","name":"x","certificate":"AQID","token":"future-token"}"#.utf8)) else { return XCTFail("identity") }
        XCTAssertEqual(certificate, Data([1, 2, 3]))
        XCTAssertNil(family)
        XCTAssertThrowsError(try PhoneSignerMessage(encoded: Data(#"{"type":"identity","name":"x","token":1}"#.utf8)))
    }

    func testStrangersAreLeftAloneAndBrokenLinksAreRetriedMoreSlowly() async throws {
        pairedEarlier()
        let computer = make()
        at { computer.setWanted(true) }

        // Another person's phone with eSemnBun open: it does not know this computer.
        let (link, strangerLink) = Self.carrier()
        let stranger = Task { [host = host()] in
            try await PhoneSignerPhoneSession.serve(link: strangerLink, identity: PhoneSignerIdentityKey(), computers: [], host: host)
        }
        central.connected?(link, "stranger")
        await eventually("stranger ignored") { self.central.ignored.count == 1 }
        XCTAssertEqual(central.ignored[0].phone, "stranger")
        XCTAssertEqual(central.ignored[0].seconds, 300)
        XCTAssertFalse(link.isOpen)
        _ = try? await stranger.value

        // Our phone, twice out of reach before it answers: asked again soon, then less soon.
        for expected in [1.5, 3.0] {
            let (broken, _) = Self.carrier()
            let before = central.ignored.count
            central.connected?(broken, "phone-1")
            broken.close()
            await eventually("retry scheduled") { self.central.ignored.count == before + 1 }
            XCTAssertEqual(central.ignored.last?.seconds, expected)
        }
        XCTAssertEqual(at { computer.connection }, .searching)
    }

    func testNewQRCodeImmediatelyWelcomesAPhoneThatRefusedReconnect() async throws {
        pairedEarlier()
        let computer = make()
        at { computer.setWanted(true) }
        let newKey = PhoneSignerIdentityKey()
        let (first, remote) = Self.carrier()
        let declined = Task { [host = host()] in
            try await PhoneSignerPhoneSession.serve(link: remote, identity: newKey, computers: [], host: host)
        }
        central.connected?(first, "nearby")
        await eventually("reconnect deferred") { self.central.ignored.first?.seconds == 300 }
        _ = try? await declined.value
        at { computer.setWanted(false); computer.setWanted(true) }
        XCTAssertEqual(central.ignored.first?.seconds, 300, "Automatic discovery still respects the delay")

        at { computer.beginPairing() }
        XCTAssertTrue(central.ignored.isEmpty)
        let url = try XCTUnwrap(at { computer.pairing?.url })
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: url))
        var host = host()
        host.pairingCode = { [self] _, _ in
            await eventually("digits") { PhoneSignerPairingView(computer)?.kind == .code }
            return at { PhoneSignerPairingView(computer)?.code }
        }
        let (next, phoneLink) = Self.carrier()
        let phone = Task { [host] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: newKey, computers: [],
                                                    pairing: scanned, host: host)
        }
        central.connected?(next, "nearby")
        await eventually("paired") { computer.pairing?.stage == .connected("Telefonul Anei") }
        XCTAssertEqual(at { computer.phones.map(\.key) }, [newKey.publicKey, phoneKey.publicKey])
        XCTAssertEqual(store.resets, 0)
        at { computer.endPairing(); computer.setWanted(false) }
        phone.cancel()
    }

    func testFreshOfferCancelsPendingReconnectAndSupersededScans() async throws {
        pairedEarlier()
        let computer = make()
        at { computer.setWanted(true) }
        let reconnect = Self.carrier()
        central.connected?(reconnect.computer, "nearby")
        let first = at { computer.beginPairing(); return computer.pairing?.url }
        XCTAssertFalse(reconnect.computer.isOpen)
        let pending = Self.carrier()
        central.connected?(pending.computer, "nearby")
        let second = at { computer.beginPairing(); return computer.pairing?.url }
        XCTAssertFalse(pending.computer.isOpen)
        XCTAssertNotEqual(first, second)
        let (next, remote) = Self.carrier()
        let other = Task { [host = host()] in
            try await PhoneSignerPhoneSession.serve(link: remote, identity: PhoneSignerIdentityKey(), computers: [], host: host)
        }
        central.connected?(next, "other")
        await eventually("other phone answered") { self.central.ignored.contains { $0.phone == "other" } }
        XCTAssertFalse(central.ignored.contains { $0.phone == "nearby" })
        XCTAssertEqual(at { computer.pairing?.stage }, .waiting)
        _ = try? await other.value
        at { computer.endPairing(); computer.setWanted(false) }
    }

    func testAPhoneWithAnotherCodeIsAskedAgainSoonAndAnAbandonedCodeIsSpent() async throws {
        let computer = make()
        at {
            computer.setWanted(true)
            computer.beginPairing()
        }
        let pairing = try XCTUnwrap(at { computer.pairing })

        // A phone that scanned another computer's code cannot finish the handshake: look again in a moment.
        let elsewhere = PhoneSignerComputerPairing(identity: PhoneSignerIdentityKey(), computerName: "Other PC").pairing
        let (link, otherLink) = Self.carrier()
        let other = Task { [host = host()] in
            try await PhoneSignerPhoneSession.serve(link: otherLink, identity: PhoneSignerIdentityKey(), computers: [],
                                                    pairing: elsewhere, host: host)
        }
        central.connected?(link, "phone-2")
        await eventually("asked again soon") { self.central.ignored.contains { $0.phone == "phone-2" && $0.seconds == 3 } }
        XCTAssertEqual(at { computer.pairing?.stage }, .waiting)
        _ = try? await other.value

        // The phone that scanned this code shows the digits and its owner gives up there: the code is spent.
        let scanned = try XCTUnwrap(PhoneSignerPairingOffer(url: try XCTUnwrap(pairing.url)))
        var host = host()
        host.pairingCode = { [self] _, _ in
            await eventually("the code on screen") { PhoneSignerPairingView(computer)?.kind == .code }
            return nil
        }
        let (ours, phoneLink) = Self.carrier()
        let phone = Task { [host, phoneKey] in
            try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [], pairing: scanned, host: host)
        }
        central.connected?(ours, "phone-1")
        await eventually("code spent") { computer.pairing?.stage == .failed }
        XCTAssertEqual(at { PhoneSignerPairingView(computer)?.kind }, .failed)
        XCTAssertTrue(store.peers.isEmpty)
        XCTAssertFalse(at { computer.canSign })
        _ = try? await phone.value
        at { computer.endPairing() }
        XCTAssertNil(at { computer.pairing })
    }

    func testTheStageIsMirroredOnceAndForgettingOnePhoneKeepsTheOthers() {
        pairedEarlier()
        store.peers.append(PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: "Tableta"))
        let computer = make()
        let changes = TestBox<Int>(0)
        at {
            computer.onChange = { changes.set((changes.value ?? 0) + 1) }
            computer.report(.signing)
            computer.report(.signing)
        }
        XCTAssertEqual(at { computer.stage }, .signing)
        XCTAssertEqual(changes.value, 1, "An unchanged stage is not redrawn")
        XCTAssertEqual(at { computer.certificate?.der }, identity.certDER)

        at { computer.forget(computer.phone!) }
        XCTAssertEqual(at { computer.phones.map(\.name) }, ["Tableta"])
        XCTAssertEqual(store.peers.map(\.name), ["Tableta"])
        XCTAssertEqual(store.resets, 0, "The key stays while a phone still knows it")
        XCTAssertNil(at { computer.certificate }, "The remaining phone never announced a card")
    }

    func testForgetCardClearsEveryMatchingCacheAndKeepsPairingsAndOtherCards() throws {
        pairedEarlier()
        let key = try XCTUnwrap(store.identity()?.publicKey)
        let other = try TestIdentity()
        store.peers.append(PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: "B", certificate: other.certDER))
        store.peers.append(PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: "C", certificate: identity.certDER))
        var expected = store.peers
        expected[0].certificate = nil
        expected[2].certificate = nil
        let computer = make()
        let id = try XCTUnwrap(at { computer.certificate?.sha1Hex })

        XCTAssertTrue(at { computer.forgetCard(certID: id) })
        XCTAssertEqual(at { computer.phones }, expected)
        XCTAssertEqual(store.peers, expected)
        XCTAssertNil(at { computer.certificate })
        XCTAssertEqual(store.identity()?.publicKey, key)
        XCTAssertEqual(store.resets, 0)
        XCTAssertTrue(centrals.isEmpty)
        let restarted = make()
        XCTAssertNil(at { restarted.certificate })
        XCTAssertTrue(at { restarted.forgetCard(certID: id) })
        XCTAssertEqual(store.peers, expected)
    }

    func testForgetCardReportsAndRetriesFailedPersistence() throws {
        pairedEarlier()
        let computer = make()
        let id = try XCTUnwrap(at { computer.certificate?.sha1Hex })
        store.refusesWrites = true
        XCTAssertFalse(at { computer.forgetCard(certID: id) })
        XCTAssertEqual(store.peers.first?.certificate, identity.certDER)
        XCTAssertNil(at { computer.certificate })
        XCTAssertNil(at { computer.phone?.certificate })

        store.refusesWrites = false
        XCTAssertTrue(at { computer.forgetCard(certID: id) })
        XCTAssertNil(store.peers.first?.certificate)
        XCTAssertEqual(store.peers.first?.key, phoneKey.publicKey)
    }

    func testForgottenLiveCardRemainsUsableOnlyUntilDisconnectOrLeavingPhone() async throws {
        for leavePhone in [false, true] {
            pairedEarlier()
            let computer = make()
            at { computer.setWanted(true) }
            let announcements = AsyncStream<Void>.makeStream()
            var host = host()
            host.identityChanges = { announcements.stream }
            let (link, phoneLink) = Self.carrier()
            let serving = Task { [host, phoneKey, computerPeer] in
                try await PhoneSignerPhoneSession.serve(link: phoneLink, identity: phoneKey, computers: [computerPeer], host: host)
            }
            defer { serving.cancel() }
            central.connected?(link, "phone-1")
            await eventually("connected") { computer.canSign }
            let session = try XCTUnwrap(at { computer.liveSession })
            let id = try XCTUnwrap(at { computer.certificate?.sha1Hex })
            XCTAssertTrue(at { computer.forgetCard(certID: id) })
            XCTAssertNil(store.peers.first?.certificate)
            XCTAssertNil(at { computer.phone?.certificate })
            XCTAssertTrue(at { computer.liveSession === session && computer.canSign })
            XCTAssertEqual(at { computer.certificate?.der }, identity.certDER)

            let repeated = TestBox<Bool>(false)
            at { computer.onChange = { repeated.set(true) } }
            announcements.continuation.yield()
            await eventually("repeated announcement") { repeated.value == true }
            XCTAssertNil(store.peers.first?.certificate)
            if leavePhone { at { computer.setWanted(false) } } else { link.close() }
            await eventually("disconnected") { computer.connection == (leavePhone ? .off : .searching) }
            XCTAssertNil(at { PhoneSignerPanel(computer).certificate })
            XCTAssertFalse(at { computer.canSign })
            XCTAssertEqual(store.peers.first?.key, phoneKey.publicKey)
        }
    }

    func testACodeNobodyScansExpiresAndAMissingKeyStoreIsReported() async {
        let computer = make(pairingLifetime: 0.1)
        at { computer.beginPairing() }
        await eventually("expired") { computer.pairing?.stage == .expired }
        XCTAssertEqual(at { PhoneSignerPairingView(computer) }, PhoneSignerPairingView(kind: .expired))
        XCTAssertFalse(central.running)
        // A phone that turns up now is not paired with the old code.
        let (late, _) = Self.carrier()
        central.connected?(late, "late")
        await eventually("late link closed") { !late.isOpen }

        store.broken = true
        at { computer.beginPairing() }
        XCTAssertEqual(at { PhoneSignerPairingView(computer) }, PhoneSignerPairingView(kind: .unavailable))
        at { computer.endPairing() }
        XCTAssertNil(at { computer.pairing })
    }

    func testBluetoothStateIsOneStatusAndForgettingTheLastPhoneDiscardsTheKey() async {
        pairedEarlier()
        let computer = make()
        at { computer.setWanted(true) }
        let cases: [(PhoneSignerRadio, PhoneSignerComputerController.Connection, PhoneSignerPanel.Kind, PhoneSignerPairingView.Kind)] = [
            (.poweredOff, .bluetoothOff, .bluetoothOff, .bluetoothOff),
            (.unauthorized, .bluetoothDenied, .bluetoothDenied, .bluetoothDenied),
            (.unsupported, .unsupported, .noBluetooth, .noBluetooth),
            (.ready, .searching, .searching, .scan),
        ]
        for (reported, expected, shown, asked) in cases {
            central.radioChanged?(reported)
            await eventually("\(expected)") { computer.connection == expected }
            XCTAssertEqual(at { PhoneSignerPanel(computer).kind }, shown)
            // Asking for a code now says what is wrong with Bluetooth before showing a code nobody can answer.
            at { computer.beginPairing() }
            XCTAssertEqual(at { PhoneSignerPairingView(computer)?.kind }, asked)
            at { computer.endPairing() }
        }

        let key = store.identity()!.publicKey
        at { computer.forget(computer.phone!) }
        XCTAssertTrue(at { computer.phones.isEmpty })
        XCTAssertEqual(store.resets, 1)
        XCTAssertNil(at { computer.certificate })
        XCTAssertEqual(at { computer.connection }, .off)
        XCTAssertFalse(central.running)
        XCTAssertNotEqual(store.identity()!.publicKey, key)
        XCTAssertEqual(at { PhoneSignerPanel(computer) }, PhoneSignerPanel(kind: .intro))
    }

    func testBatchesAreSplitAtWhatOneApprovalMayList() {
        let batch = PhoneSignerBatch(documents: (0..<60).map { "d\($0).pdf" })
        let first = batch.next()
        XCTAssertEqual(first.index, 0)
        XCTAssertEqual(first.documents.count, PhoneSigner.maxDocuments)
        var last = first
        for _ in 1..<51 { last = batch.next() }
        XCTAssertEqual(last.index, 0)
        XCTAssertEqual(last.documents.count, 10)
        XCTAssertNotEqual(last.batch, first.batch)
    }
}
#endif
