import Dispatch
import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

// Hardware-free adapters for AppController and the views. Nothing here touches PC/SC, the keyring or the network.

final class FakeMonitor: CardMonitoring {
    var onChange: ((ReaderSnapshot) -> Void)?
    private(set) var started = 0
    private(set) var stopped = 0
    private(set) var refreshed = 0
    func start(interval: DispatchTimeInterval) { started += 1 }
    func stop() { stopped += 1 }
    func refresh() { refreshed += 1 }
    func emit(_ snapshot: ReaderSnapshot) { onChange?(snapshot) }
}

final class FakeVault: PINStoring {
    var stored: [String: String] = [:]
    var unavailable: String?
    var problem: String?
    var saveFails = false
    var deleteAllResult = true
    var afterSave: (() -> Void)?
    var beforeLoad: ((String) -> Void)?
    var beforeAvailability: (() -> Void)?
    private(set) var saves: [(pin: String, certID: String)] = []
    private(set) var loads: [String] = []
    private(set) var deleted: [String] = []
    private(set) var deletedAll = 0
    private let lock = NSLock()

    func save(_ pin: String, certID: String, holder: String) throws {
        lock.lock()
        saves.append((pin, certID))
        if saveFails { lock.unlock(); throw NSError(domain: "FakeVault", code: 1) }
        stored[certID] = pin
        let finished = afterSave
        lock.unlock()
        finished?()
    }
    func load(certID: String) -> PINLookup {
        beforeLoad?(certID)
        lock.lock(); defer { lock.unlock() }
        loads.append(certID)
        if let unavailable { return .unavailable(unavailable) }
        return stored[certID].map { .found($0) } ?? .missing
    }
    func hasPIN(certID: String) -> Bool { lock.lock(); defer { lock.unlock() }; return stored[certID] != nil }
    @discardableResult func delete(certID: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        deleted.append(certID)
        return stored.removeValue(forKey: certID) != nil
    }
    func deleteAll() -> Bool {
        lock.lock(); defer { lock.unlock() }
        deletedAll += 1
        if deleteAllResult { stored.removeAll() }
        return deleteAllResult
    }
    func availabilityProblem() -> String? { beforeAvailability?(); return problem }
}

final class FakeBridge: BridgeHosting {
    private(set) var forgotten = [String]()
    func forgetCard(certificateSHA1: String) { forgotten.append(certificateSHA1) }
    var allowsLegacyDesktopClient = false
    var state: BridgeState = .stopped { didSet { onStateChange?() } }
    var previewPDFEnabled: (() -> Bool)?
    var previewPDF: ((BridgeRequest, Data, @escaping (PDFStampDecision) -> Void) -> Void)?
    var authorize: ((BridgeRequest, @escaping (BridgeDecision) -> Void) -> Void)?
    var onSignResult: ((BridgeRequest, Error?) -> Void)?
    var onLocalCardSigned: ((Data) -> Void)?
    var remoteCard: (() throws -> MoldSignServer.RemoteCard?)?
    var onStateChange: (() -> Void)?
    var stateOnStart: BridgeState = .running
    private(set) var starts = 0
    private(set) var stops = 0
    func start() { starts += 1; state = stateOnStart }
    func stop() { stops += 1; state = .stopped }
}

/// Answers certificate reads from a table: a certificate, or a problem when the reader is missing.
final class FakeCardData: CardDataProviding {
    var certificates: [String: SigningService.CertificateSummary] = [:]
    var multiple: [String: [SigningService.CertificateSummary]] = [:]
    var stored: Set<String> = []
    var deferred = false
    private(set) var reads: [String] = []
    private(set) var pending: [(CardReadResult) -> Void] = []

    func read(reader: String, completion: @escaping (CardReadResult) -> Void) {
        reads.append(reader)
        let certificate = certificates[reader]
        let available = multiple[reader] ?? certificate.map { [$0] } ?? []
        let result = CardReadResult(certificates: available, problem: available.isEmpty ? "Card unavailable" : nil,
                                    storedPINCredentialIDs: Set(available.flatMap(\.linuxPINCredentialIDs).filter { stored.contains($0) }))
        if deferred { pending.append { _ in completion(result) } } else { completion(result) }
    }

    func flush() {
        let calls = pending
        pending.removeAll()
        calls.forEach { $0(CardReadResult()) }
    }
}

