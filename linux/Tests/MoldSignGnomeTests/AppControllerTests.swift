import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// AppController flows with fake readers, vault, signer, verifier and bridge. Needs only the GLib main loop.
final class AppControllerTests: GnomeTestCase {
    private var harness: ControllerHarness!
    private var folder: URL!

    override func setUp() {
        super.setUp()
        L10n.language = "en"
        folder = TestEnvironment.directory()
    }

    override func tearDown() {
        harness?.controller.shutdown()
        harness = nil
        L10n.language = nil
        super.tearDown()
    }

    private func make(cards: Int = 1, settings: AppSettings = TestSettings.defaults, service: SigningService = SigningService(),
                      activity: [ActivityItem] = [], documents: [ActivityItem] = [], vaultProblem: String? = nil,
                      transport: @escaping (String?) throws -> CardTransport = { _ in throw CardError.noReader }) -> ControllerHarness {
        harness = ControllerHarness(cards: cards, settings: settings, service: service, activity: activity,
                                    documents: documents, vaultProblem: vaultProblem, transport: transport)
        return harness
    }

    private func pdf(_ name: String = "contract.pdf") throws -> URL { try Fixtures.file(in: folder, name: name, contents: "%PDF-1.4") }

    // MARK: - Readers and cards

    /// A Romanian identity card in the first reader, as the core reports it: nobody chose a country.
    private func makeRomanian(also moldovan: Bool = false) -> (harness: ControllerHarness, card: SigningService.CertificateSummary) {
        let h = make(cards: 0)
        let card = Fixtures.romanianCertificate()
        if moldovan { h.cardData.certificates[Fixtures.readers[1]] = h.cardData.certificates[Fixtures.readers[0]] }
        h.cardData.certificates[Fixtures.readers[0]] = card
        h.insert(moldovan ? 2 : 1)
        return (h, card)
    }

    private func notes() throws -> URL { try Fixtures.file(in: folder, name: "notes.txt", contents: "text") }

