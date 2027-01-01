import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Adapters around PC/SC, files, the update feed, the keyring and the bridge, with their I/O replaced.
final class InfrastructureTests: GnomeTestCase {
    private var folder: URL!
    override func setUp() { super.setUp(); folder = TestEnvironment.directory(); L10n.language = "en" }
    override func tearDown() { L10n.language = nil; super.tearDown() }

    // MARK: - Reader monitor (LNX-08)

    func testReaderMonitorCountsInsertionsAndReportsOnlyChanges() {
        var states: [ReaderMonitor.Observation] = []
        var service = true
        let lock = NSLock()
        let monitor = ReaderMonitor(readerStates: { lock.lock(); defer { lock.unlock() }; return states },
                                    serviceAvailable: { lock.lock(); defer { lock.unlock() }; return service })
        var snapshots: [ReaderSnapshot] = []
        monitor.onChange = { snapshots.append($0) }
        func set(_ value: [ReaderMonitor.Observation]) { lock.lock(); states = value; lock.unlock() }
        func poll(expect count: Int) {
            monitor.refresh()
            XCTAssertTrue(GTKTest.pump(until: { snapshots.count == count }, timeout: 3), "snapshot \(count)")
        }
        poll(expect: 1)
        XCTAssertEqual(snapshots.last, ReaderSnapshot(slots: [], serviceAvailable: true))
        lock.lock(); service = false; lock.unlock()
        poll(expect: 2)
        XCTAssertFalse(snapshots.last!.serviceAvailable)
        set([.init(name: "R", cardPresent: false, mute: false, eventCount: 0)])
        poll(expect: 3)
        XCTAssertEqual(snapshots.last?.slots, [ReaderSlot(name: "R", state: .empty, generation: 0)])
        set([.init(name: "R", cardPresent: true, mute: false, eventCount: 1)])
        poll(expect: 4)
        XCTAssertEqual(snapshots.last?.slots, [ReaderSlot(name: "R", state: .card, generation: 1)])
        // Removed and reinserted between two polls: only the event counter moved.
        set([.init(name: "R", cardPresent: true, mute: false, eventCount: 3)])
        poll(expect: 5)
        XCTAssertEqual(snapshots.last?.slots.first?.generation, 2)
        set([.init(name: "R", cardPresent: true, mute: true, eventCount: 3), .init(name: "S", cardPresent: true, mute: false, eventCount: 0)])
        poll(expect: 6)
        XCTAssertEqual(snapshots.last?.slots.map(\.state), [.mute, .card])
        set([])
        poll(expect: 7)
        monitor.start(interval: .milliseconds(50))
        monitor.start(interval: .milliseconds(50))
        GTKTest.pump(0.2)
        XCTAssertEqual(snapshots.count, 7, "Unchanged state is not reported again")
        monitor.stop()
    }

    // MARK: - Update feed

    private func checker(status: Int = 200, body: String, installed: String = "0.2.0", fails: Bool = false) -> UpdateChecker {
        UpdateChecker(stamp: folder.appendingPathComponent("stamp-\(UUID().uuidString).txt"), installedVersion: { installed }) { request in
            if fails { throw URLError(.notConnectedToInternet) }
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
            return (Data(body.utf8), response)
        }
    }