final class FakeSigner: DocumentSigning {
    var failures: [String: Error] = [:]
    var outputDirectory: URL?
    var beforeSignReturns: (() -> Void)?
    private(set) var signed: [(file: String, pin: String, reader: String)] = []
    private(set) var certificates: [SigningService.CertificateSummary] = []
    /// The reason each document was given, in the order they were signed.
    private(set) var reasons: [PDFSignatureReason] = []
    /// The stamp each document was signed with, by file name.
    private(set) var placements: [String: PDFStampPlacement] = [:]
    private let lock = NSLock()

    func sign(_ item: SignItem, pin: String, reader: String, expectedCertificate: SigningService.CertificateSummary,
              progress: @escaping (SigningService.Step) -> Void) throws -> URL {
        lock.lock(); signed.append((item.url.lastPathComponent, pin, reader)); reasons.append(item.reason)
        certificates.append(expectedCertificate)
        placements[item.url.lastPathComponent] = item.stamp; lock.unlock()
        progress(.signing)
        progress(.timestamping)
        if let failure = failures[item.url.lastPathComponent] { throw failure }
        progress(.writing)
        let folder = outputDirectory ?? item.url.deletingLastPathComponent()
        let output = folder.appendingPathComponent(item.url.deletingPathExtension().lastPathComponent + "-semnat." + item.format.outputExtension)
        try Data("signed".utf8).write(to: output)
        beforeSignReturns?()
        return output
    }
}

final class FakeVerifier: DocumentVerifying {
    var reports: [String: [SignatureReport]] = [:]
    private(set) var requests: [(file: String, companions: [String])] = []
    private let lock = NSLock()
    func verify(_ url: URL) -> [SignatureReport] { verify(url, companions: []) }
    func verify(_ url: URL, companions: [URL]) -> [SignatureReport] {
        lock.lock(); defer { lock.unlock() }
        requests.append((url.lastPathComponent, companions.map(\.lastPathComponent)))
        return reports[url.lastPathComponent] ?? []
    }
}

final class TestSettings: SettingsStoring {
    var value: AppSettings
    private(set) var saves = 0
    init(_ value: AppSettings = TestSettings.defaults) { self.value = value }
    static var defaults: AppSettings {
        var settings = AppSettings()
        settings.bridgeEnabled = false
        settings.onboardingCompleted = true
        return settings
    }
    func load() -> AppSettings { value }
    func save(_ settings: AppSettings) { value = settings; saves += 1 }
}

final class TestActivityStore: ActivityStoring {
    var activity: [ActivityItem] = []
    var documents: [ActivityItem] = []
    var documentsSaveSucceeds = true
    func loadActivity() -> [ActivityItem] { activity }
    func loadDocuments() -> [ActivityItem] { documents }
    func saveActivity(_ items: [ActivityItem]) { activity = items }
    func saveDocuments(_ items: [ActivityItem]) -> Bool {
        guard documentsSaveSucceeds else { return false }
        documents = items
        return true
    }
}

/// The four fictional demo certificates as real parsed X.509 summaries, plus a minimal explicit one.
enum Fixtures {
    static func sampleDocument(holderID: String? = nil) throws -> IdentityDocument {
        // ICAO TD1 sample adapted to MDA, with optional DG11. The DG2 is the
        // same four greyscale pixels as the core IdentityDocument tests.
        let zone = "I<MDAD231458907<<<<<<<<<<<<<<<7408122F1204159MDA<<<<<<<<<<<6ERIKSSON<<ANNA<MARIA<<<<<<<<<<"
        let dg1 = Data([0x61, 93, 0x5F, 0x1F, 90]) + Data(zone.utf8)
        let dg2 = try XCTUnwrap(Data(base64Encoded: "dYHvf2GB6wIBAX9ggeShC4EBAocCAQGIAgAIXy6B00ZBQwAwMTAAAAAA0wABAAAAxQAAAAAAAAAAAAAAAAAAAAABAAACAAIAAAAAAAD/2P/gABBKRklGAAEBAAABAAEAAP/bAEMAAwICAgICAwICAgMDAwMEBgQEBAQECAYGBQYJCAoKCQgJCQoMDwwKCw4LCQkNEQ0ODxAQERAKDBITEhATDxAQEP/AAAsIAAIAAgEBEQD/xAAUAAEAAAAAAAAAAAAAAAAAAAAJ/8QAFxABAAMAAAAAAAAAAAAAAAAAAQARMf/aAAgBAQAAPwAsQKwn/9k="))
        let dg11 = holderID.map { value in
            let length = UInt8(value.utf8.count)
            return Data([0x6B, length + 3, 0x5F, 0x10, length]) + Data(value.utf8)
        }
        return try IdentityDocument(dg1: dg1, dg2: dg2, dg11: dg11)
    }