    // There is no profile to choose: the card in the reader says which card it is, and the queue follows it.
    func testTheCardInTheReaderDecidesWhatTheQueueOffersWithoutASetting() throws {
        let h = make(cards: 0)
        let c = h.controller
        c.addFiles([try pdf().path, try notes().path])
        let document = c.signItems[0].id, text = c.signItems[1].id
        c.setFormat(.xadesC, for: text)
        c.setStamp(PDFStampPlacement(), for: document)
        XCTAssertEqual(c.cardCountry, .moldova)
        XCTAssertEqual(c.signItems.map(\.format), [.padesT, .xadesC], "Without a card nothing is adjusted")

        let card = Fixtures.romanianCertificate()
        h.cardData.certificates[Fixtures.readers[0]] = card
        h.insert(1)
        XCTAssertEqual(c.certificate?.country, .romania)
        XCTAssertEqual(c.cardCountry, .romania)
        // The PDF keeps its signature inside the PDF and its stamp. The other file becomes the plain XAdES:
        // this card's signatures carry no timestamp.
        XCTAssertEqual(c.signItems.map(\.format), [.padesT, .xadesBES])
        XCTAssertEqual(c.signItems.map(\.signerCountry), [.romania, .romania])
        XCTAssertEqual(c.signItems[0].stamp?.country, .romania)
        for refused in [SignFormat.xadesT, .xadesC] {
            c.setFormat(refused, for: text)
            XCTAssertEqual(c.signItems[1].format, .xadesBES, "\(refused) needs the timestamp service")
            c.setFormat(refused, for: document)
            XCTAssertEqual(c.signItems[0].format, .padesT, "\(refused) needs the timestamp service")
        }
        c.setFormat(.xadesBES, for: document)
        XCTAssertEqual(c.signItems[0].format, .xadesBES)
        c.setFormat(.padesT, for: document)
        XCTAssertEqual(c.signItems[0].format, .padesT)
        // A file added while this card is on the page starts with what the card signs.
        c.addFiles([try Fixtures.file(in: folder, name: "annex.txt", contents: "text").path])
        XCTAssertEqual(c.signItems.map(\.format), [.padesT, .xadesBES, .xadesBES])
        c.remove(c.signItems[2].id)
        XCTAssertTrue(c.canSign, "Several documents are one batch for this card too")
        // In a reader, a read of its photo and handwritten signature can be tried.
        XCTAssertTrue(c.canReadRomanianImages())
        XCTAssertTrue(c.canReadRomanianImages(card.sha1Hex))
        // What this card does not offer is not offered for it. Nothing else in the app is switched off.
        XCTAssertNil(c.pinChangeTarget)
        XCTAssertFalse(c.canChangeCardPIN)
        XCTAssertTrue(c.offersPhone)
        c.setBridgeEnabled(true)
        XCTAssertEqual(h.bridge.starts, 1)
        XCTAssertEqual(c.bridgeState, .running)

        // A Moldovan card in its place: its choices are back and the stamp is a Moldovan stamp again.
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: "cert0")
        h.insert(1, generation: 2)
        XCTAssertEqual(c.certificate?.country, .moldova)
        XCTAssertEqual(c.cardCountry, .moldova)
        XCTAssertEqual(c.signItems.map(\.signerCountry), [.moldova, .moldova])
        XCTAssertEqual(c.signItems[0].stamp?.country, .moldova)
        XCTAssertEqual(c.signItems[0].stamp?.emblem, .coatOfArms, "The picture the person chose is kept for the card that shows it")
        XCTAssertEqual(c.signItems.map(\.format), [.padesT, .xadesBES], "What the person has is not changed back")
        c.setFormat(.xadesC, for: text)
        XCTAssertEqual(c.signItems[1].format, .xadesC)
        c.addFiles([try Fixtures.file(in: folder, name: "annex.txt", contents: "text").path])
        XCTAssertEqual(c.signItems[2].format, .xadesT, "A Moldovan card's file gets the timestamp as before")
        XCTAssertNotNil(c.pinChangeTarget)
        XCTAssertFalse(c.canReadRomanianImages())
        XCTAssertFalse(c.canReadRomanianImages(card.sha1Hex), "The card is not in a reader")
    }

    func testARomanianCardSignsABatchWithOneSixDigitPINThatCanBeSaved() throws {
        let (h, card) = makeRomanian()
        let c = h.controller
        c.addFiles([try pdf().path, try pdf("second.pdf").path, try notes().path])
        XCTAssertEqual(c.signItems.map(\.format), [.padesT, .padesT, .xadesBES])
        c.setFormat(.xadesC, for: c.signItems[2].id)
        XCTAssertEqual(c.signItems[2].format, .xadesBES, "A form that needs a timestamp is not taken for this card")
        // The first document waits at its end, so the step the page shows by then can be looked at.
        let reached = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        let held = Locked(false)
        h.signer.beforeSignReturns = {
            guard !held.value else { return }
            held.value = true
            reached.signal()
            _ = release.wait(timeout: .now() + 5)
        }
        defer { release.signal() }
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        let request = h.pinRequests[0].request
        XCTAssertEqual(request.country, .romania)
        XCTAssertNil(request.tokenPIN)
        XCTAssertTrue(request.canRemember, "The signing PIN is saved like a Moldovan card's PIN")
        XCTAssertEqual(request.holder, "IONESCU ANA")
        // Six digits as issued, 6 to 12 characters with letters and signs once the holder changed it.
        XCTAssertTrue(request.accepts("123456"))
        XCTAssertTrue(request.accepts("Semn#2027 ok"))
        XCTAssertFalse(request.accepts("1234"))
        XCTAssertFalse(request.accepts("Semn#"))
        XCTAssertFalse(request.accepts("Semn#2027 ok!"))
        XCTAssertTrue(request.purpose.contains("notes.txt → " + SignFormat.xadesBES.label))
        XCTAssertFalse(request.purpose.contains(SignFormat.xadesT.label))
        h.pinRequests[0].answer(PinEntry(pin: "123456", remember: true))
        XCTAssertEqual(reached.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(h.settle(until: { c.currentStep == .save }, timeout: 2), "The steps are shown for this card too")
        release.signal()
        // Every step the page is told to show from here to the end of the batch.
        var steps: [UIStep] = []
        XCTAssertTrue(h.settle(until: {
            if let step = c.currentStep { steps.append(step) }
            return !c.isSigning
        }, timeout: 3))
        // One entry for the whole batch, every document through the ordinary signer with this card.
        XCTAssertEqual(h.pinRequests.count, 1)
        XCTAssertEqual(h.signer.signed.map(\.file), ["contract.pdf", "second.pdf", "notes.txt"])
        XCTAssertEqual(h.signer.signed.map(\.pin), ["123456", "123456", "123456"])
        XCTAssertEqual(Set(h.signer.certificates.map(\.country)), [.romania])
        // No timestamp: the other file is signed as the plain XAdES and the page never names that step.
        XCTAssertEqual(h.signer.formats, [.padesT, .padesT, .xadesBES])
        XCTAssertTrue(h.signer.timestamped.isEmpty)
        XCTAssertFalse(steps.contains(.timestamp))
        XCTAssertEqual(c.lastSigned.map(\.lastPathComponent), ["contract-semnat.pdf", "second-semnat.pdf", "notes-semnat.xml"])
        XCTAssertTrue(c.signItems.isEmpty)
        XCTAssertNil(c.lastError)
        // The PIN is saved under the card's signing certificate and the card is a saved Romanian card.
        XCTAssertEqual(h.vault.saves.map(\.certID), [card.sha1Hex])
        XCTAssertTrue(c.hasStoredPIN)
        XCTAssertTrue(c.identityCards.isRomanian(card.sha1Hex))
        XCTAssertEqual(c.identityCards.index.cards.map(\.id), [card.sha1Hex])
        XCTAssertEqual(c.identityCards.index.cards.first?.pin, true)

        // The next batch asks only to confirm the saved PIN, in words that name no Moldovan authority.
        c.addFiles([try pdf("third.pdf").path])
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertEqual(h.pinRequests.count, 1)
        XCTAssertTrue(h.confirmations[0].body.contains("IONESCU ANA"))
        XCTAssertFalse(h.confirmations[0].body.contains("MDQSign"))
        h.confirmations[0].answer(true)
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.last?.pin, "123456")
        XCTAssertEqual(h.vault.saves.count, 1, "A stored PIN is not saved again")
    }

    func testAWrongOrBlockedRomanianSigningPINStopsTheBatchWithoutAnotherAttempt() throws {
        let (h, card) = makeRomanian()
        let c = h.controller
        h.vault.stored[card.sha1Hex] = "654321"
        h.signer.failures["contract.pdf"] = CardError.wrongPIN(remaining: 2)
        c.addFiles([try pdf().path, try pdf("second.pdf").path])
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        h.confirmations[0].answer(true)
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 1, "A wrong PIN is never retried, not for the next document either")
        XCTAssertEqual(h.vault.deleted, [card.sha1Hex])
        XCTAssertEqual(c.lastAttemptsLeft, 2)
        XCTAssertEqual(c.lastError?.message, L10n.text(.ui_incorrect_pin))
        XCTAssertEqual(c.signItems.count, 2)

        // Blocked: said plainly, without the Moldovan way of unblocking.
        h.signer.failures["contract.pdf"] = CardError.pinBlocked
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertEqual(h.pinRequests[0].request.country, .romania)
        XCTAssertEqual(h.pinRequests[0].request.attemptsLeft, 2)
        h.pinRequests[0].answer(PinEntry(pin: "000000", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 2)
        XCTAssertEqual(c.lastError?.message, L10n.text(.linux_pin_blocked))
        XCTAssertEqual(c.lastError?.recovery, "")
    }

    func testAHandwrittenSignatureStampBelongsToTheCardItWasReadFrom() throws {
        let h = make(cards: 0)
        let card = SigningService.CertificateSummary(eid: try ScriptedRomanianCard().certificate)
        h.cardData.certificates[Fixtures.readers[0]] = card
        h.insert(1)
        let c = h.controller
        c.identityCards.revealCei(try Fixtures.romanianImages(certificate: card.der))
        c.addFiles([try pdf().path, try notes().path])
        let document = c.signItems[0].id, text = c.signItems[1].id
        var ink = PDFStampPlacement(emblem: .none, showsAppName: false)
        ink.country = .romania
        ink.handwriting = .init(image: Data([1, 2, 3]), certificateSHA256: card.der.sha256(), holder: card.holder)
        XCTAssertTrue(ink.isHandwritten)

        c.setStamp(ink, for: document)
        XCTAssertNil(c.signItems[0].stamp, "Nobody said which card it was read from")
        c.setStamp(ink, for: document, handwritingFrom: String(repeating: "d", count: 40))
        XCTAssertNil(c.signItems[0].stamp, "Another card's handwriting")
        c.setStamp(ink, for: text, handwritingFrom: card.sha1Hex)
        XCTAssertNil(c.signItems[1].stamp, "Only a PDF shows a stamp")
        c.setStamp(ink, for: document, handwritingFrom: card.sha1Hex)
        XCTAssertEqual(c.signItems[0].stamp, ink)
        XCTAssertEqual(c.signItems[0].handwritingCard, card.sha1Hex)
        // Moved in the editor: still this card's signature.
        var moved = ink
        moved.x = 0.3
        c.setStamp(moved, for: document)
        XCTAssertEqual(c.signItems[0].stamp, moved)
        XCTAssertEqual(c.signItems[0].handwritingCard, card.sha1Hex)
        // It is one document's appearance: "apply to all" does not spread it.
        c.addFiles([try pdf("second.pdf").path])
        c.setStampForQueue(ink, madeOn: document)
        XCTAssertNil(c.signItems[2].stamp)
        c.remove(c.signItems[2].id)
        // The ordinary stamp replaces it like any other stamp.
        c.setStamp(PDFStampPlacement(), for: document)
        XCTAssertEqual(c.signItems[0].stamp?.isHandwritten, false)
        XCTAssertEqual(c.signItems[0].stamp?.country, .romania)
        XCTAssertNil(c.signItems[0].handwritingCard)
        c.setStamp(moved, for: document, handwritingFrom: card.sha1Hex)

        // Signed with the card it was read from.
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(nil)
        h.settle()
        XCTAssertEqual(c.signItems[0].stamp, moved, "Declining the PIN leaves the document as it was")

        // Another card in the reader: the handwriting is dropped, and cannot be put back for that card.
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate(sha1: "cert0")
        h.insert(1, generation: 2)
        XCTAssertEqual(c.cardCountry, .moldova)
        XCTAssertNil(c.signItems[0].stamp)
        XCTAssertNil(c.signItems[0].handwritingCard)
        c.setStamp(ink, for: document, handwritingFrom: card.sha1Hex)
        XCTAssertNil(c.signItems[0].stamp)
        c.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        XCTAssertEqual(h.pinRequests[1].request.country, .moldova)
        h.pinRequests[1].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.file), ["contract.pdf", "notes.txt"])
        XCTAssertTrue(h.signer.placements.isEmpty, "The Moldovan card signed without any stamp")
    }

    func testAMoldovanCardBesideARomanianOneKeepsTheBrowserAndThePINChange() throws {
        let (h, card) = makeRomanian(also: true)
        let c = h.controller
        c.setBridgeEnabled(true)
        c.selectCard(Fixtures.readers[0])
        XCTAssertEqual(c.certificate?.sha1Hex, card.sha1Hex)
        XCTAssertEqual(c.cardCountry, .romania)
        XCTAssertNil(c.pinChangeTarget)
        XCTAssertEqual(c.bridgeState, .running, "A Romanian card in a reader switches nothing off")

        // A page that names no card gets the Moldovan card, never the selected Romanian one.
        var decision: BridgeDecision?
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "cerere.pdf",
                                    format: "PAdES", pinIncluded: false)
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertEqual(h.consents[0].request.holder, "POPESCU ION")
        h.consents[0].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertEqual(h.pinRequests[0].request.country, .moldova)
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        guard case .allow(let pin, let certificate, nil)? = decision else { return XCTFail("Expected allow") }
        XCTAssertEqual(pin, "1234")
        XCTAssertEqual(certificate, "cert0", "The Moldovan card")
        h.bridge.onSignResult?(request, nil)

        // A page that names the Romanian card is refused before any consent or PIN.
        decision = nil
        var named = request
        named.certificateSHA1 = card.sha1Hex
        h.bridge.authorize?(named) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("A Romanian card is never given to a page") }
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertEqual(h.pinRequests.count, 1)

        // The other card: everything a Moldovan card has.
        c.selectCard(Fixtures.readers[1])
        XCTAssertEqual(c.cardCountry, .moldova)
        XCTAssertNotNil(c.pinChangeTarget)
        XCTAssertTrue(c.canReadRomanianImages(card.sha1Hex), "Its photo can be read without selecting it")
        XCTAssertFalse(c.canReadRomanianImages())
    }

    func testARomanianCardAloneIsNeverGivenToAPage() {
        let (h, _) = makeRomanian()
        h.controller.setBridgeEnabled(true)
        var decision: BridgeDecision?
        h.bridge.authorize?(BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "cerere.pdf",
                                          format: "PAdES", pinIncluded: false)) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Expected a refusal") }
        XCTAssertTrue(h.consents.isEmpty && h.pinRequests.isEmpty)
        XCTAssertFalse(h.controller.bridgeSigning)
    }

    /// The approval of a request from a local automation client says what this card makes: a signature in the
    /// PDF without a timestamp, not the PAdES-T of a Moldovan card.
    func testAnAutomationRequestForARomanianCardNamesNoTimestamp() throws {
        let (h, _) = makeRomanian()
        var finished = false
        h.controller.signAgentPDF(Data("%PDF-1.4".utf8), name: "agent.pdf", stagingURL: folder.appendingPathComponent("agent.pdf"),
                                  authorized: { true }, willSign: { XCTFail("No approval") }) { _ in finished = true }
        try XCTUnwrap(h.stamps.first).answer(.proceed(nil))
        let approval = try XCTUnwrap(h.approvals.first)
        XCTAssertTrue(approval.body.contains("agent.pdf"))
        XCTAssertTrue(approval.body.contains("IONESCU ANA"))
        XCTAssertFalse(approval.body.contains("PAdES-T"))
        let sentence = L10n.text(.ro_automation_approval).components(separatedBy: "\n")[0]
        XCTAssertTrue(approval.body.hasPrefix(sentence), approval.body)
        approval.answer(false)
        XCTAssertTrue(finished)

        // A Moldovan card's request reads as before.
        let moldovan = make()
        moldovan.controller.signAgentPDF(Data("%PDF-1.4".utf8), name: "agent.pdf", stagingURL: folder.appendingPathComponent("agent.pdf"),
                                         authorized: { true }, willSign: { XCTFail("No approval") }) { _ in }
        try XCTUnwrap(moldovan.stamps.first).answer(.proceed(nil))
        let usual = try XCTUnwrap(moldovan.approvals.first)
        XCTAssertTrue(usual.body.hasPrefix(L10n.text(.automation_mcp_approval).components(separatedBy: "\n")[0]), usual.body)
        usual.answer(false)
    }

    func testASavedPINForARomanianCardIsAskedAsItsSigningPIN() throws {
        let (h, card) = makeRomanian()
        let c = h.controller
        c.savePINForCard(c.selectedCard)
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertTrue(prompt.request.saveOnly)
        XCTAssertEqual(prompt.request.country, .romania)
        XCTAssertFalse(prompt.request.accepts("1234"))
        XCTAssertTrue(prompt.request.accepts("Semn#2027 ok"), "A signing PIN the holder changed is saved as it is")
        prompt.answer(PinEntry(pin: "123456", remember: true))
        XCTAssertTrue(h.settle(until: { h.vault.saves.count == 1 }, timeout: 3))
        XCTAssertEqual(h.vault.saves.map(\.certID), [card.sha1Hex])
        XCTAssertTrue(h.settle(until: { c.identityCards.isRomanian(card.sha1Hex) }, timeout: 3))
        XCTAssertEqual(c.identityCards.index.cards.first?.pin, true)
        // Away from the reader it is still a page of the wallet, drawn and opened as a Romanian card.
        h.monitor.emit(ReaderSnapshot(slots: []))
        h.settle()
        XCTAssertEqual(c.signingWallet.pages, [.saved(card.sha1Hex)])
        c.selectSigningPage(.saved(card.sha1Hex))
        XCTAssertEqual(c.cardCountry, .romania)
        XCTAssertFalse(c.canSign)
    }

    func testStartMonitorsReadersAndReportsKeyringProblem() {
        let h = make(cards: 2, vaultProblem: "Keyring locked")
        XCTAssertEqual(h.monitor.started, 1)
        XCTAssertTrue(h.settle(until: { h.controller.vaultProblem == "Keyring locked" }))
        XCTAssertEqual(h.controller.cards.count, 2)
        XCTAssertEqual(h.controller.selectedCard?.reader, Fixtures.readers[0])
        XCTAssertEqual(h.controller.certificate?.holder, "POPESCU ION")
        XCTAssertTrue(h.controller.status.canSign)
        XCTAssertEqual(h.controller.statusLight.light, .ready)
        XCTAssertTrue(h.controller.trayStatus.connected)
        XCTAssertEqual(h.controller.backgroundStatusText, h.controller.trayStatus.text)
        XCTAssertEqual(h.bridge.starts, 0, "The bridge stays off when the setting is off")
    }

    func testSelectingAnotherCardChangesTheSigningIdentityOnly() {
        let h = make(cards: 2)
        h.controller.selectCard(Fixtures.readers[1])
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        XCTAssertEqual(h.controller.certificate?.holder, "CIOBANU MARIA")
        h.controller.selectCard("missing reader")
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[1])
        let reads = h.cardData.reads.count
        h.controller.rereadCard(reader: Fixtures.readers[0])
        XCTAssertEqual(h.cardData.reads.count, reads + 1)
        h.controller.rereadCards()
        XCTAssertEqual(h.cardData.reads.count, reads + 3)
        h.controller.retryCard()
        XCTAssertEqual(h.cardData.reads.count, reads + 5)
    }

    func testEmptyReaderRetryPollsAndInsertionCanPresentTheWindow() {
        var settings = TestSettings.defaults
        settings.showOnCardInsertion = true
        let h = make(cards: 0, settings: settings)
        h.monitor.emit(ReaderSnapshot(slots: [.init(name: "Reader A 00 00", state: .empty, generation: 0)]))
        XCTAssertEqual(h.controller.status, .empty(reader: "Reader A 00 00"))
        h.controller.retryCard()
        XCTAssertEqual(h.monitor.refreshed, 1)
        h.insert(1)
        XCTAssertEqual(h.presented, 1)
        h.monitor.emit(ReaderSnapshot(slots: [], serviceAvailable: false))
        if case .error = h.controller.status {} else { XCTFail("PC/SC down must be an error") }
        h.monitor.emit(ReaderSnapshot(slots: [.init(name: "Reader A 00 00", state: .mute, generation: 1)]))
        if case .error = h.controller.status {} else { XCTFail("A mute card must be an error") }
        h.monitor.emit(ReaderSnapshot())
        XCTAssertEqual(h.controller.status, .noReader)
        XCTAssertFalse(h.controller.trayStatus.connected)
    }

    func testCardWithoutCertificateShowsTheReadProblem() {
        let h = make(cards: 0)
        h.cardData.certificates = [:]
        h.insert(1)
        XCTAssertEqual(h.controller.cards.first?.problem, "Card unavailable")
        if case .error(let message, _) = h.controller.status { XCTAssertEqual(message, "Card unavailable") } else { XCTFail() }
    }

    // MARK: - Document queue

    func testAddFilesSkipsMissingDuplicateAndFolderEntries() throws {
        let h = make()
        let first = try pdf(), second = try Fixtures.file(in: folder, name: "note.txt")
        h.controller.addFiles([first.path, second.path, first.path, folder.path, folder.appendingPathComponent("gone.pdf").path])
        XCTAssertEqual(h.controller.signItems.map(\.url.lastPathComponent), ["contract.pdf", "note.txt"])
        XCTAssertEqual(h.controller.signItems.map(\.format), [.padesT, .xadesT])
        h.controller.addFiles([first.path])
        XCTAssertEqual(h.controller.signItems.count, 2)
        let note = h.controller.signItems[1].id
        h.controller.setFormat(.xadesC, for: note)
        XCTAssertEqual(h.controller.signItems[1].format, .xadesC)
        h.controller.setStamp(PDFStampPlacement(page: 0), for: h.controller.signItems[0].id)
        XCTAssertNotNil(h.controller.signItems[0].stamp)
        h.controller.setFormat(.xadesBES, for: UUID())
        h.controller.remove(note)
        XCTAssertEqual(h.controller.signItems.count, 1)
        XCTAssertTrue(h.controller.canSign)
    }

    /// "Apply to all queued PDFs" with a place of its own on single pages: the document the stamp was made on
    /// keeps it as it is, a shorter document gets the pages it has, each at its place, and every document is
    /// signed with its own.
    func testAQueueWideStampWithItsOwnPlacesIsFittedToShorterDocumentsAndSignedWith() throws {
        let h = make()
        let four = try Fixtures.pdf(pages: 4, in: folder, name: "four.pdf")
        let three = try Fixtures.pdf(pages: 3, in: folder, name: "three.pdf")
        let one = try Fixtures.pdf(pages: 1, in: folder, name: "one.pdf")
        let note = try Fixtures.file(in: folder, name: "note.txt")
        h.controller.addFiles([four.path, three.path, one.path, note.path])
        XCTAssertEqual(h.controller.signItems.map(\.format), [.padesT, .padesT, .padesT, .xadesT])
        let source = h.controller.signItems[0].id
        // A stamp for the whole queue goes to every PDF, and so does "no stamp".
        h.controller.setStampForQueue(PDFStampPlacement(page: 0), madeOn: source)
        XCTAssertEqual(h.controller.signItems.map { $0.stamp != nil }, [true, true, true, false])
        h.controller.setStampForQueue(nil, madeOn: source)
        XCTAssertEqual(h.controller.signItems.map { $0.stamp != nil }, [false, false, false, false])

        let topLeft = PDFStampRect(x: 0, y: 0, width: 0.40, height: 0.113)
        let bottomRight = PDFStampRect(x: 0.60, y: 0.887, width: 0.40, height: 0.113)
        let middle = PDFStampRect(x: 0.30, y: 0.40, width: 0.40, height: 0.113)
        // Pages 1, 3 and 4 of the four-page document, as its editor saved it.
        let stamp = PDFStampPlacement(page: 3, otherPages: [0, 2], pagePlaces: [0: topLeft, 2: bottomRight, 3: middle])
            .bound(to: try Data(contentsOf: four))
        h.controller.setStamp(stamp, for: source)
        h.controller.setStampForQueue(stamp, madeOn: source)

        XCTAssertEqual(h.controller.signItems[0].stamp, stamp, "its own document keeps it, bound to its bytes")
        let shorter = try XCTUnwrap(h.controller.signItems[1].stamp)
        XCTAssertNil(shorter.documentSHA256, "another document is not bound to the first one's bytes")
        XCTAssertEqual(shorter.stampedPages(pageCount: 3).sorted(), [0, 2], "page 4 does not exist there")
        XCTAssertEqual(shorter.pagePlaces, [0: topLeft, 2: bottomRight], "pages 1 and 3 stand where they stood")
        XCTAssertEqual(shorter.place, stamp.place)
        let single = try XCTUnwrap(h.controller.signItems[2].stamp)
        XCTAssertEqual(single.stampedPages(pageCount: 1), [0])
        XCTAssertEqual(single.pagePlaces, [:], "one page has one place")
        XCTAssertEqual(single.place, topLeft, "page 1's")
        XCTAssertNil(h.controller.signItems[3].stamp, "a stamp belongs to a PDF signature")

        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        // Nothing changes under a batch that is being signed.
        h.controller.setStampForQueue(nil, madeOn: source)
        XCTAssertEqual(h.controller.signItems[1].stamp, shorter)
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.file), ["four.pdf", "three.pdf", "one.pdf", "note.txt"])
        XCTAssertEqual(h.signer.placements["four.pdf"], stamp)
        XCTAssertEqual(h.signer.placements["three.pdf"], shorter)
        XCTAssertEqual(h.signer.placements["one.pdf"], single)
        XCTAssertNil(h.signer.placements["note.txt"])
    }

    // MARK: - Signing

    func testSigningAsksForThePINAndRecordsEachResult() throws {
        let h = make()
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        let request = h.pinRequests[0].request
        XCTAssertEqual(request.holder, "POPESCU ION")
        XCTAssertTrue(request.purpose.contains("contract.pdf"))
        XCTAssertTrue(request.canRemember)
        XCTAssertNil(request.vaultProblem)
        XCTAssertEqual(h.presented, 1)
        XCTAssertFalse(h.controller.canSign)
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.pin), ["1234"])
        XCTAssertEqual(h.controller.lastSigned.map(\.lastPathComponent), ["contract-semnat.pdf"])
        XCTAssertTrue(h.controller.signItems.isEmpty)
        XCTAssertEqual(h.vault.saves.map(\.certID), ["cert0"])
        XCTAssertTrue(h.controller.hasStoredPIN)
        XCTAssertNil(h.controller.currentStep)
        XCTAssertEqual(h.controller.activity.first?.kind, .signed)
        XCTAssertEqual(h.controller.signedDocuments.count, 1)
        XCTAssertEqual(h.activity.documents.count, 1)
        XCTAssertEqual(h.actionToasts.count, 1)
        h.actionToasts[0].action()
        XCTAssertEqual(h.revealed.map(\.lastPathComponent), ["contract-semnat.pdf"])
    }

    func testStoredPINIsUsedOnlyAfterConfirmation() throws {
        let h = make()
        h.vault.stored["cert0"] = "4321"
        h.controller.addFiles([try pdf().path, try pdf("second.pdf").path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        XCTAssertTrue(h.confirmations[0].body.contains("POPESCU ION"))
        XCTAssertTrue(h.pinRequests.isEmpty)
        h.confirmations[0].answer(true)
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.pin), ["4321", "4321"])
        XCTAssertTrue(h.vault.saves.isEmpty, "A stored PIN is not saved again")
        XCTAssertTrue(h.toasts.contains { $0.contains("2") })
    }

    func testDecliningThePINOrConfirmationLeavesTheQueue() throws {
        let h = make()
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(nil)
        h.settle()
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertEqual(h.controller.signItems.count, 1)
        h.vault.stored["cert0"] = "4321"
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
        h.confirmations[0].answer(false)
        h.settle()
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    func testWrongPINStopsDeletesTheStoredPINAndShowsAttempts() throws {
        let h = make()
        h.signer.failures["contract.pdf"] = CardError.wrongPIN(remaining: 2)
        h.controller.addFiles([try pdf().path, try pdf("second.pdf").path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "0000", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 1, "A wrong PIN is never retried")
        XCTAssertEqual(h.controller.lastAttemptsLeft, 2)
        XCTAssertEqual(h.vault.deleted, ["cert0"])
        XCTAssertEqual(h.controller.lastError?.message, L10n.text(.ui_incorrect_pin))
        XCTAssertEqual(h.controller.signItems.first?.error, L10n.text(.ui_incorrect_pin))
        XCTAssertEqual(h.controller.activity.first?.kind, .failed)
        XCTAssertFalse(h.toasts.isEmpty)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        XCTAssertEqual(h.pinRequests[1].request.attemptsLeft, 2)
        h.pinRequests[1].answer(nil)
        h.controller.selectCard(Fixtures.readers[0])
        h.settle()
    }

    func testDocumentFailureContinuesTheBatchAndRetryTargetsOneItem() throws {
        let h = make()
        h.signer.failures["broken.pdf"] = CardError.signFailed("bad PDF")
        h.controller.addFiles([try pdf("broken.pdf").path, try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 2)
        XCTAssertEqual(h.controller.signItems.map(\.url.lastPathComponent), ["broken.pdf"])
        XCTAssertNotNil(h.controller.signItems[0].error)
        h.signer.failures = [:]
        h.controller.retry(h.controller.signItems[0].id)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        h.pinRequests[1].answer(PinEntry(pin: "1234", remember: false))
        XCTAssertTrue(h.settle(until: { h.controller.signItems.isEmpty }, timeout: 3))
        h.controller.retry(UUID())
    }

    func testBlockedStuckAndChangedCardsHaveTheirRecovery() throws {
        for (error, check) in [
            (CardError.pinBlocked as Error, { (h: ControllerHarness) in XCTAssertEqual(h.vault.deleted, ["cert0"]) }),
            (CardError.apduError(0x6985), { h in
                XCTAssertNil(h.controller.cards.first?.certificate)
                if case .error = h.controller.status {} else { XCTFail("A stuck card must show an error") }
            }),
            (CardError.cardChanged, { h in XCTAssertGreaterThan(h.cardData.reads.count, 1) }),
        ] {
            let h = make()
            h.signer.failures["contract.pdf"] = error
            h.controller.addFiles([try pdf().path])
            h.controller.signAll()
            XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
            h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
            XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
            check(h)
            XCTAssertNotNil(h.controller.lastError)
            h.controller.shutdown()
        }
    }

    func testUnavailableKeyringDisablesRememberingAndIsReported() throws {
        let h = make()
        h.vault.unavailable = "No Secret Service"
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertFalse(h.pinRequests[0].request.canRemember)
        XCTAssertEqual(h.pinRequests[0].request.vaultProblem, L10n.text(.linux_keyring_unavailable))
        XCTAssertEqual(h.controller.vaultProblem, L10n.text(.linux_keyring_unavailable))
        h.pinRequests[0].answer(nil)
    }

    func testSigningWithoutUIHooksEndsCleanly() throws {
        let h = make()
        h.controller.askPIN = nil
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }))
        h.vault.stored["cert0"] = "1234"
        h.controller.askConfirm = nil
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }))
        XCTAssertTrue(h.signer.signed.isEmpty)
    }

    // MARK: - Saved PINs

    func testForgettingPINsUpdatesCardsAndReportsFailures() {
        let h = make(cards: 2)
        h.vault.stored = ["cert0": "1", "cert1": "2"]
        h.controller.forgetPIN()
        XCTAssertTrue(h.settle(until: { h.vault.deleted == ["cert0"] && !h.toasts.isEmpty }))
        h.controller.forgetPIN(forCertificateID: "cert1")
        XCTAssertTrue(h.settle(until: { h.vault.deleted.count == 2 }))
        XCTAssertEqual(h.controller.selectedReaderName, Fixtures.readers[0], "Deleting another card's PIN keeps the selection")
        h.controller.forgetAllPINs()
        XCTAssertTrue(h.settle(until: { h.toasts.contains(L10n.text(.ui_the_saved_pins_were_deleted)) }))
        h.vault.deleteAllResult = false
        h.controller.forgetAllPINs()
        XCTAssertTrue(h.settle(until: { h.toasts.contains(L10n.text(.ui_the_pins_could_not_be_deleted)) }))
        XCTAssertFalse(h.controller.cards.contains(where: \.hasStoredPIN))
    }

    // MARK: - PIN change

    private typealias PINChangeCall = (current: String, new: String, reader: String, certificateDER: Data)

    /// Runs a change against a stand-in for the card and returns how the controller reported it.
    private func changePIN(_ h: ControllerHarness, target: AppController.PINChangeTarget? = nil,
                           current: String = "12345678", new: String = "87651234",
                           card: @escaping () throws -> CardPINStatus? = { CardPINStatus(triesLeft: 10, maxTries: 10) })
        -> (outcome: AppController.PINChangeOutcome?, sent: [PINChangeCall], steps: [PINChangeStep]) {
        var sent: [PINChangeCall] = [], steps: [PINChangeStep] = [], outcome: AppController.PINChangeOutcome?
        guard let target = target ?? h.controller.pinChangeTarget else {
            XCTFail("Expected a reader card for this test")
            return (nil, [], [])
        }
        // GTK coalesces renders. Hold the fake card on each step until the main loop has shown it.
        let rendered = DispatchSemaphore(value: 0)
        h.controller.pinChanger = { current, new, reader, certificateDER, progress in
            sent.append((current, new, reader, certificateDER))
            let deadline = DispatchTime.now() + 2
            _ = rendered.wait(timeout: deadline)
            progress(.changing(.signature))
            _ = rendered.wait(timeout: deadline)
            return try card()
        }
        let observer = h.controller.observe {
            guard let step = h.controller.pinChangeStep, step != steps.last else { return }
            steps.append(step)
            XCTAssertEqual(h.controller.signStatusLight.text, L10n.text(.ui_changing_pin))
            rendered.signal()
        }
        h.controller.changeCardPIN(for: target, current: current, new: new) { outcome = $0 }
        XCTAssertTrue(h.settle(until: { outcome != nil }, timeout: 3))
        h.controller.unobserve(observer)
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertNil(h.controller.pinChangeStep)
        return (outcome, sent, steps)
    }

    func testPINChangeGoesToTheSelectedCardAndReplacesItsSavedPIN() {
        let h = make(cards: 2)
        h.vault.stored = ["cert0": "12345678", "cert1": "55556666"]
        let run = changePIN(h)
        XCTAssertEqual(run.sent.count, 1)
        XCTAssertEqual(run.sent.first?.current, "12345678")
        XCTAssertEqual(run.sent.first?.new, "87651234")
        XCTAssertEqual(run.sent.first?.reader, Fixtures.readers[0])
        XCTAssertEqual(run.sent.first?.certificateDER, Fixtures.certificate().der)
        guard case .changed(let counters, let saved)? = run.outcome else { return XCTFail("\(String(describing: run.outcome))") }
        XCTAssertEqual(counters, CardPINStatus(triesLeft: 10, maxTries: 10))
        XCTAssertEqual(saved, .replace)
        XCTAssertEqual(h.vault.stored, ["cert0": "87651234", "cert1": "55556666"], "Only this card's saved PIN follows")
        XCTAssertEqual(h.bridge.forgotten, ["cert0"])
        XCTAssertEqual(run.steps, [.checkingCard, .changing(.signature)])
        XCTAssertEqual(ChangePINText.lines(run.outcome!),
                       [L10n.text(.pin_change_done), localized(.pin_change_attempts, "10", "10"), L10n.text(.pin_change_saved_replaced)])
    }

    func testPINChangeWithoutASavedPINSavesNothing() {
        let h = make()
        guard case .changed(_, let saved)? = changePIN(h).outcome else { return XCTFail() }
        XCTAssertEqual(saved, .keep)
        XCTAssertTrue(h.vault.stored.isEmpty)
    }

    func testPINChangeRejectsStaleSelectionInsertionOrCertificateBeforeAnyCardOrVaultWork() throws {
        let h = make(cards: 2)
        let original = try XCTUnwrap(h.controller.pinChangeTarget)
        h.vault.stored = ["cert0": "12345678"]
        func refused(_ target: AppController.PINChangeTarget) {
            let run = changePIN(h, target: target)
            guard case .unavailable? = run.outcome else { return XCTFail("Stale reader target accepted") }
            XCTAssertTrue(run.sent.isEmpty)
            XCTAssertTrue(run.steps.isEmpty)
            XCTAssertTrue(h.bridge.forgotten.isEmpty)
            XCTAssertTrue(h.vault.saves.isEmpty)
            XCTAssertTrue(h.vault.deleted.isEmpty)
        }
        h.controller.selectCard(Fixtures.readers[1])
        refused(original)
        h.controller.selectCard(Fixtures.readers[0])
        h.insert(2, generation: 2)
        refused(original)
        let reinserted = try XCTUnwrap(h.controller.pinChangeTarget)
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate("OTHER", sha1: "cert0")
        h.controller.rereadCard(reader: Fixtures.readers[0])
        refused(reinserted)
        let current = try XCTUnwrap(h.controller.pinChangeTarget)
        h.insert(0)
        refused(current)
        XCTAssertNil(h.controller.pinChangeTarget)
    }

    func testPINChangeRefusesPINsTheCardCannotTakeBeforeAnythingIsSent() {
        let h = make()
        for (current, new, expected) in [("12345678", "1234", PINChangeError.newPINFormat), ("123456", "87651234", .currentPINLength),
                                         ("12345678", "12345678", .newPINSameAsCurrent)] {
            let run = changePIN(h, current: current, new: new)
            XCTAssertTrue(run.sent.isEmpty)
            guard case .stopped(let error, .keep)? = run.outcome else { return XCTFail() }
            XCTAssertEqual(error, expected)
            XCTAssertFalse(ChangePINText.isFinal(run.outcome!))
        }
    }

    func testAStoppedPINChangeSaysHowFarItGotAndASavedPINFollowsThePINThatSigns() {
        let h = make()
        h.vault.stored = ["cert0": "12345678"]
        // Stopped before the PIN for signing: the saved PIN still signs.
        var run = changePIN(h) { throw PINChangeError.stopped(before: .main, changed: [.signature, .encryption]) }
        guard case .stopped(_, .keep)? = run.outcome else { return XCTFail() }
        XCTAssertEqual(h.vault.stored["cert0"], "12345678")
        XCTAssertEqual(ChangePINText.lines(run.outcome!), [L10n.text(.pin_change_interrupted), L10n.text(.pin_change_incomplete),
                                                           L10n.text(.pin_change_still_current)])
        XCTAssertFalse(ChangePINText.isFinal(run.outcome!))
        // No answer to the last change: nobody knows which PIN signs, so the saved one goes.
        run = changePIN(h) { throw PINChangeError.outcomeUnknown(at: .main, changed: [.signature, .encryption]) }
        guard case .stopped(_, .delete)? = run.outcome else { return XCTFail() }
        XCTAssertNil(h.vault.stored["cert0"])
        XCTAssertEqual(ChangePINText.lines(run.outcome!).suffix(2), [L10n.text(.pin_change_main_unknown), L10n.text(.pin_change_saved_deleted)])
        // A wrong current PIN changes nothing and is remembered for the next PIN dialog.
        run = changePIN(h) { throw PINChangeError.wrongPIN(remaining: 9) }
        XCTAssertEqual(h.controller.lastAttemptsLeft, 9)
        XCTAssertEqual(ChangePINText.lines(run.outcome!), [localized(.pin_change_wrong, "9")])
        // A blocked PIN ends the dialog; a missing card can be tried again.
        run = changePIN(h) { throw PINChangeError.blocked(at: .main, changed: []) }
        XCTAssertTrue(ChangePINText.isFinal(run.outcome!))
        run = changePIN(h) { throw CardError.noCard }
        guard case .failed? = run.outcome else { return XCTFail() }
        XCTAssertFalse(ChangePINText.isFinal(run.outcome!))
        XCTAssertEqual(run.sent.count, 1, "One command sequence per request")
    }

    // MARK: - Verification

    func testVerifyRecordsTheVerdictAndOriginalsCanBeAdded() throws {
        let h = make()
        let signed = try pdf("signed.pdf"), detached = try Fixtures.file(in: folder, name: "sig.xml")
        h.verifier.reports["signed.pdf"] = [Fixtures.report()]
        var incomplete = Fixtures.report(kind: "XAdES")
        incomplete.missingDetachedReferences = ["original.txt"]
        h.verifier.reports["sig.xml"] = [incomplete]
        h.controller.verify(path: signed.path)
        XCTAssertEqual(h.controller.verifyFile, signed)
        XCTAssertTrue(h.settle(until: { h.controller.verifyReports != nil }))
        XCTAssertEqual(h.controller.verifyReports?.count, 1)
        XCTAssertEqual(h.controller.activity.first?.kind, .verified)
        XCTAssertEqual(h.controller.activity.first?.ok, true)
        h.controller.verify(paths: [signed.path, detached.path])
        XCTAssertTrue(h.settle(until: { h.controller.verifiedDocuments.count == 2 }))
        h.controller.verifyOriginals(path: detached.path, companions: [signed])
        XCTAssertTrue(h.settle(until: { h.verifier.requests.last?.companions == ["signed.pdf"] && h.controller.verifyReports != nil }))
        XCTAssertEqual(h.controller.activity.first?.ok, false)
        h.controller.resetVerify()
        XCTAssertNil(h.controller.verifyFile)
        XCTAssertTrue(h.controller.verifiedDocuments.isEmpty)
    }

    func testInspectingADocumentNeedsAReadableFileAndCreatesNoHistory() throws {
        let h = make()
        let signed = try pdf("signed.pdf")
        h.verifier.reports["signed.pdf"] = [Fixtures.report()]
        var result: [SignatureReport]?? = .none
        h.controller.inspectDocument(path: signed.path) { result = .some($0) }
        XCTAssertTrue(h.settle(until: { result != nil }))
        XCTAssertEqual(result??.count, 1)
        result = .none
        h.controller.inspectDocument(path: folder.appendingPathComponent("gone.pdf").path) { result = .some($0) }
        XCTAssertTrue(h.settle(until: { result != nil }))
        XCTAssertNil(result!)
        XCTAssertTrue(h.controller.activity.isEmpty)
    }

    // MARK: - Browser bridge

    func testTheBridgeNameIsCheckedWhileTheBridgeRuns() {
        let h = make()
        // A router with DNS Rebind Protection: other names resolve, the bridge's does not.
        h.names.answers = FakeNames.dropped
        h.controller.setBridgeEnabled(true)
        XCTAssertTrue(GTKTest.pump(until: { h.controller.bridgeNameBlocked }), "Checked when the bridge starts")
        // A stopped bridge says nothing about browsers.
        h.controller.setBridgeEnabled(false)
        XCTAssertFalse(h.controller.bridgeNameBlocked)
        var answer: Bool?
        h.controller.checkBridgeName { answer = $0 }
        XCTAssertEqual(answer, false, "No lookup without a running bridge")
        // Offline: no name resolves, so nothing is known about the router.
        h.names.answers = [:]
        h.controller.setBridgeEnabled(true)
        answer = nil
        h.controller.checkBridgeName { answer = $0 }
        XCTAssertTrue(GTKTest.pump(until: { answer != nil }))
        XCTAssertEqual(answer, false)
        XCTAssertFalse(h.controller.bridgeNameBlocked)
        // The name answered with another computer's address is as useless to a browser as no answer.
        h.names.answers = [BridgeNameCheck.host: ["192.168.178.1"]]
        answer = nil
        h.controller.checkBridgeName { answer = $0 }
        XCTAssertTrue(GTKTest.pump(until: { answer != nil }))
        XCTAssertEqual(answer, true)
        // Ports taken by another program: that problem is reported, not this one.
        h.bridge.state = .portBusy
        XCTAssertFalse(h.controller.bridgeNameBlocked)
    }

    func testBridgeLifecycleFollowsTheSetting() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        XCTAssertEqual(h.bridge.starts, 1)
        XCTAssertTrue(h.controller.settings.bridgeEnabled)
        XCTAssertEqual(h.controller.bridgeState, .running)
        XCTAssertNotNil(h.bridge.authorize)
        h.controller.setLegacyDesktopClientEnabled(true)
        XCTAssertTrue(h.bridge.allowsLegacyDesktopClient)
        XCTAssertEqual(h.bridge.starts, 2)
        h.controller.setBrowserStampsEnabled(true)
        XCTAssertEqual(h.bridge.previewPDFEnabled?(), true)
        h.controller.setBridgeEnabled(false)
        XCTAssertEqual(h.controller.bridgeState, .stopped)
        h.controller.setLegacyDesktopClientEnabled(false)
        XCTAssertEqual(h.bridge.starts, 2)
    }

    func testExperimentalTokensFollowTheSetting() throws {
        let service = SigningService()
        let h = make(service: service)
        XCTAssertTrue(h.controller.settings.experimentalTokensEnabled)
        XCTAssertTrue(service.experimentalTokens)
        XCTAssertFalse(service.safeNetClientEnabled)
        XCTAssertFalse(service.cryptoMateClientEnabled)
        for json in ["{}", #"{"experimentalTokensEnabled":false,"safeNetClientEnabled":true,"cryptoMateClientEnabled":true}"#] {
            let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            XCTAssertEqual(settings.experimentalTokensEnabled, json == "{}")
            XCTAssertEqual(settings.nativeTokensEnabled, json == "{}")
            XCTAssertFalse(settings.safeNetClientEnabled)
            XCTAssertFalse(settings.cryptoMateClientEnabled)
        }
        h.controller.setExperimentalTokensEnabled(false)
        XCTAssertFalse(service.experimentalTokens)
        let saved = try JSONEncoder().encode(h.settings.value)
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: saved).experimentalTokensEnabled)
        h.controller.setExperimentalTokensEnabled(true)
        XCTAssertTrue(service.experimentalTokens)
    }

    func testSafeNetClientRequiresBothOptInsAndInvalidatesPriorPicker() throws {
        let service = SigningService()
        let h = make(service: service)
        h.controller.setExperimentalTokensEnabled(false)
        let choices = Fixtures.safeNetClientChoices
        h.cardData.multiple[Fixtures.readers[0]] = choices
        XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).safeNetClientEnabled)
        XCTAssertFalse(service.safeNetClientEnabled)
        h.controller.setSafeNetClientEnabled(true)
        XCTAssertFalse(service.safeNetClientEnabled)
        h.controller.setExperimentalTokensEnabled(true)
        XCTAssertTrue(h.controller.selectedCard?.availableCertificates.isEmpty == true)
        h.controller.setSafeNetClientEnabled(true)
        XCTAssertTrue(service.safeNetClientEnabled)
        XCTAssertTrue(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(h.settings.value)).safeNetClientEnabled)
        let slot = try XCTUnwrap(h.controller.selectedCard)
        XCTAssertEqual(slot.tokenFamily, .safeNetJava)
        h.controller.selectCertificate(choices[1].der, on: slot.key)
        XCTAssertEqual(h.controller.certificate, choices[1])
        h.controller.setExperimentalTokensEnabled(false)
        XCTAssertFalse(service.safeNetClientEnabled)
        XCTAssertFalse(h.controller.settings.safeNetClientEnabled)
        XCTAssertNil(h.controller.certificate)
        h.controller.setExperimentalTokensEnabled(true)
        XCTAssertFalse(service.safeNetClientEnabled)
        h.controller.setSafeNetClientEnabled(true)
        h.controller.selectCertificate(choices[1].der, on: slot.key)
        XCTAssertNil(h.controller.certificate, "Previous selection is invalid after changing token settings")
    }

    func testCryptoMateClientNeedsIndependentOptInAndRevocationInvalidatesThePicker() throws {
        let h = make()
        let service = h.controller.service
        h.controller.setExperimentalTokensEnabled(false)
        let choices = Fixtures.cryptoMateChoices
        h.cardData.multiple[Fixtures.readers[0]] = choices
        for json in ["{}", #"{"cryptoMateClientEnabled":true}"#,
                     #"{"experimentalTokensEnabled":true,"safeNetClientEnabled":true}"#] {
            XCTAssertFalse(try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8)).cryptoMateClientEnabled)
        }
        h.controller.setCryptoMateClientEnabled(true)
        XCTAssertFalse(service.cryptoMateClientEnabled)
        h.controller.setExperimentalTokensEnabled(true)
        h.controller.setSafeNetClientEnabled(true)
        XCTAssertFalse(service.cryptoMateClientEnabled)
        XCTAssertTrue(h.controller.selectedCard?.availableCertificates.isEmpty == true)
        XCTAssertTrue(h.controller.selectedCard?.problem?.contains(TokenFamily.cryptoMate64.displayName) == true)
        h.controller.setSafeNetClientEnabled(false)
        h.controller.setCryptoMateClientEnabled(true)
        XCTAssertTrue(service.cryptoMateClientEnabled)
        XCTAssertFalse(service.safeNetClientEnabled)
        let restored = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(h.settings.value))
        XCTAssertTrue(restored.cryptoMateClientEnabled)
        XCTAssertFalse(restored.safeNetClientEnabled)
        let card = try XCTUnwrap(h.controller.selectedCard)
        XCTAssertEqual(card.tokenFamily, .cryptoMate64)
        h.controller.selectCertificate(choices[1].der, on: card.key)
        XCTAssertEqual(h.controller.certificate, choices[1])
        h.controller.setCryptoMateClientEnabled(false)
        XCTAssertNil(h.controller.certificate)
        h.controller.setCryptoMateClientEnabled(true)
        h.controller.selectCertificate(choices[1].der, on: card.key)
        XCTAssertNil(h.controller.certificate, "The old picker may not select a credential after revocation")
        h.controller.setExperimentalTokensEnabled(false)
        XCTAssertFalse(h.controller.settings.cryptoMateClientEnabled)
        h.controller.setExperimentalTokensEnabled(true)
        XCTAssertFalse(service.cryptoMateClientEnabled)
    }

    func testSafeNetClientRevocationDuringPINPromptCannotBeUndoneByReenabling() throws {
        try checkRevokedPrompt(tokenHarness(Fixtures.safeNetClientChoices[0]), type: .safeNetClient)
    }

    func testCryptoMateClientRevocationDuringPINPromptCannotBeUndoneByReenabling() throws {
        try checkRevokedPrompt(tokenHarness(Fixtures.cryptoMateChoices[0]), type: .cryptoMateClient)
    }

    private func checkRevokedPrompt(_ h: ControllerHarness, type: PinRequest.TokenPIN) throws {
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.tokenPIN, type)
        let toggle = type == .cryptoMateClient ? h.controller.setCryptoMateClientEnabled : h.controller.setSafeNetClientEnabled
        toggle(false)
        toggle(true)
        prompt.answer(PinEntry(pin: "example A#1", remember: true))
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertTrue(h.signer.signed.isEmpty)
        XCTAssertTrue(h.vault.saves.isEmpty && h.vault.deleted.isEmpty)
    }

    func testSafeNetClientPINRejectionShowsNoInventedAttemptCountOrRetry() throws {
        try checkClientFailure(tokenHarness(Fixtures.safeNetClientChoices[0]), "SafeNet PIN rejected", .ui_incorrect_pin)
    }

    func testCryptoMatePINRejectionShowsNoInventedAttemptCountOrRetry() throws {
        try checkClientFailure(tokenHarness(Fixtures.cryptoMateChoices[0]), "CryptoMate64 PIN rejected", .ui_incorrect_pin)
    }

    func testCryptoMateUnknownPINOutcomeStopsWithoutRetry() throws {
        try checkClientFailure(tokenHarness(Fixtures.cryptoMateChoices[0]), "CryptoMate64 PIN outcome unknown.", .token_epass_pin_unknown)
    }

    private func checkClientFailure(_ h: ControllerHarness, _ failure: String, _ message: L10n.Key) throws {
        h.signer.failures["contract.pdf"] = CardError.signFailed(failure)
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        try XCTUnwrap(h.pinRequests.first).answer(PinEntry(pin: "sample C#9", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.count, 1)
        XCTAssertEqual(h.pinRequests.count, 1)
        XCTAssertEqual(h.controller.lastError?.message, L10n.text(message))
        XCTAssertEqual(h.controller.lastError?.recovery, "")
        XCTAssertNil(h.controller.lastAttemptsLeft)
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.deleted, [try XCTUnwrap(h.controller.certificate?.linuxPINCredentialID)])
    }

    private func tokenHarness(_ cert: SigningService.CertificateSummary = Fixtures.certificate(sha1: "token", isEPass2003: true)) -> ControllerHarness {
        let h = make()
        h.cardData.certificates[Fixtures.readers[0]] = cert
        h.cardData.stored.insert(cert.sha1Hex)
        h.vault.stored[cert.sha1Hex] = "stale"
        h.controller.rereadCards()
        if cert.isSafeNetClient { h.controller.setSafeNetClientEnabled(true) }
        if cert.isCryptoMateClient { h.controller.setCryptoMateClientEnabled(true) }
        return h
    }

    func testEPass2003OffersPINStorageAndStopsBatchOnUnknownResult() throws {
        try checkTokenBatch(tokenHarness(), type: .ePass2003, error: "ePass2003 PIN outcome unknown.",
                            firstPIN: "Example A#9", secondPIN: "New A#9")
    }

    func testSafeNetUserPINStopsBatchOnUnknownResultAndClearsOnlyItsAccount() throws {
        try checkTokenBatch(tokenHarness(Fixtures.safeNetChoices[0]), type: .safeNetUser, error: "SafeNet PIN outcome unknown.",
                            firstPIN: "012345678910", secondPIN: "543210")
    }

    private func checkTokenBatch(_ h: ControllerHarness, type: PinRequest.TokenPIN, error: String,
                                 firstPIN: String, secondPIN: String) throws {
        XCTAssertFalse(h.controller.hasStoredPIN)
        XCTAssertEqual(h.controller.pinChangeTarget?.family, h.controller.certificate?.tokenFamily)
        XCTAssertNil(h.controller.signingWallet.selected?.account)
        h.controller.saveCurrentPIN()
        XCTAssertTrue(h.pinRequests.isEmpty)
        h.signer.failures["contract.pdf"] = CardError.signFailed(error)
        h.controller.addFiles([try pdf().path, try pdf("second.pdf").path])
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.tokenPIN, type)
        XCTAssertTrue(prompt.request.canRemember)
        XCTAssertFalse(prompt.request.accepts("abc"))
        XCTAssertFalse(prompt.request.accepts("Ș12345"))
        XCTAssertFalse(prompt.request.accepts(String(repeating: "x", count: 17)))
        prompt.answer(PinEntry(pin: firstPIN, remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.controller.lastError?.message, L10n.text(.token_epass_pin_unknown))
        XCTAssertEqual(h.signer.signed.map(\.file), ["contract.pdf"])
        XCTAssertEqual(h.signer.signed.map(\.pin), [firstPIN])
        XCTAssertEqual(h.signer.certificates, [try XCTUnwrap(h.controller.certificate)])
        XCTAssertEqual(h.controller.signItems.count, 2)
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertEqual(h.vault.deleted, [try XCTUnwrap(h.controller.certificate?.savedPINCredentialID)])
        XCTAssertEqual(h.vault.stored[h.controller.certificate!.sha1Hex], "stale", "An eID-format account never receives a token PIN")
        XCTAssertTrue(h.confirmations.isEmpty)

        h.signer.failures.removeAll()
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        try XCTUnwrap(h.pinRequests.last).answer(PinEntry(pin: secondPIN, remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.signed.map(\.pin), [firstPIN, secondPIN, secondPIN])
        XCTAssertEqual(h.vault.saves.map(\.certID), [try XCTUnwrap(h.controller.certificate?.savedPINCredentialID)])
        XCTAssertTrue(h.controller.hasStoredPIN)
        XCTAssertEqual(h.controller.identityCards.tokenPINs.count, 1)
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testEPass2003BridgeNeedsLocalConsentAndClearsOnlyTheTokenAccount() throws {
        try checkTokenBridge(tokenHarness(), type: .ePass2003, input: "Test#A")
    }

    func testSafeNetBridgeAlwaysRequiresConsentAndNativePIN() throws {
        try checkTokenBridge(tokenHarness(Fixtures.safeNetChoices[1]), type: .safeNetSignature, input: "0123456789")
    }

    func testSafeNetClientBridgeAlwaysRequiresConsentAndNativePIN() throws {
        try checkTokenBridge(tokenHarness(Fixtures.safeNetClientChoices[1]), type: .safeNetClient, input: "sample A#9")
    }

    func testCryptoMateClientBridgeAlwaysRequiresConsentAndNativePIN() throws {
        try checkTokenBridge(tokenHarness(Fixtures.cryptoMateChoices[1]), type: .cryptoMateClient, input: "sample B#9")
    }

    func testCryptoMateBridgeRefusesBatchesAndInvalidatesConsentOnRevocation() throws {
        let cert = Fixtures.cryptoMateChoices[0]
        let h = tokenHarness(cert)
        h.controller.setBridgeEnabled(true)
        func request(_ names: [String]) -> BridgeRequest {
            var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signFile, documentName: names.first,
                                        documentNames: names, format: "XAdES-T", pinIncluded: true, isCryptoMateClient: true)
            request.certificateSHA1 = cert.sha1Hex
            request.tokenCertificateDER = cert.der
            request.tokenReader = h.controller.selectedCard?.reader
            return request
        }
        var decision: BridgeDecision?
        h.bridge.authorize?(request(["first.pdf", "second.pdf"])) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("A batch requires more than one PIN") }
        XCTAssertTrue(h.consents.isEmpty)
        decision = nil
        h.bridge.authorize?(request(["first.pdf"])) { decision = $0 }
        let consent = try XCTUnwrap(h.consents.first)
        h.controller.setCryptoMateClientEnabled(false)
        h.controller.setCryptoMateClientEnabled(true)
        consent.answer(.sign)
        guard case .deny? = decision else { return XCTFail("Stale grant") }
        XCTAssertTrue(h.pinRequests.isEmpty)
    }

    private func checkTokenBridge(_ h: ControllerHarness, type: PinRequest.TokenPIN, input: String) throws {
        h.controller.setBridgeEnabled(true)
        var decision: BridgeDecision?
        var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "request.pdf",
                                    format: "PAdES", pinIncluded: true)
        request.certificateSHA1 = h.controller.certificate?.sha1Hex
        request.tokenCertificateDER = h.controller.certificate?.der
        request.tokenReader = h.controller.selectedCard?.reader
        let token = try XCTUnwrap(h.controller.certificate)
        request.isEPass2003 = token.isEPass2003
        request.isIDPrime = token.isIDPrime
        request.isSafeNetClient = token.isSafeNetClient
        request.isCryptoMateClient = token.isCryptoMateClient
        request.usesSignaturePIN = token.usesSignaturePIN
        request.requiresNativePIN = true
        h.bridge.authorize?(request) { decision = $0 }
        let consent = try XCTUnwrap(h.consents.first)
        XCTAssertNil(consent.request.trustOrigin)
        XCTAssertFalse(consent.request.usesPagePIN)
        XCTAssertFalse(consent.request.hasStoredPIN)
        consent.answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.tokenPIN, type)
        XCTAssertTrue(prompt.request.fromBrowser)
        prompt.answer(PinEntry(pin: input, remember: true))
        guard case .allow(let pin, let certificate, nil)? = decision else { return XCTFail("Expected native approval") }
        XCTAssertEqual(pin, input)
        XCTAssertEqual(certificate, h.controller.certificate?.sha1Hex)
        h.bridge.onSignResult?(request, CardError.wrongPIN(remaining: 2))
        if let credentialID = token.linuxPINCredentialID {
            XCTAssertTrue(h.settle(until: { h.vault.deleted.contains(credentialID) }))
            XCTAssertEqual(h.vault.deleted, [credentialID])
        } else { XCTAssertTrue(h.vault.deleted.isEmpty) }
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2, "The same origin needs fresh consent for every token request")
        try XCTUnwrap(h.consents.last).answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        try XCTUnwrap(h.pinRequests.last).answer(nil)
        guard case .deny? = decision else { return XCTFail("Cancelled") }
        decision = nil
        h.bridge.authorize?(BridgeRequest(origin: request.origin, operation: .signPDF, documentName: "next.pdf",
                                          format: "PAdES", pinIncluded: true)) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Require a locally bound token identity") }
        h.cardData.certificates[Fixtures.readers[0]] = Fixtures.certificate()
        h.controller.rereadCards()
        let eid = BridgeRequest(origin: request.origin, operation: .signPDF, documentName: "eid.pdf",
                                format: "PAdES", pinIncluded: true)
        h.bridge.authorize?(eid) { decision = $0 }
        XCTAssertEqual(h.consents.count, 3, "Token requests must never grant a trust window for the eID")
        h.consents.last?.answer(.signAndTrust)
        h.bridge.onSignResult?(eid, nil)
        h.cardData.certificates[Fixtures.readers[0]] = token
        h.controller.rereadCards()
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 4, "An eID trust window must never carry over to the token")
        h.consents.last?.answer(.deny)
        guard case .deny? = decision else { return XCTFail("Trusted origin still needs consent") }
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
    }

    func testEPass2003MultipleCertificatesRequireSelectionAndKeepExactDERUntilRemoval() throws {
        let h = make()
        let choices = Fixtures.tokenChoices
        h.cardData.multiple[Fixtures.readers[0]] = choices
        h.controller.rereadCards()
        let card = try XCTUnwrap(h.controller.selectedCard)
        let file = try pdf()
        h.controller.addFiles([file.path])
        XCTAssertEqual(h.controller.status, .chooseCertificate(reader: card.reader))
        XCTAssertNil(h.controller.certificate)
        h.controller.signAll()
        XCTAssertTrue(h.pinRequests.isEmpty)
        var rejected = false
        h.controller.signAgentPDF(Data(), name: "agent.pdf", stagingURL: file, authorized: { true },
                                  willSign: { XCTFail("No certificate selected") }) { result in
            if case .failure = result { rejected = true }
        }
        XCTAssertTrue(rejected)
        XCTAssertTrue(h.stamps.isEmpty)
        h.controller.selectCertificate(Data("unlisted".utf8), on: card.key)
        XCTAssertFalse(h.controller.canSign)
        h.controller.selectCertificate(choices[1].der, on: card.key)
        XCTAssertTrue(h.controller.canSign)
        h.controller.signAll()
        h.controller.selectCertificate(choices[0].der, on: card.key)
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.certificateFingerprint?.lowercased(), choices[1].der.sha256().hexString.lowercased())
        prompt.answer(PinEntry(pin: "Test#A", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.certificates, [choices[1]])
        XCTAssertEqual(h.signer.signed.first?.reader, card.reader)
        XCTAssertEqual(h.controller.certificate, choices[1])
        h.insert(1, generation: 2)
        h.controller.selectCertificate(choices[1].der, on: card.key)
        XCTAssertNil(h.controller.certificate, "Reinsertion invalidates the old picker")
        h.cardData.multiple[card.reader] = [choices[0]]
        h.controller.rereadCards()
        XCTAssertEqual(h.controller.certificate, choices[0])
    }

    func testEPass2003BrowserBindsReaderAndDERWithoutChangingTheWallet() throws {
        try checkTokenBrowserBinding(choices: Fixtures.tokenChoices, input: "Test#A")
    }

    func testSafeNetBrowserBindsReaderFamilyKeyAndPINTypeWithoutChangingTheWallet() throws {
        try checkTokenBrowserBinding(choices: Fixtures.safeNetChoices, input: "012345")
    }

    func testSafeNetClientBrowserCannotUseNativeDriverConsent() throws {
        try checkTokenBrowserBinding(choices: Fixtures.safeNetClientChoices, input: "sample B#9")
    }

    func testCryptoMateBrowserCannotUseSafeNetClientConsent() throws {
        try checkTokenBrowserBinding(choices: Fixtures.cryptoMateChoices, input: "sample C#9")
    }

    private func checkTokenBrowserBinding(choices: [SigningService.CertificateSummary], input: String) throws {
        let h = make()
        h.cardData.multiple[Fixtures.readers[0]] = choices
        h.controller.rereadCards()
        if choices[1].isSafeNetClient || choices[1].isCryptoMateClient { h.controller.setSafeNetClientEnabled(true) }
        if choices[1].isCryptoMateClient { h.controller.setCryptoMateClientEnabled(true) }
        let card = try XCTUnwrap(h.controller.selectedCard)
        h.controller.selectCertificate(choices[0].der, on: card.key)
        h.controller.setBridgeEnabled(true)
        var request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "request.pdf",
                                    format: "PAdES", pinIncluded: true)
        request.isEPass2003 = choices[1].isEPass2003
        request.isIDPrime = choices[1].isIDPrime
        request.isSafeNetClient = choices[1].isSafeNetClient
        request.isCryptoMateClient = choices[1].isCryptoMateClient
        request.usesSignaturePIN = choices[1].usesSignaturePIN
        request.requiresNativePIN = true
        request.certificateSHA1 = choices[1].sha1Hex
        request.tokenCertificateDER = choices[1].der
        request.tokenReader = Fixtures.readers[1]
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Wrong reader") }
        request.tokenReader = card.reader
        request.tokenCertificateDER = choices[0].der
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Wrong certificate") }
        request.tokenCertificateDER = choices[1].der
        var wrongFamily = request
        wrongFamily.isCryptoMateClient = false
        wrongFamily.isSafeNetClient = choices[1].isCryptoMateClient
        wrongFamily.isEPass2003 = choices[1].isIDPrime
        wrongFamily.isIDPrime = !choices[1].isIDPrime && !choices[1].isCryptoMateClient
        decision = nil
        h.bridge.authorize?(wrongFamily) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Wrong token family") }
        var wrongPIN = request
        wrongPIN.usesSignaturePIN.toggle()
        decision = nil
        h.bridge.authorize?(wrongPIN) { decision = $0 }
        guard case .deny? = decision else { return XCTFail("Wrong PIN type") }
        XCTAssertTrue(h.consents.isEmpty)
        h.bridge.authorize?(request) { decision = $0 }
        let consent = try XCTUnwrap(h.consents.first)
        XCTAssertEqual(consent.request.request.tokenCertificateDER, choices[1].der, "The prompt shows its fingerprint")
        consent.answer(.sign)
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.certificateFingerprint?.lowercased(), choices[1].der.sha256().hexString.lowercased())
        XCTAssertEqual(prompt.request.tokenPIN, PinRequest.TokenPIN(choices[1]))
        prompt.answer(PinEntry(pin: input, remember: false))
        guard case .allow(_, let sha, nil)? = decision else { return XCTFail("Expected native approval") }
        XCTAssertEqual(sha, choices[1].sha1Hex)
        h.bridge.onSignResult?(request, nil)
        XCTAssertEqual(h.controller.certificate, choices[0])
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        try XCTUnwrap(h.consents.last).answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        h.insert(1, generation: 2)
        try XCTUnwrap(h.pinRequests.last).answer(PinEntry(pin: input, remember: false))
        guard case .deny? = decision else { return XCTFail("Changed insertion invalidates consent") }
    }

    func testSafeNetSignaturePINDisallowsLocalAndAgentBatchesBeforeAnyPINRequest() throws {
        try checkSingleDocumentOnly(Fixtures.safeNetChoices[1], type: .safeNetSignature)
    }

    func testSafeNetClientAllowsOnlyOneDocumentPerPIN() throws {
        try checkSingleDocumentOnly(Fixtures.safeNetClientChoices[1], type: .safeNetClient)
    }

    func testCryptoMateClientAllowsOnlyOneDocumentPerPIN() throws {
        try checkSingleDocumentOnly(Fixtures.cryptoMateChoices[1], type: .cryptoMateClient)
    }

    private func checkSingleDocumentOnly(_ cert: SigningService.CertificateSummary, type: PinRequest.TokenPIN) throws {
        let h = tokenHarness(cert)
        h.controller.addFiles([try pdf().path, try pdf("second.pdf").path])
        XCTAssertTrue(h.controller.needsSingleDocument)
        XCTAssertFalse(h.controller.canSign)
        h.controller.signAll()
        XCTAssertFalse(h.controller.isSigning)
        var rejected = false
        h.controller.askAgentBatch = { _, _, _, _, _ in XCTFail("No batch review for this key"); return {} }
        h.controller.signAgentBatch(agentPDFs(), folder: folder, client: "Editor", authorized: { true },
                                    willSign: { XCTFail("No batch signing for this key") }, mayStart: { true },
                                    save: { _, _ in XCTFail("Unexpected output") }) { rejected = $0 != nil }
        XCTAssertTrue(rejected)
        XCTAssertEqual(h.toasts.last, L10n.text(.token_safenet_signature_pin_single))
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.signer.signed.isEmpty)

        h.controller.remove(try XCTUnwrap(h.controller.signItems.last).id)
        XCTAssertTrue(h.controller.canSign)
        h.controller.signAll()
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.tokenPIN, type)
        prompt.answer(PinEntry(pin: "0123", remember: true))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        XCTAssertEqual(h.signer.certificates, [cert])
        h.controller.addFiles([try pdf("next.pdf").path])
        h.controller.signAll()
        if cert.supportsLinuxSavedPIN {
            XCTAssertTrue(h.settle(until: { h.confirmations.count == 1 }))
            XCTAssertEqual(h.pinRequests.count, 1)
            if cert.isIDPrime { XCTAssertTrue(h.confirmations[0].body.contains(L10n.text(.token_safenet_signature_pin_hint))) }
            h.confirmations[0].answer(false)
            XCTAssertEqual(h.vault.saves.map(\.certID), [try XCTUnwrap(cert.linuxPINCredentialID)])
            XCTAssertTrue(h.vault.deleted.isEmpty)
        } else {
            XCTAssertEqual(h.pinRequests.count, 2)
            try XCTUnwrap(h.pinRequests.last).answer(nil)
            XCTAssertTrue(h.vault.saves.isEmpty && h.vault.deleted.isEmpty)
        }
        XCTAssertEqual(h.signer.certificates, [cert], "A second operation needs its own approval")
        XCTAssertTrue(h.controller.identityCards.index.cards.isEmpty)
    }

    func testEPass2003MCPApprovalRequiresAFreshTokenPIN() throws {
        try checkMCPPIN(choices: Fixtures.tokenChoices, type: .ePass2003)
    }

    func testSafeNetMCPApprovalRequiresAFreshSignaturePIN() throws {
        try checkMCPPIN(choices: Fixtures.safeNetChoices, type: .safeNetSignature)
    }

    func testSafeNetClientMCPApprovalRequiresAFreshTokenPIN() throws {
        try checkMCPPIN(choices: Fixtures.safeNetClientChoices, type: .safeNetClient)
    }

    func testCryptoMateClientMCPApprovalRequiresAFreshTokenPIN() throws {
        try checkMCPPIN(choices: Fixtures.cryptoMateChoices, type: .cryptoMateClient)
    }

    private func checkMCPPIN(choices: [SigningService.CertificateSummary], type: PinRequest.TokenPIN) throws {
        let h = tokenHarness(choices[1])
        h.cardData.multiple[Fixtures.readers[0]] = choices
        h.controller.rereadCards()
        let card = try XCTUnwrap(h.controller.selectedCard)
        h.controller.selectCertificate(choices[1].der, on: card.key)
        var started = false
        var result: Result<Data, Error>?
        h.controller.signAgentPDF(Data("%PDF-1.4".utf8), name: "example.pdf", stagingURL: folder.appendingPathComponent("example.pdf"),
                                  authorized: { true }, willSign: { started = true }, completion: { result = $0 })
        try XCTUnwrap(h.stamps.first).answer(.proceed(nil))
        let approval = try XCTUnwrap(h.approvals.first)
        XCTAssertTrue(approval.body.contains(Format.fingerprint(choices[1].der.sha256().hexString)))
        XCTAssertTrue(approval.body.contains(card.approvalIdentity(choices[1])))
        approval.answer(true)
        XCTAssertTrue(h.settle(until: { !h.pinRequests.isEmpty }))
        let prompt = try XCTUnwrap(h.pinRequests.first)
        XCTAssertEqual(prompt.request.tokenPIN, type)
        XCTAssertEqual(prompt.request.certificateFingerprint?.lowercased(), choices[1].der.sha256().hexString.lowercased())
        XCTAssertTrue(prompt.request.canRemember)
        prompt.answer(nil)
        XCTAssertFalse(started)
        guard case .failure? = result else { return XCTFail("Cancelled PIN must cancel the request") }
        XCTAssertTrue(h.vault.deleted.isEmpty && h.vault.saves.isEmpty)
    }

    func testBrowserRequestNeedsConsentThenAPINAndMarksSigning() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        var decision: BridgeDecision?
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "cerere.pdf",
                                    format: "PAdES", pinIncluded: false)
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertEqual(h.consents[0].request.originHost, "msign.gov.md")
        XCTAssertEqual(h.consents[0].request.holder, "POPESCU ION")
        h.consents[0].answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        XCTAssertTrue(h.pinRequests[0].request.purpose.contains("msign.gov.md · cerere.pdf"))
        XCTAssertTrue(h.pinRequests[0].request.fromBrowser)
        XCTAssertFalse(h.pinRequests[0].request.canRemember)
        h.pinRequests[0].answer(PinEntry(pin: "1234", remember: false))
        guard case .allow(let pin, let certificate, nil)? = decision else { return XCTFail("Expected allow") }
        XCTAssertEqual(pin, "1234")
        XCTAssertEqual(certificate, "cert0")
        XCTAssertTrue(h.controller.bridgeSigning)
        XCTAssertEqual(h.controller.statusLight.light, .busy)
        h.bridge.onSignResult?(request, nil)
        XCTAssertFalse(h.controller.bridgeSigning)
        XCTAssertEqual(h.controller.activity.first?.kind, .bridge)
        // The same page still needs consent before the next PIN prompt.
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2)
        XCTAssertEqual(h.pinRequests.count, 1)
        h.consents.last?.answer(.sign)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        XCTAssertTrue(h.pinRequests[1].request.fromBrowser)
        h.pinRequests[1].answer(nil)
        guard case .deny? = decision else { return XCTFail("Closing the PIN prompt should deny the request") }
        // A PIN supplied by the page replaces only the PIN prompt.
        decision = nil
        h.bridge.authorize?(BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: nil,
                                          format: "XAdES-T", pinIncluded: true)) { decision = $0 }
        XCTAssertEqual(h.consents.count, 3)
        XCTAssertNil(decision)
        h.consents.last?.answer(.sign)
        guard case .allow(nil, _, nil)? = decision else { return XCTFail("Expected allow without a PIN") }
    }

    func testTemporarySiteTrustDoesNotStoreTypedPINAndCancellationRevokesIt() throws {
        let h = make()
        h.controller.setBridgeEnabled(true)
        let origin = "https://msign.gov.md"
        let request = BridgeRequest(origin: origin, operation: .signData, documentName: "a.pdf",
                                    format: "PAdES", pinIncluded: false)
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        let consent = try XCTUnwrap(h.consents.first)
        XCTAssertEqual(consent.request.trustOrigin, origin)
        consent.answer(.signAndTrust)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        let first = try XCTUnwrap(h.pinRequests.first)
        XCTAssertTrue(first.request.purpose.contains("msign.gov.md"))
        XCTAssertFalse(first.request.canRemember)
        first.answer(PinEntry(pin: "1234", remember: false))
        guard case .allow(let pin, let id, nil)? = decision else { return XCTFail("Expected the typed PIN") }
        XCTAssertEqual(pin, "1234")
        XCTAssertEqual(id, "cert0")
        h.bridge.onSignResult?(request, nil)

        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }))
        let repeatPrompt = try XCTUnwrap(h.pinRequests.last)
        XCTAssertTrue(repeatPrompt.request.purpose.contains("msign.gov.md"))
        XCTAssertTrue(repeatPrompt.request.fromBrowser)
        XCTAssertFalse(repeatPrompt.request.canRemember)
        first.answer(PinEntry(pin: "1234", remember: false))
        XCTAssertNil(decision)
        XCTAssertFalse(h.controller.bridgeSigning)
        repeatPrompt.answer(nil)
        guard case .deny? = decision else { return XCTFail("Expected cancellation") }
        h.bridge.authorize?(request) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2)
        h.consents.last?.answer(.deny)
        XCTAssertTrue(h.vault.saves.isEmpty)
    }

    func testVendorHTTPTrustReusesThePagePINFlowOnlyForThatExactOrigin() throws {
        let h = make(cards: 0)
        h.vault.stored["cert0"] = "1111"
        h.cardData.stored.insert("cert0")
        h.insert(1)
        h.controller.setBridgeEnabled(true)
        let origin = "http://siaas.gov.md"
        let request = BridgeRequest(origin: origin, operation: .signData, documentName: nil, format: nil, pinIncluded: true)
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        let consent = try XCTUnwrap(h.consents.first)
        XCTAssertEqual(consent.request.trustOrigin, origin)
        XCTAssertTrue(consent.request.usesPagePIN)
        consent.answer(.signAndTrust)
        guard case .allow(nil, let id, nil)? = decision else { return XCTFail("Expected approval of the page PIN") }
        XCTAssertEqual(id, "cert0")
        h.bridge.onSignResult?(request, nil)
        decision = nil
        h.bridge.authorize?(request) { decision = $0 }
        guard case .allow(nil, _, let deadline)? = decision else { return XCTFail("No second dialog expected") }
        XCTAssertNotNil(deadline)
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.vault.loads.isEmpty)
        h.bridge.onSignResult?(request, nil)
        decision = nil
        let other = BridgeRequest(origin: "https://siaas.gov.md", operation: .signData, documentName: nil,
                                  format: nil, pinIncluded: true)
        h.bridge.authorize?(other) { decision = $0 }
        XCTAssertNil(decision)
        XCTAssertEqual(h.consents.count, 2)
        h.consents.last?.answer(.deny)
    }

    func testSiteTrustUsesTheSavedPINWithoutAnotherClickAndKeepsItsOriginalDeadline() throws {
        let h = make(cards: 0)
        h.vault.stored["cert0"] = "1111"
        h.cardData.stored.insert("cert0")
        h.insert(1)
        h.controller.setBridgeEnabled(true)
        var deadline: ContinuousClock.Instant?
        for name in ["a.pdf", "b.pdf", "c.pdf"] {
            let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: name,
                                        format: "PAdES", pinIncluded: false)
            var decision: BridgeDecision?
            h.bridge.authorize?(request) { decision = $0 }
            if name == "a.pdf" {
                let consent = try XCTUnwrap(h.consents.first)
                XCTAssertTrue(consent.request.hasStoredPIN)
                XCTAssertEqual(consent.request.trustOrigin, request.origin)
                consent.answer(.signAndTrust)
            }
            XCTAssertTrue(h.settle(until: { decision != nil }))
            guard case .allow(let pin, let id, let until)? = decision else { return XCTFail("Expected the saved PIN") }
            XCTAssertEqual(pin, "1111")
            XCTAssertEqual(id, "cert0")
            if name == "a.pdf" { XCTAssertNil(until) }
            else if let deadline { XCTAssertEqual(until, deadline) }
            else { deadline = try XCTUnwrap(until) }
            h.bridge.onSignResult?(request, nil)
        }
        XCTAssertEqual(h.consents.count, 1)
        XCTAssertEqual(h.vault.loads, ["cert0", "cert0", "cert0"])
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertTrue(h.confirmations.isEmpty)
    }

    func testCardChangesAndBridgeErrorsRevokeSiteTrust() {
        let h = make(cards: 2)
        h.controller.setBridgeEnabled(true)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: nil,
                                    format: nil, pinIncluded: true)
        func approve(error: Error? = nil) {
            let count = h.consents.count
            var decision: BridgeDecision?
            h.bridge.authorize?(request) { decision = $0 }
            XCTAssertEqual(h.consents.count, count + 1)
            XCTAssertNil(decision)
            h.consents.last?.answer(.signAndTrust)
            guard case .allow(nil, _, nil)? = decision else { return XCTFail("Expected a new approval") }
            h.bridge.onSignResult?(request, error)
        }
        approve()
        h.controller.selectCard(Fixtures.readers[1])
        h.controller.selectCard(Fixtures.readers[0])
        approve()
        h.insert(0)
        h.insert(2)
        approve()
        h.insert(2, generation: 2)
        approve(error: CardError.noReader)
        approve()
        h.controller.setBridgeEnabled(false)
        h.controller.setBridgeEnabled(true)
        approve()
    }

    func testBrowserApprovalWithASavedPINWithoutTrustStillAsksForTheNextDocument() {
        let h = make(cards: 0)
        h.vault.stored["cert0"] = "1111"
        h.cardData.stored.insert("cert0")
        h.insert(1)
        h.controller.setBridgeEnabled(true)
        var decision: BridgeDecision?
        func request(_ name: String) -> BridgeRequest {
            BridgeRequest(origin: "https://msign.gov.md", operation: .signData, documentName: name,
                          format: "PAdES", pinIncluded: false)
        }
        let first = request("a.pdf")
        h.bridge.authorize?(first) { decision = $0 }
        XCTAssertNil(decision)
        XCTAssertEqual(h.consents.first?.request.hasStoredPIN, true)
        XCTAssertEqual(h.consents.first?.request.trustOrigin, first.origin)
        h.consents.first?.answer(.sign)
        XCTAssertTrue(h.settle(until: { decision != nil }))
        guard case .allow(let pin, let id, nil)? = decision else { return XCTFail("Expected the approved card's saved PIN") }
        XCTAssertEqual(pin, "1111")
        XCTAssertEqual(id, "cert0")
        h.bridge.onSignResult?(first, nil)

        decision = nil
        h.bridge.authorize?(request("b.pdf")) { decision = $0 }
        XCTAssertEqual(h.consents.count, 2)
        XCTAssertEqual(h.consents.last?.request.request.documentName, "b.pdf")
        h.consents.first?.answer(.signAndTrust)
        XCTAssertNil(decision)
        XCTAssertFalse(h.controller.bridgeSigning)
        h.consents.last?.answer(.deny)
        guard case .deny? = decision else { return XCTFail("Refusal must override any saved PIN") }
        XCTAssertTrue(h.pinRequests.isEmpty)
        XCTAssertFalse(h.controller.bridgeSigning)
    }

    func testBrowserRequestIsDeniedWhileSigningOrWhenRefused() throws {
        let h = make()
        h.controller.setBridgeEnabled(true)
        var decisions: [BridgeDecision] = []
        let request = BridgeRequest(origin: "https://example.org", operation: .signFile, documentName: nil, format: nil, pinIncluded: false)
        h.bridge.authorize?(request) { decisions.append($0) }
        h.consents.last?.answer(.deny)
        h.controller.askConsent = nil
        h.bridge.authorize?(request) { decisions.append($0) }
        h.controller.addFiles([try pdf().path])
        h.controller.signAll()
        h.bridge.authorize?(request) { decisions.append($0) }
        XCTAssertEqual(decisions.count, 3)
        for decision in decisions { if case .allow = decision { XCTFail("Expected deny") } }
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(nil)
    }

    func testRejectedBrowserPINsAreForgottenAndChangedCardsReread() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        h.vault.stored["cert0"] = "1111"
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: true)
        h.bridge.onSignResult?(request, CardError.wrongPIN(remaining: 1))
        XCTAssertEqual(h.vault.deleted, ["cert0"])
        XCTAssertEqual(h.controller.lastAttemptsLeft, 1)
        XCTAssertTrue(h.toasts.last?.contains("1") == true)
        h.bridge.onSignResult?(request, CardError.pinBlocked)
        XCTAssertEqual(h.toasts.last, L10n.text(.ui_pin_blocked_unblock_it_at_cev))
        let reads = h.cardData.reads.count
        h.bridge.onSignResult?(request, CardError.cardChanged)
        XCTAssertGreaterThan(h.cardData.reads.count, reads)
        h.bridge.onSignResult?(request, CardError.noCard)
        XCTAssertEqual(h.controller.activity.first?.kind, .failed)
        XCTAssertEqual(h.controller.activity.count, 4)
    }

    func testBrowserStampPreviewUsesAPrivateCopyAndHonoursTheSetting() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: false)
        var answers: [PDFStampDecision] = []
        h.bridge.previewPDF?(request, Data("%PDF-1.4".utf8)) { answers.append($0) }
        guard case .proceed(nil)? = answers.last else { return XCTFail("Disabled stamps proceed without a stamp") }
        h.controller.setBrowserStampsEnabled(true)
        h.bridge.previewPDF?(request, Data("%PDF-1.4".utf8)) { answers.append($0) }
        XCTAssertEqual(h.stamps.count, 1)
        let staged = h.stamps[0].item.url
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(h.stamps[0].origin, "https://msign.gov.md")
        XCTAssertNotNil(h.stamps[0].item.stamp)
        XCTAssertTrue(h.controller.bridgeSigning)
        h.stamps[0].answer(.proceed(PDFStampPlacement()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path), "The staged copy is removed after the answer")
        guard case .proceed(.some)? = answers.last else { return XCTFail("Expected the chosen stamp") }
        h.controller.askStamp = nil
        h.bridge.previewPDF?(request, Data()) { answers.append($0) }
        guard case .cancel? = answers.last else { return XCTFail("Without an editor the request is cancelled") }
        XCTAssertEqual(answers.count, 3)
    }

    /// A website's request opens the same editor with one place for every page. What the person saves there,
    /// with a place of its own on single pages, is the answer the bridge signs with: nothing on the way
    /// changes it.
    func testAWebsiteStampWithItsOwnPlacesIsAnsweredAsItWasSaved() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        h.controller.setBrowserStampsEnabled(true)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: false)
        var answers: [PDFStampDecision] = []
        h.bridge.previewPDF?(request, Data("%PDF-1.4".utf8)) { answers.append($0) }
        XCTAssertEqual(h.stamps.count, 1)
        XCTAssertEqual(h.stamps[0].item.stamp?.pagePlaces, [:], "a request starts with one place for every page")
        let saved = PDFStampPlacement(page: 2, otherPages: [0], pagePlaces: [
            0: PDFStampRect(x: 0, y: 0, width: 0.40, height: 0.113),
            2: PDFStampRect(x: 0.60, y: 0.887, width: 0.40, height: 0.113),
        ]).bound(to: Data("%PDF-1.4".utf8))
        h.stamps[0].answer(.proceed(saved))
        guard case .proceed(let answered)? = answers.last else { return XCTFail("Expected the saved stamp") }
        XCTAssertEqual(answered, saved)
        XCTAssertEqual(answered?.place(on: 0).x, 0)
        XCTAssertEqual(answered?.place(on: 2).x, 0.60)
        XCTAssertEqual(answers.count, 1)
    }

    func testStoppingTheBridgeCancelsAPendingConsentAndOpenPreview() {
        let h = make()
        h.controller.setBridgeEnabled(true)
        h.controller.setBrowserStampsEnabled(true)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: false)
        var decision: BridgeDecision?
        h.bridge.authorize?(request) { decision = $0 }
        h.bridge.previewPDF?(request, Data("%PDF".utf8)) { _ in }
        h.controller.restartBridge()
        guard case .deny? = decision else { return XCTFail("Restart must deny the pending request") }
        XCTAssertEqual(h.stampCancelled, 1)
        XCTAssertEqual(h.bridge.stops, 1)
    }

    func testBridgeActivityDescribesOriginFormatAndBatch() {
        let sha1 = BridgeRequest(origin: "https://msign.gov.md/x", operation: .signData, documentName: "lot.xml",
                                 format: "XAdES-T", pinIncluded: false, algorithm: "SHA-1", batchSession: "s1")
        let item = AppController.bridgeActivity(sha1, nil)
        XCTAssertEqual(item.kind, .bridge)
        XCTAssertEqual(item.title, "msign.gov.md")
        XCTAssertTrue(item.subtitle.contains("SHA-1"))
        XCTAssertTrue(item.subtitle.contains("lot.xml"))
        let failed = AppController.bridgeActivity(BridgeRequest(origin: nil, operation: .signPDF, documentName: nil, format: nil, pinIncluded: false),
                                                  CardError.noCard)
        XCTAssertEqual(failed.title, "localhost")
        XCTAssertFalse(failed.ok)
        XCTAssertTrue(failed.subtitle.contains(L10n.text(.ui_insert_the_card)))
    }

    func testImportingTheHTTPSIdentityValidatesAndRestarts() throws {
        let h = make()
        h.controller.setBridgeEnabled(true)
        let invalid = try Fixtures.file(in: folder, name: "personal.p12", contents: "not pkcs12")
        h.controller.importBridgeIdentity(from: invalid)
        XCTAssertEqual(h.toasts.last, L10n.text(.ui_the_file_does_not_contain_the_moldsign_https_identity_choose_localhost_p12_from_moldsign))
        h.controller.importBridgeIdentity(from: folder.appendingPathComponent("missing.p12"))
        XCTAssertNotEqual(h.toasts.last, L10n.text(.ui_the_https_identity_was_imported))
        let identity = try XCTUnwrap(TestEnvironment.bridgeIdentity)
        let source = folder.appendingPathComponent("localhost.p12")
        try identity.write(to: source)
        h.controller.importBridgeIdentity(from: source)
        XCTAssertEqual(h.toasts.last, L10n.text(.ui_the_https_identity_was_imported))
        XCTAssertEqual(try Data(contentsOf: Store.bridgeIdentityURL), identity)
        let mode = try FileManager.default.attributesOfItem(atPath: Store.bridgeIdentityURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(mode?.intValue, 0o600)
        XCTAssertEqual(h.bridge.starts, 2)
        try? FileManager.default.removeItem(at: Store.bridgeIdentityURL)
    }

    // MARK: - Settings

    func testPreferencesPersistAndBackgroundNeedsAReason() {
        let h = make()
        XCTAssertFalse(h.controller.shouldRunInBackground)
        h.controller.setShowOnCardInsertion(true)
        XCTAssertTrue(h.settings.value.showOnCardInsertion)
        XCTAssertTrue(h.controller.shouldRunInBackground)
        h.controller.setRunInBackground(false)
        XCTAssertFalse(h.controller.shouldRunInBackground)
        h.controller.setRunInBackground(true)
        h.controller.setShowOnCardInsertion(false)
        h.controller.setBridgeEnabled(true)
        XCTAssertTrue(h.controller.shouldRunInBackground)
        h.controller.completeOnboarding()
        XCTAssertTrue(h.settings.value.onboardingCompleted)
        h.controller.setLanguage("ro")
        XCTAssertEqual(L10n.language, "ro")
        XCTAssertEqual(h.settings.value.language, "ro")
        h.controller.setLanguage("system")
        XCTAssertNil(L10n.language)
        XCTAssertEqual(h.toasts.count, 2)
    }

    func testStartAtLoginWaitsForTheRegistrationAnswer() {
        let h = make()
        h.controller.setLaunchAtLogin(true)
        XCTAssertTrue(h.controller.configuringLoginStartup)
        h.controller.setLaunchAtLogin(false)
        XCTAssertEqual(h.loginRequests.count, 1, "One registration at a time")
        h.loginRequests[0].answer(true)
        XCTAssertFalse(h.controller.configuringLoginStartup)
        XCTAssertTrue(h.settings.value.launchAtLogin)
        XCTAssertTrue(h.settings.value.runInBackground)
        h.controller.setLaunchAtLogin(false)
        h.loginRequests[1].answer(false)
        XCTAssertTrue(h.settings.value.launchAtLogin, "A refused change keeps the old value")
        XCTAssertEqual(h.toasts.last, L10n.text(.ui_could_not_configure_start_at_login))
    }

    func testMCPRequiresAFolderAndResetsClientsWhenChangingIt() throws {
        let h = make()
        h.controller.updateMCP { $0.enabled = true }
        XCTAssertFalse(h.settings.value.mcp.enabled)
        let selection = try MCPFolder.select(url: folder)
        h.controller.updateMCP { $0.selection = selection }
        let (client, token) = try MCPClient.issue(name: "Editor")
        h.controller.updateMCP { $0.clients = [client] }
        XCTAssertFalse(h.settings.value.mcp.canAdd("editor"))
        let saved = try JSONEncoder().encode(h.settings.value)
        XCTAssertFalse(String(decoding: saved, as: UTF8.self).contains(token))
        let restored = try JSONDecoder().decode(AppSettings.self, from: saved)
        XCTAssertTrue(try XCTUnwrap(restored.mcp.clients.first).accepts(token))
        let next = try MCPFolder.select(url: TestEnvironment.directory())
        h.controller.updateMCP { $0.selection = next }
        XCTAssertTrue(h.settings.value.mcp.clients.isEmpty)
        XCTAssertFalse(h.settings.value.mcp.enabled)
        let legacy = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"agentApprovalEnabled":true}"#.utf8))
        XCTAssertEqual(legacy.mcp, MCPSettings())
    }

    // MARK: - Documents and history

    func testHistoryIsBoundedAndProtectionOutputsAreSaved() throws {
        let seed = (0..<Store.activityLimit).map { ActivityItem(kind: .bridge, title: "\($0)", subtitle: "", ok: true) }
        let h = make(activity: seed)
        let output = try Fixtures.file(in: folder, name: "a.pdf.symmetric.p7m")
        h.controller.recordProtectionOutput(path: output.path, encrypted: true)
        XCTAssertEqual(h.controller.activity.count, Store.activityLimit)
        XCTAssertEqual(h.controller.activity.first?.kind, .encrypted)
        XCTAssertEqual(h.controller.signedDocuments.first?.filePath, output.path)
        h.controller.recordProtectionOutput(path: output.path, encrypted: false)
        XCTAssertEqual(h.controller.signedDocuments.count, 1, "The same file appears once in the library")
        XCTAssertEqual(h.controller.signedDocuments.first?.kind, .decrypted)
    }

    func testDeletingSavedDocumentsAndClearingHistoryReportFailures() throws {
        let kept = try Fixtures.file(in: folder, name: "kept-semnat.pdf")
        let item = ActivityItem(kind: .signed, title: kept.lastPathComponent, subtitle: "", ok: true, filePath: kept.path)
        let h = make(activity: [item], documents: [item])
        h.activity.documentsSaveSucceeds = false
        h.controller.clearActivity()
        XCTAssertEqual(h.toasts.last, L10n.text(.saved_library_save_failed))
        XCTAssertEqual(h.controller.activity.count, 1, "History is kept when the library cannot be saved")
        h.controller.deleteSignedDocuments([item])
        XCTAssertEqual(h.toasts.last, L10n.text(.saved_library_save_failed))
        h.activity.documentsSaveSucceeds = true
        h.controller.clearActivity()
        XCTAssertTrue(h.controller.activity.isEmpty)
        let foreign = ActivityItem(kind: .signed, title: "x", subtitle: "", ok: true, filePath: "/etc/hostname")
        h.controller.deleteSignedDocuments([foreign])
        XCTAssertTrue(FileManager.default.fileExists(atPath: "/etc/hostname"))
        h.controller.deleteSignedDocuments([item])
        XCTAssertTrue(h.controller.signedDocuments.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    // MARK: - Automation (agent) signing

    private func agentPDFs(_ count: Int = 2) -> [MCPDocument] {
        (0..<count).map { index in
            let bytes = Data("%PDF-1.4 document \(index)".utf8)
            return MCPDocument(filename: "file-\(index).pdf", hash: bytes.sha256().hexString,
                               stamp: index == 0 ? PDFStampPlacement(page: 0) : nil, bytes: bytes)
        }
    }

    func testAgentBatchReviewsSnapshotsTogetherAndAsksOnceForPIN() throws {
        let h = make(transport: { _ in throw CardError.wrongPIN(remaining: 1) })
        let documents = agentPDFs()
        var reviews = 0, starts = 0
        var failure: Error?
        var approve: (([PDFStampPlacement?]?) -> Void)?
        h.controller.askAgentBatch = { items, _, client, details, answer in
            reviews += 1
            XCTAssertTrue(client.contains("Editor"))
            XCTAssertEqual(items.compactMap(\.previewPDF), documents.map(\.bytes))
            XCTAssertEqual(items.map(\.startsWithStamp), [true, false])
            XCTAssertEqual(details.count, documents.count)
            for (text, document) in zip(details, documents) {
                XCTAssertTrue(text.contains(document.hash))
                XCTAssertTrue(text.contains(document.filename))
            }
            approve = answer
            return { answer(nil) }
        }
        h.controller.signAgentBatch(documents, folder: folder, client: "Editor", authorized: { true },
                                    willSign: { starts += 1 }, mayStart: { true },
                                    save: { _, _ in XCTFail("Wrong PIN") }) { error in
            failure = error
        }
        XCTAssertTrue(h.controller.isSigning)
        XCTAssertTrue(h.pinRequests.isEmpty)
        approve?([nil, nil])
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }, timeout: 3))
        let pin = try XCTUnwrap(h.pinRequests.first)
        XCTAssertFalse(pin.request.canRemember)
        pin.answer(PinEntry(pin: "9999", remember: false))
        XCTAssertTrue(h.settle(until: { !h.controller.isSigning }, timeout: 3))
        guard case CardError.wrongPIN? = failure else { return XCTFail("Expected wrong PIN") }
        XCTAssertEqual(h.vault.deleted, ["cert0"])
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(reviews, 1)
        XCTAssertEqual(h.pinRequests.count, 1)
        XCTAssertTrue(h.stamps.isEmpty && h.approvals.isEmpty && h.controller.signItems.isEmpty)
    }

    func testAgentBatchCanBeWithdrawnBeforeOrAfterReviewAndRejectsMissingPlacements() throws {
        let h = make()
        var approve: (([PDFStampPlacement?]?) -> Void)?
        var authorized = true, cancelled = 0
        h.controller.askAgentBatch = { _, _, _, _, answer in
            approve = answer
            return { answer(nil) }
        }
        func start() {
            h.controller.signAgentBatch(agentPDFs(), folder: folder, client: "Editor", authorized: { authorized },
                                        willSign: { XCTFail("No signing permitted") }, mayStart: { true },
                                        save: { _, _ in XCTFail("No signing permitted") }) { error in
                guard case AppController.AgentSigningError.cancelled? = error else { return XCTFail("Expected cancellation") }
                cancelled += 1
            }
        }
        start()
        h.controller.cancelAgentPreview()
        start()
        approve?([nil])
        XCTAssertEqual(cancelled, 2)
        XCTAssertTrue(h.pinRequests.isEmpty)
        start()
        approve?([nil, nil])
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }, timeout: 3))
        authorized = false
        let pin = try XCTUnwrap(h.pinRequests.first)
        pin.answer(PinEntry(pin: "9999", remember: false))
        XCTAssertEqual(cancelled, 3)
        XCTAssertFalse(h.controller.isSigning)
    }

    func testAgentBatchUsesReviewedPlacementsAndStopsAtFirstFailure() {
        let documents = agentPDFs(3)
        let stamp = PDFStampPlacement(page: 2)
        var visited: [Data] = []
        var saved: [Data] = []
        let partial = AppController.signReviewedPDFs(documents, placements: [nil, stamp, nil], mayStart: { true },
                                                     save: { _, data in saved.append(data) }) { bytes, placement in
            XCTAssertEqual(saved.count, visited.count, "Publish each signature before starting another")
            visited.append(bytes)
            if visited.count == 2 {
                XCTAssertEqual(placement?.page, 2)
                throw CardError.cardChanged
            }
            XCTAssertNil(placement)
            return bytes + Data("signed".utf8)
        }
        XCTAssertEqual(visited, documents.prefix(2).map(\.bytes))
        XCTAssertEqual(partial.completed, 1)
        XCTAssertEqual(saved, [documents[0].bytes + Data("signed".utf8)])
        guard case CardError.cardChanged? = partial.error else { return XCTFail("Expected card change") }
        saved.removeAll()
        let complete = AppController.signReviewedPDFs(documents, placements: [nil, nil, nil], mayStart: { true }, save: { index, data in
            XCTAssertEqual(index, saved.count)
            saved.append(data)
        }) { bytes, _ in bytes }
        XCTAssertNil(complete.error)
        XCTAssertEqual(complete.completed, 3)
        XCTAssertEqual(saved, documents.map(\.bytes))
    }

    func testAgentBatchStopsOnRevocationOrWriteFailureBeforeNextSignature() {
        let documents = agentPDFs(3)
        for revoke in [false, true] {
            var permitted = true, signed = 0
            let result = AppController.signReviewedPDFs(documents, placements: [nil, nil, nil], mayStart: { permitted },
                                                         save: { index, _ in
                XCTAssertEqual(index, 0)
                if revoke { permitted = false } else { throw CocoaError(.fileWriteNoPermission) }
            }) { bytes, _ in
                signed += 1
                return bytes
            }
            XCTAssertEqual(signed, 1)
            XCTAssertEqual(result.completed, revoke ? 1 : 0)
            XCTAssertNotNil(result.error)
            XCTAssertEqual(result.error is CancellationError, revoke)
        }
    }

    func testAgentSigningIsRefusedWithoutApprovalUIOrCard() {
        let h = make(cards: 0)
        var results: [Result<Data, Error>] = []
        h.controller.signAgentPDF(Data("%PDF".utf8), name: "a.pdf", stagingURL: folder.appendingPathComponent("a.pdf"),
                                  authorized: { true }, willSign: {}, completion: { results.append($0) })
        h.controller.askAgentApproval = nil
        h.controller.signAgentPDF(Data("%PDF".utf8), name: "a.pdf", stagingURL: folder.appendingPathComponent("a.pdf"),
                                  authorized: { true }, willSign: {}, completion: { results.append($0) })
        XCTAssertEqual(results.count, 2)
        if case .failure(AppController.AgentSigningError.noCard) = results[0] {} else { XCTFail("Expected no card") }
        if case .failure(AppController.AgentSigningError.unavailable) = results[1] {} else { XCTFail("Expected unavailable") }
    }

    func testMCPPreviewUsesCapturedPDFAndNamesClientBeforeApproval() throws {
        let h = make()
        let url = try Fixtures.pdf(pages: 2, in: folder)
        let pdf = try Data(contentsOf: url)
        try FileManager.default.removeItem(at: url)
        let suggestion = try XCTUnwrap(MCPStamp(["pages": "all", "width": 0.25, "x": 0.2])?.placement(pageCount: 2))
        var finished = false
        h.controller.signAgentPDF(pdf, name: url.lastPathComponent, stagingURL: url,
                                  client: "Editor", suggestion: suggestion,
                                  authorized: { true }, willSign: { XCTFail("No approval") }) { _ in finished = true }
        let review = try XCTUnwrap(h.stamps.first)
        XCTAssertTrue(review.origin?.contains("Editor") == true)
        XCTAssertEqual(review.item.previewPDF, pdf)
        XCTAssertTrue(review.item.startsWithStamp)
        XCTAssertEqual(review.item.stamp?.place, suggestion.place)
        XCTAssertTrue(review.item.stamp?.allPages == true)
        XCTAssertNil(review.item.stamp?.reason)
        review.answer(.proceed(nil))
        let approval = try XCTUnwrap(h.approvals.first)
        XCTAssertTrue(approval.body.contains(pdf.sha256().hexString))
        approval.answer(false)
        XCTAssertTrue(finished)
    }

    func testAgentSigningShowsPreviewApprovalAndPINAndForgetsARejectedPIN() {
        let h = make(transport: { _ in throw CardError.wrongPIN(remaining: 1) })
        h.vault.stored["cert0"] = "9999"
        var result: Result<Data, Error>?
        var started = false
        h.controller.signAgentPDF(Data("%PDF-1.4".utf8), name: "agent.pdf", stagingURL: folder.appendingPathComponent("agent.pdf"),
                                  authorized: { true }, willSign: { started = true }, completion: { result = $0 })
        XCTAssertTrue(h.controller.isSigning)
        XCTAssertEqual(h.stamps.count, 1)
        h.stamps[0].answer(.proceed(nil))
        XCTAssertEqual(h.approvals.count, 1)
        XCTAssertTrue(h.approvals[0].body.contains("agent.pdf"))
        h.approvals[0].answer(true)
        XCTAssertTrue(h.settle(until: { result != nil }, timeout: 3), "A stored PIN is used without a dialog")
        XCTAssertTrue(started)
        guard case .failure(CardError.wrongPIN)? = result else { return XCTFail("Expected the card error") }
        XCTAssertEqual(h.vault.deleted, ["cert0"])
        XCTAssertFalse(h.controller.isSigning)
    }

    /// Requests from agents and from websites keep the standard reason whatever the app's own setting says. The
    /// stamp they start with has no reason of its own and keeps the picture and the app line chosen last.
    func testRequestsStartWithoutTheAppsReasonAndWithTheLastLook() {
        let h = make()
        var last = PDFStampPlacement()
        last.reason = .custom("Verificat juridic")
        last.emblem = PDFStampEmblem.none
        last.showsAppName = false
        h.controller.rememberStamp(last)
        XCTAssertEqual(h.controller.signatureReason, .custom("Verificat juridic"), "the app's own setting")
        XCTAssertEqual(h.controller.stampMemory.look.reason, .custom("Verificat juridic"), "a stamp made in the app starts from it")

        var results: [Result<Data, Error>] = []
        h.controller.signAgentPDF(Data("%PDF".utf8), name: "a.pdf", stagingURL: folder.appendingPathComponent("a.pdf"),
                                  authorized: { true }, willSign: {}, completion: { results.append($0) })
        XCTAssertEqual(h.stamps.count, 1)
        guard let agent = h.stamps.last?.item.stamp else { return XCTFail("An agent's request opens the editor with a stamp") }
        XCTAssertNil(agent.reason, "no reason of its own: the signature is made with the standard one")
        XCTAssertEqual(agent.emblem, PDFStampEmblem.none)
        XCTAssertFalse(agent.showsAppName)
        h.stamps.last?.answer(.cancel)
        XCTAssertEqual(results.count, 1)

        h.controller.setBridgeEnabled(true)
        h.controller.setBrowserStampsEnabled(true)
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: false)
        h.bridge.previewPDF?(request, Data("%PDF-1.4".utf8)) { _ in }
        XCTAssertEqual(h.stamps.count, 2)
        guard let website = h.stamps.last?.item.stamp else { return XCTFail("A website's request opens the editor with a stamp") }
        XCTAssertNil(website.reason)
        XCTAssertEqual(website.emblem, PDFStampEmblem.none)
        XCTAssertFalse(website.showsAppName)
        h.stamps.last?.answer(.cancel)

        // Nothing of this changed what the app remembers.
        XCTAssertEqual(h.controller.signatureReason, .custom("Verificat juridic"))
    }

    func testAgentSigningCancellationsAtEachStep() {
        let h = make()
        var results: [Result<Data, Error>] = []
        func start() {
            h.controller.signAgentPDF(Data("%PDF".utf8), name: "a.pdf", stagingURL: folder.appendingPathComponent("a.pdf"),
                                      authorized: { true }, willSign: {}, completion: { results.append($0) })
        }
        start(); h.stamps.last?.answer(.cancel)
        start(); h.stamps.last?.answer(.proceed(nil)); h.approvals.last?.answer(false)
        start(); h.stamps.last?.answer(.proceed(nil)); h.approvals.last?.answer(true)
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 1 }))
        h.pinRequests[0].answer(nil)
        start(); h.controller.cancelAgentPreview()
        XCTAssertEqual(h.stampCancelled, 1)
        XCTAssertEqual(results.count, 3)
        for result in results {
            if case .failure(AppController.AgentSigningError.cancelled) = result {} else { XCTFail("Expected cancelled") }
        }
    }

    // MARK: - Demo session

    func testDemoSessionUsesFictionalCardsAndNoExternalServices() {
        let demo = DemoMode("2")
        let monitor = FakeMonitor(), bridge = FakeBridge(), settings = TestSettings(), vault = FakeVault()
        settings.value.bridgeEnabled = true
        let controller = AppController(vault: vault, monitor: monitor, settingsStore: settings, bridge: bridge, demo: demo)
        var toasts: [String] = []
        controller.toast = { toasts.append($0) }
        controller.start()
        defer { controller.shutdown() }
        XCTAssertTrue(controller.isDemo)
        XCTAssertEqual(monitor.started, 0)
        XCTAssertEqual(bridge.starts, 0)
        XCTAssertFalse(controller.settings.bridgeEnabled)
        XCTAssertTrue(settings.value.bridgeEnabled, "The real settings are untouched")
        XCTAssertNil(controller.backgroundStatusText, "A preview never publishes fictional cards to the Background portal")
        XCTAssertTrue(GTKTest.pump(until: { controller.cards.allSatisfy { $0.certificate != nil } && controller.cards.count == 2 }, timeout: 3))
        XCTAssertEqual(controller.certificate?.holder, "POPESCU ION")
        controller.updateMCP { $0.enabled = true }
        XCTAssertFalse(controller.settings.mcp.enabled)
        controller.setBridgeEnabled(true)
        XCTAssertEqual(bridge.starts, 0)
        controller.forgetAllPINs()
        XCTAssertEqual(vault.deletedAll, 0)
        controller.retryCard()
        XCTAssertEqual(monitor.refreshed, 0)
        for value in ["noreader", "pcscd", "empty", "error", "4"] {
            let session = DemoMode(value)
            XCTAssertEqual(session.snapshot.slots.count, ["4": 4, "empty": 1, "error": 1][value] ?? 0, value)
        }
    }

    func testDemoSigningIsDisabledUnlessAScenarioRuns() throws {
        let controller = AppController(vault: FakeVault(), monitor: FakeMonitor(), settingsStore: TestSettings(), bridge: FakeBridge(),
                                       demo: DemoMode("1"))
        var toasts: [String] = []
        controller.toast = { toasts.append($0) }
        controller.start()
        defer { controller.shutdown() }
        XCTAssertTrue(GTKTest.pump(until: { controller.status.canSign }, timeout: 3))
        controller.addFiles([try pdf().path])
        controller.signAll()
        XCTAssertEqual(toasts, [L10n.text(.ui_demo_mode_signing_is_disabled)])
        XCTAssertFalse(controller.isSigning)
    }
}