    private final class ResultBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: UpdateChecker.Result?
        var value: UpdateChecker.Result? {
            get { lock.lock(); defer { lock.unlock() }; return stored }
            set { lock.lock(); stored = newValue; lock.unlock() }
        }
    }

    private func check(_ checker: UpdateChecker, automatic: Bool = false, now: Date = Date()) -> UpdateChecker.Result {
        let box = ResultBox()
        Task { box.value = await checker.check(automatic: automatic, now: now) }
        XCTAssertTrue(GTKTest.pump(until: { box.value != nil }, timeout: 5))
        return box.value ?? .failed
    }

    func testUpdateFeedAcceptsOnlyNewerVersionsFromTheProductSite() {
        let newer = #"{"version":"0.3.0","downloadURL":"https://esemnbun.md/download/linux/"}"#
        guard case .available(let url) = check(checker(body: newer)) else { return XCTFail("Expected an update") }
        XCTAssertEqual(url.host, "esemnbun.md")
        guard case .current = check(checker(body: newer, installed: "0.3.0")) else { return XCTFail("Expected current") }
        for body in [#"{"version":"9.0.0","downloadURL":"https://evil.example/x"}"#,
                     #"{"version":"9.0.0","downloadURL":"http://esemnbun.md/x"}"#,
                     #"{"version":"9.0","downloadURL":"https://esemnbun.md/x"}"#, "not json"] {
            guard case .failed = check(checker(body: body)) else { return XCTFail("Must reject \(body)") }
        }
        guard case .failed = check(checker(status: 404, body: newer)) else { return XCTFail("HTTP errors fail") }
        guard case .failed = check(checker(body: newer, fails: true)) else { return XCTFail("Network errors fail") }
    }

    func testAutomaticChecksRunAtMostWeekly() {
        let feed = checker(body: #"{"version":"0.2.0","downloadURL":"https://esemnbun.md/d"}"#)
        let now = Date()
        guard case .current = check(feed, automatic: true, now: now) else { return XCTFail("First automatic check runs") }
        guard case .skipped = check(feed, automatic: true, now: now.addingTimeInterval(3600)) else { return XCTFail("Within a week: skipped") }
        guard case .current = check(feed, automatic: false, now: now.addingTimeInterval(3600)) else { return XCTFail("Manual checks always run") }
        guard case .current = check(feed, automatic: true, now: now.addingTimeInterval(8 * 86_400)) else { return XCTFail("After a week it runs again") }
        XCTAssertFalse(UpdateChecker.currentVersion.isEmpty)
    }

    // MARK: - Document signer / verifier / card reads

    private struct Producer: SignatureProducing {
        var error: Error?
        func signature(for item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
                       progress: @escaping (SigningService.Step) -> Void) throws -> Data {
            progress(.signing)
            if let error { throw error }
            return Data("signature for \(item.url.lastPathComponent)".utf8)
        }
    }

    func testDocumentSignerWritesNextToTheOriginalAndNeverOverwrites() throws {
        let input = try Fixtures.file(in: folder, name: "contract.pdf")
        var steps: [SigningService.Step] = []
        let signer = DocumentSigner(producer: Producer(), fallbackFolder: { self.folder.appendingPathComponent("fallback") })
        let first = try signer.sign(SignItem(url: input), pin: "1234", reader: "R", expectedCertificate: Fixtures.certificate()) { steps.append($0) }
        XCTAssertEqual(first.lastPathComponent, "contract-semnat.pdf")
        XCTAssertEqual(steps, [.signing, .writing])
        let second = try signer.sign(SignItem(url: input), pin: "1234", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in }
        XCTAssertNotEqual(second, first)
        XCTAssertEqual(try String(contentsOf: first, encoding: .utf8), "signature for contract.pdf")
        var xml = SignItem(url: input)
        xml.format = .xadesBES
        XCTAssertEqual(try signer.sign(xml, pin: "1", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in }.pathExtension, "xml")
        XCTAssertThrowsError(try DocumentSigner(producer: Producer(error: CardError.noCard))
            .sign(SignItem(url: input), pin: "1", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in })
    }

    func testDocumentSignerFallsBackWhenTheOriginalsFolderIsNotWritable() throws {
        // A folder that cannot take the output (here: not exposed at all, like a portal file's folder). Unlike a
        // read-only folder this also holds for root, which CI containers run as.
        let input = folder.appendingPathComponent("not-exposed/note.txt")
        let fallback = folder.appendingPathComponent("Documents/MoldSign")
        let output = try DocumentSigner(producer: Producer(), fallbackFolder: { fallback })
            .sign(SignItem(url: input), pin: "1", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in }
        XCTAssertEqual(output.deletingLastPathComponent().path, fallback.path)
        XCTAssertEqual(output.pathExtension, "xml")
    }

    func testAFileFromTheDocumentPortalIsNotSignedIntoThePortalsFolder() throws {
        for path in ["/run/user/1000/doc/6037TXe7/a.pdf", "/run/flatpak/doc/6037TXe7/a.pdf"] {
            let input = URL(fileURLWithPath: path)
            XCTAssertTrue(DocumentSigner.isLonePortalDocument(input), path)
            let fallback = folder.appendingPathComponent("Documents/MoldSign")
            let output = try DocumentSigner(producer: Producer(), fallbackFolder: { fallback })
                .sign(SignItem(url: input), pin: "1", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in }
            XCTAssertEqual(output.deletingLastPathComponent().path, fallback.path)
        }
        for path in ["/run/user/1000/doc/6037TXe7/Contracts/a.pdf", "/home/ana/doc/x/a.pdf", "/run/media/ana/USB/a.pdf"] {
            XCTAssertFalse(DocumentSigner.isLonePortalDocument(URL(fileURLWithPath: path)), path)
        }
    }

    // MARK: - A Romanian card through the real adapters (scripted card, no reader)

    func testARomanianCardInAReaderIsRecognisedWithoutASetting() throws {
        let card = try ScriptedRomanianCard()
        let service = SigningService()
        service.transportFactory = { _ in card }
        let vault = FakeVault()
        func read() -> CardReadResult? {
            var result: CardReadResult?
            LiveCardDataProvider(service: service, vault: vault).read(reader: card.readerName) { result = $0 }
            XCTAssertTrue(GTKTest.pump(until: { result != nil }, timeout: 5))
            return result
        }
        // The app reads every card the same way. The card says it is Romanian: no setting, no country chosen.
        let first = try XCTUnwrap(read())
        XCTAssertNil(first.problem)
        let found = try XCTUnwrap(first.certificate)
        XCTAssertEqual(found.country, .romania)
        XCTAssertEqual(found.der, card.certificate)
        XCTAssertFalse(found.isUSBToken)
        XCTAssertNil(PinRequest.TokenPIN(found), "An identity card, with the ordinary PIN sheet")
        XCTAssertEqual(found.linuxPINCredentialID, found.sha1Hex, "Its saved PIN is kept like a Moldovan card's")
        XCTAssertTrue(first.storedPINCredentialIDs.isEmpty)
        XCTAssertEqual(card.count(0x20, 0x22, 0x82, 0x86, 0x88, 0x2A), 0, "Recognition reads files. It never verifies, authenticates or signs")
        // What the app then offers follows from the card alone: no form with a timestamp, and a signing PIN
        // of 6 to 12 characters.
        let pdf = URL(fileURLWithPath: "/tmp/contract.pdf"), other = URL(fileURLWithPath: "/tmp/notes.txt")
        XCTAssertEqual(SignFormat.choices(for: pdf, country: found.country), [.padesT, .xadesBES])
        XCTAssertEqual(SignFormat.choices(for: other, country: found.country), [.xadesBES])
        XCTAssertEqual(SignFormat.automatic(for: other, country: found.country), .xadesBES)
        let request = PinRequest(holder: found.holder, purpose: "contract.pdf", attemptsLeft: nil, canRemember: true,
                                 vaultProblem: nil, country: found.country)
        XCTAssertTrue(request.accepts("246810"))
        XCTAssertTrue(request.accepts("Semn#2027 ok"))
        XCTAssertFalse(request.accepts("24681"))
        XCTAssertFalse(request.accepts("Semn#2027 ok!"))
        // A saved signing PIN is found under the same account as for any identity card.
        vault.stored[found.sha1Hex] = "246810"
        XCTAssertEqual(read()?.storedPINCredentialIDs, Set([found.sha1Hex]))
        XCTAssertEqual(card.count(0x20, 0x22, 0x82, 0x86, 0x88, 0x2A), 0)
    }

    func testARomanianCardSignsThroughTheStandardDocumentSigner() throws {
        let card = try ScriptedRomanianCard()
        let service = SigningService()
        service.transportFactory = { _ in card }
        // The timestamp service for the whole test is this one, on a loopback port: it counts who asks.
        let timestamps = try FakeTimestampService()
        defer { timestamps.stop() }
        // A saved card: the certificate alone says which card it is.
        let identity = SigningService.CertificateSummary(eid: card.certificate)
        XCTAssertEqual(identity.country, .romania)
        let input = try Fixtures.file(in: folder, name: "contract.txt", contents: "Synthetic document")
        var item = SignItem(url: input, country: identity.country)
        XCTAssertEqual(item.format, .xadesBES, "What the app chooses for this card's other files")
        // The app's one signer, as the batch service calls it for every card. XAdES without a timestamp: no network.
        let signer = DocumentSigner(service: service)
        var steps: [SigningService.Step] = []
        let output = try signer.sign(item, pin: "246810", reader: card.readerName, expectedCertificate: identity) { steps.append($0) }
        XCTAssertEqual(output.lastPathComponent, "contract-semnat.xml")
        XCTAssertTrue(steps.contains(.verifyingPIN) && steps.contains(.signing))
        XCTAssertEqual(steps.last, .writing)
        let xml = try Data(contentsOf: output)
        XCTAssertTrue(String(decoding: xml, as: UTF8.self).contains("xmldsig-more#ecdsa-sha384"), "The card's own algorithm")
        let original = ["contract.txt": Data("Synthetic document".utf8)]
        let report = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: original).first)
        XCTAssertTrue(report.contentIntact)
        XCTAssertTrue(report.signatureValid)
        XCTAssertEqual(card.count(0x20), 1, "One VERIFY for the document")
        XCTAssertEqual(card.count(0x2A, 0x88), 1, "One signature")

        // The two forms that need the timestamp service are not this card's. The app never asks for them; asked
        // anyway, the core refuses before the card gets a PIN, in the app's words, and nothing is signed.
        for refused in [SignFormat.xadesT, .xadesC] {
            item.format = refused
            XCTAssertThrowsError(try signer.sign(item, pin: "246810", reader: card.readerName, expectedCertificate: identity) { _ in },
                                 "\(refused)") {
                XCTAssertEqual(UserFacingError.describe($0).message, L10n.text(.error_sign_failed))
            }
        }
        XCTAssertEqual(card.count(0x20), 1)
        XCTAssertEqual(card.count(0x2A, 0x88), 1)

        // Another card than the approved one never receives the PIN.
        let verified = card.count(0x20)
        item.format = .xadesBES
        XCTAssertThrowsError(try signer.sign(item, pin: "246810", reader: card.readerName,
                                             expectedCertificate: Fixtures.romanianCertificate()) { _ in })
        XCTAssertEqual(card.count(0x20), verified)
        XCTAssertEqual(card.count(0x2A, 0x88), 1)

        // A wrong PIN is one attempt: the card's counter reaches the app, nothing is signed, nothing is tried again.
        card.pinStatus = 0x63C1
        XCTAssertThrowsError(try signer.sign(item, pin: "111111", reader: card.readerName, expectedCertificate: identity) { _ in }) {
            guard case CardError.wrongPIN(remaining: 1) = $0 else { return XCTFail("Expected the card's counter, got \($0)") }
        }
        XCTAssertEqual(card.count(0x20), verified + 1)
        XCTAssertEqual(card.count(0x2A, 0x88), 1)
        XCTAssertEqual(timestamps.requests, 0, "Nothing about this card's signatures goes to a timestamp service")
    }

    /// A PDF and another file as one batch, through the batch service and the document signer the app uses,
    /// with the signing PIN the holder changed to letters and signs. Neither signature gets a timestamp and
    /// the timestamp service is not asked once.
    func testARomanianCardSignsABatchWithoutAskingTheTimestampService() throws {
        let card = try ScriptedRomanianCard()
        let service = SigningService()
        service.transportFactory = { _ in card }
        let timestamps = try FakeTimestampService()
        defer { timestamps.stop() }
        let identity = SigningService.CertificateSummary(eid: card.certificate)
        let document = try Fixtures.pdf(in: folder, name: "agreement.pdf")
        let notes = try Fixtures.file(in: folder, name: "notes.txt", contents: "Synthetic notes")
        let items = [SignItem(url: document, country: identity.country), SignItem(url: notes, country: identity.country)]
        XCTAssertEqual(items.map(\.format), [.padesT, .xadesBES])
        let vault = FakeVault()
        let batch = BatchSigningService(signer: DocumentSigner(service: service), vault: vault)
        let steps = Locked<[SigningService.Step]>([])
        var outputs: [URL] = []
        var failures: [Error] = []
        let pin = "Semn#2027 ok"
        XCTAssertTrue(PinRequest(holder: identity.holder, purpose: "", attemptsLeft: nil, canRemember: true,
                                 vaultProblem: nil, country: identity.country).accepts(pin))
        let stopped = batch.sign(items, pin: pin, remember: true, cert: identity, reader: card.readerName,
                                 progress: { step in steps.value = steps.value + [step] },
                                 completed: { _, result, _ in
                                     switch result {
                                     case .success(let url): outputs.append(url)
                                     case .failure(let error): failures.append(error)
                                     }
                                 })
        XCTAssertNil(stopped)
        XCTAssertTrue(failures.isEmpty, "\(failures)")
        XCTAssertEqual(outputs.map(\.lastPathComponent), ["agreement-semnat.pdf", "notes-semnat.xml"])
        guard outputs.count == 2 else { return }
        // The PIN went to the card once per document and was kept for the card, as typed.
        XCTAssertEqual(card.count(0x20), 2)
        XCTAssertEqual(card.count(0x2A, 0x88), 2)
        XCTAssertEqual(vault.saves.map(\.certID), [identity.sha1Hex])
        XCTAssertEqual(vault.stored[identity.sha1Hex], pin)
        // No timestamp step is reported and no service was asked.
        XCTAssertFalse(steps.value.contains(.timestamping))
        XCTAssertTrue(steps.value.contains(.signing) && steps.value.contains(.writing))
        XCTAssertFalse(steps.value.map(UIStep.init).contains(.timestamp))
        XCTAssertEqual(timestamps.requests, 0)
        // The PDF carries a valid signature of this card without a timestamp, the other file a plain XAdES.
        let signed = try Data(contentsOf: outputs[0])
        let report = try XCTUnwrap(Validator.validatePDF(signed).first)
        XCTAssertTrue(report.contentIntact)
        XCTAssertTrue(report.signatureValid)
        XCTAssertFalse(report.hasUnverifiedTimestamp)
        XCTAssertEqual(report.level, "PAdES-B-B")
        XCTAssertEqual(signatureLabels(report.level), SignFormat.padesT.label, "Shown as a PDF signature, not as one with a timestamp")
        let xml = try Data(contentsOf: outputs[1])
        let text = String(decoding: xml, as: UTF8.self)
        XCTAssertFalse(text.contains("SignatureTimeStamp"))
        let detached = try XCTUnwrap(Validator.validateXAdES(xml, referencedFiles: ["notes.txt": Data("Synthetic notes".utf8)]).first)
        XCTAssertTrue(detached.contentIntact && detached.signatureValid)
        XCTAssertEqual(detached.level, "XAdES-BES")
    }

    /// The fake timestamp service stands where the core sends a timestamp request: one request is counted.
    /// The tests of a Romanian card rely on that count staying at zero.
    func testTheFakeTimestampServiceCountsWhatTheCoreAsks() throws {
        let timestamps = try FakeTimestampService()
        defer { timestamps.stop() }
        XCTAssertEqual(timestamps.requests, 0)
        XCTAssertThrowsError(try PAdESSigner.fetchTimestampToken(data: Data("synthetic".utf8)), "It answers nothing")
        XCTAssertGreaterThanOrEqual(timestamps.requests, 1)
    }

    func testCardBackedAdaptersReportCardErrors() throws {
        let service = SigningService()
        service.transportFactory = { _ in throw CardError.noCard }
        let input = try Fixtures.file(in: folder, name: "a.pdf", contents: "%PDF-1.4")
        for format in [SignFormat.padesT, .xadesT] {
            var item = SignItem(url: input)
            item.format = format
            XCTAssertThrowsError(try DocumentSigner(service: service).sign(item, pin: "1", reader: "R", expectedCertificate: Fixtures.certificate()) { _ in })
        }
        var result: CardReadResult?
        LiveCardDataProvider(service: service, vault: FakeVault()).read(reader: "R") { result = $0 }
        XCTAssertTrue(GTKTest.pump(until: { result != nil }, timeout: 3))
        XCTAssertNil(result?.certificate)
        XCTAssertEqual(result?.problem, L10n.text(.ui_insert_the_card))
    }

    func testVerifierReadsPDFsAndLooksForDetachedOriginals() throws {
        let verifier = DocumentVerifier(service: SigningService())
        let pdf = try Fixtures.pdf(in: folder)
        XCTAssertTrue(verifier.verify(pdf).isEmpty, "An unsigned PDF has no signatures")
        let xml = try Fixtures.file(in: folder, name: "sig.xml", contents: "<root/>")
        XCTAssertTrue(verifier.verify(xml, companions: [pdf]).isEmpty)
        XCTAssertTrue(verifier.verify(folder.appendingPathComponent("missing.pdf")).isEmpty)
    }

    // MARK: - Stores

    func testJSONStoresRoundTripThroughTheXDGDirectories() throws {
        var settings = AppSettings()
        settings.theme = "dark"
        JSONSettingsStore().save(settings)
        XCTAssertEqual(JSONSettingsStore().load().theme, "dark")
        XCTAssertTrue(Store.settingsURL.path.hasPrefix(TestEnvironment.root.path))
        let item = ActivityItem(kind: .bridge, title: "msign.gov.md", subtitle: "", ok: true)
        let store = JSONActivityStore()
        store.saveActivity(Array(repeating: item, count: Store.activityLimit + 5))
        XCTAssertEqual(store.loadActivity().count, Store.activityLimit)
        let file = try Fixtures.file(in: folder, name: "x-semnat.pdf")
        let document = ActivityItem(kind: .signed, title: "x", subtitle: "", ok: true, filePath: file.path)
        XCTAssertTrue(store.saveDocuments([document]))
        XCTAssertEqual(store.loadDocuments().map(\.id), [document.id])
        XCTAssertEqual(store.loadDocuments().map(\.filePath), [document.filePath])
        try Data("{".utf8).write(to: Store.settingsURL)
        XCTAssertEqual(Store.loadSettings(), AppSettings())
        XCTAssertFalse(Store.saveSignedDocuments([document], to: URL(fileURLWithPath: "/proc/esemnbun/documents.json")))
        let memory = MemorySettingsStore(settings)
        memory.save(settings)
        XCTAssertEqual(memory.load(), settings)
        try? FileManager.default.removeItem(at: Store.settingsURL)
    }

    // MARK: - Secret Service (no session bus in tests)

    func testPinVaultReportsAMissingSecretServiceInsteadOfFailingSilently() {
        let vault = PinVault()
        XCTAssertEqual(vault.availabilityProblem(), L10n.text(.linux_keyring_unavailable))
        if case .unavailable(let message) = vault.load(certID: "ABC") { XCTAssertFalse(message.isEmpty) } else { XCTFail("Expected unavailable") }
        XCTAssertFalse(vault.hasPIN(certID: "abc"))
        XCTAssertThrowsError(try vault.save("1234", certID: "abc", holder: "Test")) { error in
            XCTAssertFalse(String(describing: error).isEmpty)
        }
        XCTAssertFalse(vault.delete(certID: "abc"))
        XCTAssertFalse(vault.deleteAll())
    }

    func testPairedPhonesAreAPrivateFileAndAMissingKeyringGivesNoKey() throws {
        let url = TestEnvironment.directory().appendingPathComponent("moldsign/phone-signer.json")
        let store = PhoneSignerKeyStore(peersURL: url)
        XCTAssertTrue(store.peers.isEmpty)
        let phone = PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: "Telefonul Anei",
                                    pairedAt: Date(timeIntervalSince1970: 1_780_000_000), certificate: Data([1, 2, 3]))
        store.save([phone])
        XCTAssertEqual(store.peers, [phone])
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)

        // Without a Secret Service no key is made up: pairing is unavailable until the keyring answers.
        var prepared = false
        store.prepare { prepared = true }
        XCTAssertTrue(GTKTest.pump(until: { prepared }, timeout: 10))
        XCTAssertNil(store.identity())

        store.reset()
        XCTAssertTrue(store.peers.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        try Data("not a list".utf8).write(to: url)
        XCTAssertTrue(store.peers.isEmpty, "A damaged file reads as no phones")
    }

    func testWhatThePhoneLeavesAloneOnThisComputer() throws {
        // The phone asks for the PIN: nothing is saved here, nothing is reported missing.
        let pins = NoPINStore()
        XCTAssertNoThrow(try pins.save("1234", certID: "abc", holder: "Test"))
        if case .missing = pins.load(certID: "abc") {} else { XCTFail("Nothing is stored") }
        XCTAssertFalse(pins.hasPIN(certID: "abc"))
        XCTAssertFalse(pins.delete(certID: "abc"))
        XCTAssertFalse(pins.deleteAll())
        XCTAssertNil(pins.availabilityProblem())

        // The demo keeps its phone list in memory and has no key, so it cannot show a connection code.
        let demo = DemoPhoneStore()
        demo.save([PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: "Demo")])
        XCTAssertEqual(demo.peers.map(\.name), ["Demo"])
        XCTAssertNil(demo.identity())
        demo.reset()
        XCTAssertTrue(demo.peers.isEmpty)

        let cancel = PhoneSigningCancel()
        XCTAssertFalse(cancel.isSet)
        cancel.set()
        XCTAssertTrue(cancel.isSet)
    }

    // MARK: - Login startup (XDG autostart)

    func testLoginStartupWritesAndRemovesOnlyTheUserAutostartEntry() throws {
        try GTKTest.require()
        let portal = BackgroundPortal(application: GTKTest.application)
        let entry = URL(fileURLWithPath: userConfigDir).appendingPathComponent("autostart/md.moldsign.MoldSign.desktop")
        var answers: [Bool] = []
        LoginStartup.configure(true, portal: portal) { answers.append($0) }
        let text = try String(contentsOf: entry, encoding: .utf8)
        XCTAssertTrue(text.contains("Exec=\""))
        XCTAssertTrue(text.contains("\" --background"))
        XCTAssertTrue(text.contains("NoDisplay=true"))
        LoginStartup.configure(false, portal: portal) { answers.append($0) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: entry.path))
        LoginStartup.configure(false, portal: portal) { answers.append($0) }
        XCTAssertEqual(answers, [true, true, true])
        setenv("FLATPAK_ID", "md.moldsign.MoldSign", 1)
        defer { unsetenv("FLATPAK_ID") }
        XCTAssertTrue(LoginStartup.sandboxed)
        LoginStartup.configure(true, portal: portal) { answers.append($0) }
        XCTAssertEqual(answers.last, false, "Without a portal the sandboxed request is refused")
        portal.setStatus(String(repeating: "x", count: 200))
        portal.requestBackground(reason: "test")
    }
}