    static func certificate(_ holder: String = "POPESCU ION", sha1: String = "aa11",
                            notAfter: Date? = Date(timeIntervalSince1970: 1_900_000_000),
                            isEPass2003: Bool = false, isIDPrime: Bool = false, isSafeNetClient: Bool = false,
                            isCryptoMateClient: Bool = false, usesSignaturePIN: Bool = false) -> SigningService.CertificateSummary {
        let token = isEPass2003 || isIDPrime || isSafeNetClient || isCryptoMateClient
        return .init(der: Data((token ? sha1 : holder).utf8), holder: holder, subjectDN: "CN=\(holder)",
              issuer: "CN=MDQSign", issuerName: "MDQSign", serialDecimal: "123456", sha1Hex: sha1, notAfter: notAfter,
              isEPass2003: isEPass2003, isIDPrime: isIDPrime, isSafeNetClient: isSafeNetClient,
              isCryptoMateClient: isCryptoMateClient, usesSignaturePIN: usesSignaturePIN)
    }

    /// Same name and end date, so a person must be able to distinguish these by their fingerprints.
    static let tokenChoices = ["111122223333", "444455556666"].map { certificate(sha1: $0, isEPass2003: true) }
    static let safeNetChoices = [certificate(sha1: String(repeating: "a", count: 40), isIDPrime: true),
                                 certificate(sha1: String(repeating: "b", count: 40), isIDPrime: true, usesSignaturePIN: true)]
    static let safeNetClientChoices = ["c", "d"].map { certificate(sha1: String(repeating: $0, count: 40), isSafeNetClient: true) }
    static let cryptoMateChoices = ["e", "f"].map { certificate(sha1: String(repeating: $0, count: 40), isCryptoMateClient: true) }

    static let readers = ["Reader A 00 00", "Reader B 01 00", "Reader C 02 00"]

    static func snapshot(cards: Int, generation: Int = 1) -> ReaderSnapshot {
        ReaderSnapshot(slots: readers.prefix(cards).map { .init(name: $0, state: .card, generation: generation) })
    }

    static func cardData(_ count: Int = 2) -> FakeCardData {
        let data = FakeCardData()
        let holders = ["POPESCU ION", "CIOBANU MARIA", "ROTARU ANDREI"]
        for index in 0..<count { data.certificates[readers[index]] = certificate(holders[index], sha1: "cert\(index)") }
        return data
    }

    static func report(valid: Bool = true, intact: Bool = true, trusted: Bool = true, kind: String = "PAdES") -> SignatureReport {
        var report = SignatureReport()
        report.kind = kind
        report.name = "Signature1"
        report.signer = "POPESCU ION"
        report.contentIntact = intact
        report.signatureValid = valid
        report.chainTrusted = trusted
        report.signingTime = "2026-10-30T12:00:00Z"
        report.timestampTime = "2026-10-30T12:00:02Z"
        report.level = "PAdES-B-T"
        report.summary = "Summary"
        report.certificateDetails = ["Subject · Name": "POPESCU ION", "Subject · Personal identifier": "2000000000000",
                                     "Issuer · Name": "MDQSign"]
        return report
    }

    /// A one-page unsigned PDF (the demo fixture generator), written to `folder`.
    static func pdf(in folder: URL, name: String = "document.pdf") throws -> URL {
        let documents = try DemoDocuments()
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: documents.input, to: url)
        return url
    }

    /// An unsigned PDF with `pages` empty A4 pages.
    static func pdf(pages: Int, in folder: URL, name: String = "pages.pdf") throws -> URL {
        var objects = ["<< /Type /Catalog /Pages 2 0 R >>"]
        let kids = (0..<pages).map { "\($0 + 3) 0 R" }.joined(separator: " ")
        objects.append("<< /Type /Pages /Kids [\(kids)] /Count \(pages) >>")
        for _ in 0..<pages { objects.append("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>") }
        var out = "%PDF-1.7\n"
        var offsets: [Int] = []
        for (index, body) in objects.enumerated() {
            offsets.append(out.utf8.count)
            out += "\(index + 1) 0 obj\n\(body)\nendobj\n"
        }
        let table = out.utf8.count
        out += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        for offset in offsets {
            let text = String(offset)
            out += String(repeating: "0", count: 10 - text.count) + text + " 00000 n \n"
        }
        out += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
        let url = folder.appendingPathComponent(name)
        try Data(out.utf8).write(to: url)
        return url
    }

    /// A picture the stamp can draw: one filled rectangle.
    static let svg = Data("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 20'><rect width='10' height='20' fill='#003399'/></svg>".utf8)

    static func file(in folder: URL, name: String, contents: String = "text") throws -> URL {
        let url = folder.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }
}

/// What the network answers for a name: the bridge's name leads to this computer unless a test says otherwise.
final class FakeNames: @unchecked Sendable {
    private let lock = NSLock()
    private var table: [String: [String]] = [BridgeNameCheck.host: ["127.0.0.1"]]
    var answers: [String: [String]] {
        get { lock.withLock { table } }
        set { lock.withLock { table = newValue } }
    }
    /// A router with DNS Rebind Protection: other names resolve, the bridge's does not.
    static let dropped = [BridgeNameCheck.controlHost: ["185.108.181.18"]]
}

/// A device that knows no file and no application: it answers "not found" to every command and records
/// what it was asked. Stands in for a token the app does not drive yet (spec/diagnostics.md §2).
final class ScriptedToken: CardTransport {
    let readerName = "Scripted token"
    private let lock = NSLock()
    private var commands: [Data] = []
    var sent: [Data] { lock.lock(); defer { lock.unlock() }; return commands }
    private(set) var disconnects = 0

    func transmit(_ apdu: Data) throws -> Data {
        lock.lock(); commands.append(apdu); lock.unlock()
        return Data([0x6A, 0x82])
    }

    func disconnect() { disconnects += 1 }
}

/// AppController wired to fakes, with every UI hook recorded.
final class ControllerHarness {
    let names = FakeNames()
    let monitor = FakeMonitor()
    let vault = FakeVault()
    let previewVault = FakeVault()
    let bridge = FakeBridge()
    let cardData: FakeCardData
    let signer = FakeSigner()
    let verifier = FakeVerifier()
    let settings: TestSettings
    let activity = TestActivityStore()
    let phoneStore: MemoryPhoneStore
    let phoneCentral = FakePhoneCentral()
    /// The stamp's own picture and the diagnostic log, in memory and in the test's folder: never the app's.
    let pictures = MemoryStampPictureStore()
    let diagnosticLog = DiagnosticLog()
    let diagnostics: AppDiagnostics
    let controller: AppController
    var toasts: [String] = []
    var actionToasts: [(text: String, button: String, action: () -> Void)] = []
    var pinRequests: [(request: PinRequest, answer: (PinEntry?) -> Void)] = []
    var confirmations: [(heading: String, body: String, answer: (Bool) -> Void)] = []
    var consents: [(request: ConsentRequest, answer: (ConsentAnswer) -> Void)] = []
    var stamps: [(item: SignItem, holder: String, origin: String?, answer: (PDFStampDecision) -> Void)] = []
    var approvals: [(heading: String, body: String, answer: (Bool) -> Void)] = []
    var presented = 0
    var revealed: [URL] = []
    var loginRequests: [(enabled: Bool, answer: (Bool) -> Void)] = []
    var stampCancelled = 0

    init(cards: Int = 1, settings: AppSettings = TestSettings.defaults, service: SigningService = SigningService(),
         activity seed: [ActivityItem] = [], documents: [ActivityItem] = [], vaultProblem: String? = nil,
         hooks: Bool = true, start: Bool = true, phones: [PhoneSignerPeer] = [],
         diagnosticsFile: URL? = nil,
         transport: @escaping (String?) throws -> CardTransport = { _ in throw CardError.noReader }) {
        cardData = Fixtures.cardData(max(cards, 1))
        phoneStore = MemoryPhoneStore(phones)
        let central = phoneCentral
        self.settings = TestSettings(settings)
        activity.activity = seed
        activity.documents = documents
        vault.problem = vaultProblem
        let logFile = diagnosticsFile ?? TestEnvironment.directory().appendingPathComponent("log/esemnbun-diagnostics.jsonl")
        diagnostics = AppDiagnostics(file: logFile, log: diagnosticLog)
        controller = AppController(service: service, vault: vault, previewVault: previewVault, monitor: monitor, transportFactory: transport,
                                   batchSigner: BatchSigningService(signer: signer, vault: vault),
                                   documentVerifier: verifier, cardData: cardData, activityStore: activity,
                                   settingsStore: self.settings, bridge: bridge,
                                   phoneStore: phoneStore, phoneCentral: { central.created += 1; return central },
                                   bridgeNameResolver: { [names] in names.answers[$0] },
                                   stampPictures: pictures, diagnostics: diagnostics)
        if hooks { installHooks() }
        guard start else { return }
        controller.start()
        if cards > 0 { insert(cards) }
    }

    /// Records every UI request instead of presenting dialogs (views install their own when `hooks` is false).
    func installHooks() {
        // Worker completions may outlive a test's window/harness. Match the real UI's weak ownership;
        // a disposed fixture denies an unanswered approval instead of dereferencing a dead owner.
        controller.toast = { [weak self] in self?.toasts.append($0) }
        controller.toastWithAction = { [weak self] text, button, action in self?.actionToasts.append((text, button, action)) }
        controller.askPIN = { [weak self] request, answer in
            guard let self else { answer(nil); return }; self.pinRequests.append((request, answer))
        }
        controller.askConfirm = { [weak self] heading, body, _, answer in
            guard let self else { answer(false); return }; self.confirmations.append((heading, body, answer))
        }
        controller.askConsent = { [weak self] request, answer in
            guard let self else { answer(.deny); return }; self.consents.append((request, answer))
        }
        controller.askAgentApproval = { [weak self] heading, body, _, answer in
            guard let self else { answer(false); return }; self.approvals.append((heading, body, answer))
        }
        controller.askStamp = { [weak self] item, holder, origin, answer in
            guard let self else { answer(.cancel); return {} }
            self.stamps.append((item, holder, origin, answer))
            return { [weak self] in self?.stampCancelled += 1 }
        }
        controller.presentWindow = { [weak self] in self?.presented += 1 }
        controller.reveal = { [weak self] in self?.revealed.append($0) }
        controller.configureLoginStartup = { [weak self] enabled, answer in
            guard let self else { answer(false); return }; self.loginRequests.append((enabled, answer))
        }
    }

    /// Starts monitoring and inserts the fixture cards.
    func start(cards: Int) {
        controller.start()
        if cards > 0 { insert(cards) }
    }

    func insert(_ count: Int, generation: Int = 1) {
        monitor.emit(Fixtures.snapshot(cards: count, generation: generation))
        GTKTest.pump()
    }

    /// Main-loop work from the controller's worker queues (vault, card, verification).
    @discardableResult
    func settle(until condition: () -> Bool = { false }, timeout: Double = 0.3) -> Bool {
        GTKTest.pump(until: condition, timeout: timeout)
    }
}

// MARK: - Phone as the card (PS-12)

/// The paired phones and this computer's key, in memory. `prepare` answers on the next main-loop turn, like
/// the keyring does.
final class MemoryPhoneStore: PhoneSignerPeerStoring, PhoneSignerKeyPreparing {
    private(set) var peers: [PhoneSignerPeer]
    private(set) var resets = 0
    private(set) var prepares = 0
    /// False: the keyring refuses, no key can be made.
    var available = true
    private var key: PhoneSignerIdentityKey?

    init(_ peers: [PhoneSignerPeer] = []) { self.peers = peers }

    func save(_ peers: [PhoneSignerPeer]) { self.peers = peers }
    func identity() -> PhoneSignerIdentityKey? { key }
    func reset() { peers = []; key = nil; resets += 1 }

    func prepare(_ completion: @escaping () -> Void) {
        prepares += 1
        if available, key == nil { key = PhoneSignerIdentityKey() }
        onMain(completion)
    }
}

/// Bluetooth that only records what it was asked.
final class FakePhoneCentral: PhoneSignerScanning {
    var radioChanged: ((PhoneSignerRadio) -> Void)?
    var connected: ((PhoneSignerCarrierLink, String) -> Void)?
    var created = 0
    private(set) var scanning = false
    private(set) var stops = 0
    private(set) var ignored: [String: TimeInterval] = [:]

    func start() {
        guard !scanning else { return }
        scanning = true
        radioChanged?(.ready)
    }

    func stop() {
        if scanning { stops += 1 }
        scanning = false
    }

    func resetDiscoveryBackoff() { ignored.removeAll() }
    func ignore(_ phone: String, for seconds: TimeInterval) { ignored[phone] = seconds }
}

extension Fixtures {
    /// A paired phone with a well-formed (random) key and, if asked, the card it announced last time.
    static func phone(_ name: String = "iPhone 13 Pro", certificate: Data? = nil) -> PhoneSignerPeer {
        PhoneSignerPeer(key: PhoneSignerIdentityKey().publicKey, name: name,
                        pairedAt: Date(timeIntervalSince1970: 1_780_000_000), certificate: certificate)
    }
}
