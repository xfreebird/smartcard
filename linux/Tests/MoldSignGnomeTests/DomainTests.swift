import Foundation
import XCTest
import MoldSignKit
@testable import MoldSignGnome

final class DomainTests: GnomeTestCase {
    // One of the cases scripts/ci/check_cei_tests.py asks the GNOME suite for.
    func testRomanianCEISettingsAndSigningPIN() throws {
        // Nobody chooses a country: what an earlier version stored is read without failing, ignored and not written again.
        let decoder = JSONDecoder()
        let old = Data(#"{"romanianIDEnabled":true,"cardCountry":"RO","bridgeEnabled":false,"theme":"dark"}"#.utf8)
        let settings = try decoder.decode(AppSettings.self, from: old)
        XCTAssertFalse(settings.bridgeEnabled)
        XCTAssertEqual(settings.theme, "dark")
        let written = String(decoding: try JSONEncoder().encode(settings), as: UTF8.self)
        XCTAssertFalse(written.contains("romanianIDEnabled"))
        XCTAssertFalse(written.contains("cardCountry"))
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: Data(written.utf8)), settings)
        XCTAssertEqual(try decoder.decode(AppSettings.self, from: Data(#"{"cardCountry":7}"#.utf8)),
                       try decoder.decode(AppSettings.self, from: Data("{}".utf8)), "An old key is not even looked at")

        // The same sheet for both cards. A Romanian card takes its signing PIN, which can be saved: six digits
        // as issued, 6 to 12 characters with letters and signs once the holder changed it.
        let romanian = PinRequest(holder: "Example", purpose: "contract.pdf", attemptsLeft: nil,
                                  canRemember: true, vaultProblem: nil, country: .romania)
        XCTAssertNil(romanian.tokenPIN)
        XCTAssertTrue(romanian.canRemember)
        for accepted in ["012345", "1234567", "12345A", "Ab-12345", "Semn#2027 ok", "123456789012"] {
            XCTAssertTrue(romanian.accepts(accepted), accepted)
        }
        // Five characters and thirteen are outside the card's limits; a letter the card has no byte for is not sent.
        for refused in ["1234", "12345", "Ab-12", "1234567890123", "Semn#2027 ok!", "１２３４５６", "parolă", "12345\n6", ""] {
            XCTAssertFalse(romanian.accepts(refused), refused)
        }
        let moldovan = PinRequest(holder: "Example", purpose: "contract.pdf", attemptsLeft: nil, canRemember: true, vaultProblem: nil)
        XCTAssertEqual(moldovan.country, .moldova)
        for accepted in ["1234", "012345", "12345678"] { XCTAssertTrue(moldovan.accepts(accepted), accepted) }
        for refused in ["123", "123456789", "12345A"] { XCTAssertFalse(moldovan.accepts(refused), refused) }
        XCTAssertNil(PinRequest.TokenPIN(Fixtures.romanianCertificate()), "A Romanian card is an identity card, not a token")
    }

    func testARomanianCardGetsEveryFormatItCanSign() {
        let pdf = URL(fileURLWithPath: "/tmp/contract.pdf"), other = URL(fileURLWithPath: "/tmp/notes.txt")
        XCTAssertEqual(SignFormat.choices(for: pdf), [.padesT, .xadesBES, .xadesT, .xadesC])
        XCTAssertEqual(SignFormat.choices(for: other), [.xadesBES, .xadesT, .xadesC])
        // A Romanian signature carries no timestamp: the two levels that need the timestamp service are not offered.
        XCTAssertEqual(SignFormat.choices(for: pdf, country: .romania), [.padesT, .xadesBES])
        XCTAssertEqual(SignFormat.choices(for: other, country: .romania), [.xadesBES])
        // What the card cannot sign becomes the nearest thing it can; nothing else moves.
        XCTAssertEqual(SignFormat.xadesT.adjusted(for: .romania), .xadesBES)
        XCTAssertEqual(SignFormat.xadesC.adjusted(for: .romania), .xadesBES)
        XCTAssertEqual(SignFormat.padesT.adjusted(for: .romania), .padesT)
        XCTAssertEqual(SignFormat.xadesBES.adjusted(for: .romania), .xadesBES)
        for format in SignFormat.allCases {
            XCTAssertEqual(format.adjusted(for: .moldova), format)
            XCTAssertTrue(SignFormat.choices(for: pdf, country: .romania).contains(format.adjusted(for: .romania)))
        }
        // A PDF gets the signature inside it, whichever card signs. Another file gets the plain XAdES from a
        // Romanian card and the one with a timestamp from a Moldovan card.
        XCTAssertEqual(SignFormat.automatic(for: pdf), .padesT)
        XCTAssertEqual(SignFormat.automatic(for: pdf, country: .romania), .padesT)
        XCTAssertEqual(SignFormat.automatic(for: other), .xadesT)
        XCTAssertEqual(SignFormat.automatic(for: other, country: .romania), .xadesBES)
        XCTAssertEqual(SignItem(url: other).format, .xadesT)
        XCTAssertEqual(SignItem(url: other, country: .romania).format, .xadesBES)
        XCTAssertEqual(SignItem(url: pdf, country: .romania).format, .padesT)
    }

    func testARomanianCardsStepsNameNoTimestamp() {
        XCTAssertEqual(UIStep.shown(for: .moldova), UIStep.allCases)
        XCTAssertEqual(UIStep.shown(for: .romania), [.card, .pin, .signature, .save])
        XCTAssertFalse(UIStep.shown(for: .romania).map(\.label).contains(L10n.text(.ui_timestamp)))
    }

    func testASavedRomanianCardIsASavedCardLikeAnyOther() throws {
        let md = String(repeating: "a", count: 40), ro = String(repeating: "b", count: 40)
        var index = SavedCardIndex()
        index.register(md, pin: true)
        index.register(ro, pin: true, romanian: true)
        XCTAssertEqual(index.cards.map(\.isRomanian), [false, true])
        XCTAssertEqual(index.cards.map(\.pin), [true, true])
        // Both are pages of the wallet while they are away: no setting hides the Romanian one.
        let wallet = SigningWallet(readers: [], active: nil, directory: index)
        XCTAssertEqual(wallet.pages, [.saved(md), .saved(ro)])
        // Nothing turns a card back, and a Moldovan card is not made Romanian by a deletion.
        index.register(ro, pin: false)
        index.setCei(md, part: .details, saved: false)
        XCTAssertEqual(index.cards.map(\.isRomanian), [false, true])
        // The copies of its photo and handwritten signature come and go; the card stays.
        index.setCei(ro, part: .signature, saved: true)
        XCTAssertEqual(index.cards[1].cei, Set(["signature"]))
        XCTAssertTrue(index.cards[1].preview)
        index.setCei(ro, part: .signature, saved: false)
        XCTAssertEqual(index.cards.map(\.id), [md, ro])
        XCTAssertEqual(index.cards[1].cei, Set<String>())
        XCTAssertFalse(index.cards[1].preview)
        // A card first seen through a saved copy is Romanian too, and the index survives a round trip.
        let other = String(repeating: "c", count: 40)
        index.setCei(other, part: .details, saved: true)
        XCTAssertTrue(index.cards[2].isRomanian)
        XCTAssertEqual(try JSONDecoder().decode(SavedCardIndex.self, from: JSONEncoder().encode(index)), index)
    }
    override func setUp() { L10n.language = "en" }
    override func tearDown() { L10n.language = nil }

    func testStatusLightFollowsTheFiveStatesAndNeverUsesColorAlone() {
        let ready = StatusLight.from(status: .ready(reader: "R", holder: "ION", validUntil: nil), cardCount: 2, busy: false)
        XCTAssertEqual(ready.light, .ready)
        XCTAssertTrue(ready.text.contains("ION"))
        XCTAssertTrue(ready.text.contains("2"))
        let single = StatusLight.from(status: .ready(reader: "R", holder: "ION", validUntil: nil), cardCount: 1, busy: false)
        XCTAssertTrue(ready.text.hasPrefix(single.text), "Several cards add their count to the same text")
        XCTAssertNotEqual(ready.text, single.text)
        XCTAssertEqual(StatusLight.from(status: .noReader, cardCount: 0, busy: true).light, .busy)
        XCTAssertEqual(StatusLight.from(status: .reading(reader: "R"), cardCount: 1, busy: false).light, .reader)
        XCTAssertEqual(StatusLight.from(status: .empty(reader: "R"), cardCount: 0, busy: false).light, .reader)
        XCTAssertEqual(StatusLight.from(status: .busy(reader: "R", holder: "ION"), cardCount: 1, busy: false).light, .busy)
        let error = StatusLight.from(status: .error(message: "Broken", recovery: "Retry"), cardCount: 0, busy: false)
        XCTAssertEqual(error, StatusLight(light: .error, text: "Broken. Retry"))
        XCTAssertEqual(StatusLight.from(status: .error(message: "Broken", recovery: ""), cardCount: 0, busy: false).text, "Broken")
        let idle = StatusLight.from(status: .noReader, cardCount: 0, busy: false)
        XCTAssertEqual(idle.light, .idle)
        XCTAssertFalse(idle.text.isEmpty)
    }

    func testUSBFooterKeepsLongHolderSeparateFromNamedDeviceCount() {
        let holder = String(repeating: "LONG ORGANIZATION AND HOLDER ", count: 8)
        let ready = StatusLight.from(status: .ready(reader: "USB", holder: holder, validUntil: nil),
            cardCount: 2, busy: false, isUSBToken: true, hasUSBToken: true)
        XCTAssertEqual(ready.headline, L10n.text(.ui_ready_to_sign))
        XCTAssertEqual(ready.detail, holder)
        XCTAssertEqual(ready.countText, localized(.status_devices_count, "2"))
        XCTAssertTrue(ready.countText?.contains("2") == true)
        XCTAssertNotEqual(ready.countText, "2")
        XCTAssertFalse(ready.text.lowercased().contains("card"))
        XCTAssertFalse(ready.text.contains(" · "))
        let mixed = StatusLight.from(status: .ready(reader: "Card", holder: "ION", validUntil: nil),
            cardCount: 2, busy: false, hasUSBToken: true)
        XCTAssertEqual(mixed.countText, ready.countText)
        let single = StatusLight.from(status: .ready(reader: "USB", holder: holder, validUntil: nil),
            cardCount: 1, busy: false, isUSBToken: true)
        XCTAssertNil(single.countText)
        XCTAssertEqual(StatusLight.from(status: .reading(reader: "USB"), cardCount: 1, busy: false).text,
                       L10n.text(.status_reading_device))
    }

    func testTrayStatusHasTwoStatesAndPrefersTheSelectedUsableCard() {
        let ion = CardSlot(reader: "A", generation: 1, certificate: Fixtures.certificate("ION"))
        let maria = CardSlot(reader: "B", generation: 1, certificate: Fixtures.certificate("MARIA", sha1: "bb"))
        let broken = CardSlot(reader: "C", generation: 1, problem: "mute")
        let reading = CardSlot(reader: "D", generation: 1)
        XCTAssertTrue(TrayStatus.from(cards: [ion, maria], selected: maria, status: .noReader).text.contains("MARIA"))
        XCTAssertTrue(TrayStatus.from(cards: [ion, broken], selected: broken, status: .noReader).text.contains("ION"))
        let anonymous = TrayStatus.from(cards: [reading], selected: nil, status: .noReader)
        XCTAssertTrue(anonymous.connected)
        XCTAssertFalse(anonymous.text.isEmpty)
        let failed = TrayStatus.from(cards: [broken], selected: broken, status: .error(message: "PC/SC", recovery: "Start it"))
        XCTAssertEqual(failed, TrayStatus(connected: false, text: "PC/SC. Start it"))
        XCTAssertEqual(TrayStatus.from(cards: [], selected: nil, status: .error(message: "PC/SC", recovery: "")).text, "PC/SC")
        XCTAssertFalse(TrayStatus.from(cards: [], selected: nil, status: .noReader).connected)
    }

    /// PS-13: while the card is with a phone the status names the phone, not a reader nobody is using.
    func testTrayStatusNamesThePhoneWhileItIsTheSource() {
        func tray(_ kind: PhoneSignerPanel.Kind, stage: PhoneSignerStage? = nil, looking: Bool = true) -> TrayStatus {
            let panel = PhoneSignerPanel(kind: kind, phone: "Telefonul Anei")
            return TrayStatus.from(phone: panel, light: StatusLight.from(phone: panel, stage: stage, busy: false), looking: looking)
        }
        let source = L10n.text(.phone_source_phone)
        XCTAssertTrue(tray(.connected).connected)
        XCTAssertTrue(tray(.connected, stage: .waitingForApproval).connected)
        XCTAssertTrue(tray(.connected).text.hasPrefix("\(source) · "))
        XCTAssertTrue(tray(.connected).text.contains("Telefonul Anei"))
        for kind in [PhoneSignerPanel.Kind.intro, .searching, .chooseCard, .bluetoothOff, .bluetoothDenied, .noBluetooth] {
            XCTAssertFalse(tray(kind).connected)
            XCTAssertTrue(tray(kind).text.hasPrefix("\(source) · "))
        }
        // The window is closed, so nothing looks for the phone: opening the app there would connect nothing.
        XCTAssertEqual(tray(.searching, looking: false).text, source)
        XCTAssertEqual(tray(.bluetoothOff, looking: false).text, tray(.bluetoothOff).text)
    }

    func testReaderStatusTextAndCapabilities() {
        let until = Date(timeIntervalSince1970: 1_900_000_000)
        let statuses: [ReaderStatus] = [.noReader, .empty(reader: "R"), .reading(reader: "R"),
                                        .ready(reader: "R", holder: "ION", validUntil: until), .busy(reader: "R", holder: "ION"),
                                        .error(message: "M", recovery: "Fix")]
        XCTAssertEqual(statuses.map(\.cardPresent), [false, false, true, true, true, false])
        XCTAssertEqual(statuses.map(\.canSign), [false, false, false, true, false, false])
        XCTAssertEqual(statuses[3].title, "ION")
        XCTAssertEqual(statuses[4].title, "ION")
        XCTAssertEqual(statuses[5].title, "M")
        XCTAssertEqual(statuses[5].subtitle, "Fix")
        XCTAssertEqual(statuses[1].subtitle, "R")
        XCTAssertTrue(statuses[3].subtitle.contains("R"))
        for status in statuses { XCTAssertFalse(status.title.isEmpty); _ = status.subtitle }
        XCTAssertTrue(statuses[3].validityText?.contains(Format.monthYear(until)) == true)
        XCTAssertNil(statuses[0].validityText)
        XCTAssertNil(ReaderStatus.ready(reader: "R", holder: "ION", validUntil: nil).validityText)
    }

    func testVerdictClassifiesReportsAndHasMatchingPresentation() {
        let valid = Verdict([Fixtures.report(), Fixtures.report()])
        guard case .valid(let count) = valid else { return XCTFail("Expected valid") }
        XCTAssertEqual(count, 2)
        XCTAssertEqual(valid.styleClass, "success")
        XCTAssertEqual(valid.icon, "security-high-symbolic")
        XCTAssertTrue(valid.subtitle.contains("2"))
        let untrusted = Verdict([Fixtures.report(trusted: false)])
        guard case .unknown = untrusted else { return XCTFail("Expected unknown chain") }
        XCTAssertEqual(untrusted.styleClass, "warning")
        let invalid = Verdict([Fixtures.report(intact: false)])
        guard case .invalid = invalid else { return XCTFail("Expected invalid") }
        XCTAssertEqual(invalid.icon, "dialog-error-symbolic")
        XCTAssertEqual(invalid.styleClass, "error")
        XCTAssertFalse(invalid.title.isEmpty)
        XCTAssertFalse(invalid.subtitle.isEmpty)
        var missing = Fixtures.report(intact: false)
        missing.missingDetachedReferences = ["original.txt"]
        let incomplete = Verdict([missing])
        guard case .incomplete = incomplete else { return XCTFail("Expected incomplete") }
        XCTAssertEqual(incomplete.icon, "dialog-warning-symbolic")
        XCTAssertNotEqual(incomplete.subtitle, Verdict([]).subtitle)
        XCTAssertEqual(Verdict([]).title, incomplete.title)
        XCTAssertFalse(Verdict([]).isValid)
    }

    func testLegacySHA1CannotConfirmTrustEvenWithAMatchingSignatureAndChain() {
        var legacy = Fixtures.report(kind: "XAdES")
        legacy.usesLegacySHA1 = true
        for reports in [[legacy], [Fixtures.report(), legacy]] {
            let verdict = Verdict(reports)
            XCTAssertFalse(verdict.isValid)
            XCTAssertEqual(verdict.title, L10n.text(.ui_cannot_be_confirmed))
            XCTAssertTrue(verdict.subtitle.contains("SHA-1"))
            XCTAssertEqual(verdict.styleClass, "warning")
        }
        legacy.contentIntact = false
        guard case .invalid = Verdict([legacy]) else { return XCTFail("A digest mismatch is still invalid") }
        legacy.missingDetachedReferences = ["original.txt"]
        guard case .incomplete = Verdict([legacy]) else { return XCTFail("The original is still needed") }
    }

    func testFormatterOutputs() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-10), now: now), L10n.text(.ui_now))
        XCTAssertTrue(Format.relative(now.addingTimeInterval(-600), now: now).contains("10"))
        XCTAssertTrue(Format.relative(now.addingTimeInterval(-3 * 86_400), now: now).contains("."))
        // The hour is the computer's, winter and summer (ICU's own guess of the zone was Istanbul for Chisinau).
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        for moment in [1_797_975_015.0, 1_782_893_109.0] {   // 22 December 2026 21:30:15 UTC, 1 July 2026 08:05:09 UTC
            let then = Date(timeIntervalSince1970: moment)
            let parts = calendar.dateComponents([.hour, .minute], from: then)
            let clock = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
            XCTAssertTrue(Format.relative(then, now: then.addingTimeInterval(3 * 86_400)).hasSuffix(clock), clock)
        }
        XCTAssertEqual(Format.relative(now.addingTimeInterval(-7200), now: now).count, Calendar.current.isDate(now.addingTimeInterval(-7200), inSameDayAs: now) ? 5 : 16)
        XCTAssertEqual(Format.bytes(512), "512 B")
        XCTAssertEqual(Format.bytes(2048), "2 KB")
        XCTAssertEqual(Format.bytes(3 * 1024 * 1024), "3.0 MB")
        let date = Date(timeIntervalSince1970: 1_894_017_600) // 2030-01-07 12:00 UTC
        XCTAssertEqual(Format.monthYear(date), "01.2030")
        XCTAssertEqual(Format.cardDate(date), "07 01 2030")
        XCTAssertEqual(Format.tokenDate(date), Format.cardDate(date))
        L10n.language = "de"
        XCTAssertFalse(Format.longDate(date).isEmpty)
    }

    func testCertificateLabelsTranslateKnownKeysAndKeepUnknownOnes() {
        XCTAssertEqual(CertificateLabels.label("Subject"), L10n.text(.cert_label_subject))
        XCTAssertEqual(CertificateLabels.label("Subject · Name"), L10n.text(.cert_label_subject) + " · " + L10n.text(.cert_label_name))
        XCTAssertEqual(CertificateLabels.label("Extension 1.2.3"), L10n.text(.cert_label_extension) + " 1.2.3")
        XCTAssertEqual(CertificateLabels.label("2.5.29.99"), "2.5.29.99")
        XCTAssertEqual(signatureLabels("PAdES-B-T"), L10n.text(.format_pdf_time))
        XCTAssertEqual(signatureLabels("XAdES-C · lot"), L10n.text(.format_xml_data) + " · lot")
        XCTAssertEqual(signatureLabels("CAdES"), "CAdES")
    }

    func testSigningStepsAndFormats() {
        XCTAssertEqual(SigningService.Step.allCases.map(UIStep.init),
                       [.card, .card, .card, .pin, .signature, .timestamp, .save, .save])
        XCTAssertEqual(Set(UIStep.allCases.map(\.label)).count, UIStep.allCases.count)
        let pdf = URL(fileURLWithPath: "/tmp/a.PDF"), text = URL(fileURLWithPath: "/tmp/a.txt")
        XCTAssertEqual(SignFormat.automatic(for: pdf), .padesT)
        XCTAssertEqual(SignFormat.automatic(for: text), .xadesT)
        XCTAssertEqual(SignFormat.choices(for: pdf).count, 4)
        XCTAssertEqual(SignFormat.choices(for: text), [.xadesBES, .xadesT, .xadesC])
        XCTAssertEqual(SignFormat.allCases.compactMap(\.xades).count, 3)
        XCTAssertEqual(SignFormat.allCases.map(\.outputExtension), ["pdf", "xml", "xml", "xml"])
        XCTAssertEqual(Set(SignFormat.allCases.map(\.label)).count, 4)
    }

    func testSignItemSizeTextReadsTheFile() throws {
        let folder = TestEnvironment.directory()
        let file = try Fixtures.file(in: folder, name: "a.txt", contents: String(repeating: "x", count: 2048))
        XCTAssertEqual(SignItem(url: file).sizeText, "2 KB")
        XCTAssertEqual(SignItem(url: folder.appendingPathComponent("missing.txt")).sizeText, "")
    }

    func testUserFacingErrorsHaveRecoveryText() {
        let cases: [(Error, String)] = [
            (CardError.wrongPIN(remaining: 2), L10n.text(.ui_incorrect_pin)),
            (CardError.pinBlocked, L10n.text(.linux_pin_blocked)),
            (CardError.noReader, L10n.text(.ui_connect_the_reader)),
            (CardError.noCard, L10n.text(.ui_insert_the_card)),
            (CardError.cardNotResponding, L10n.text(.ui_the_card_does_not_respond)),
            (CardError.cardChanged, L10n.text(.linux_card_changed)),
            (CardError.apduError(0x6985), L10n.text(.ui_the_card_is_in_an_invalid_state)),
            (CardError.apduError(0x6988), L10n.text(.ui_the_secure_session_was_interrupted)),
            (CardError.macVerificationFailed, L10n.text(.ui_the_secure_session_was_interrupted)),
            (CardError.signFailed("TSA timeout"), L10n.text(.timestamp_failed)),
            (TrustServices.NetworkError.http("http://tsp", 500), L10n.text(.ui_pki_services_are_not_responding)),
            (CocoaError(.fileWriteNoPermission), L10n.text(.ui_the_signed_file_could_not_be_saved)),
            (CocoaError(.fileWriteFileExists), L10n.text(.ui_the_signed_file_could_not_be_saved)),
        ]
        for (error, message) in cases { XCTAssertEqual(UserFacingError.describe(error).message, message, "\(error)") }
        XCTAssertTrue(UserFacingError.describe(CardError.wrongPIN(remaining: 2)).recovery.contains("2"))
        XCTAssertFalse(UserFacingError.describe(CardError.signFailed("bad PDF")).message.isEmpty)
        XCTAssertTrue(UserFacingError.describe(UnsupportedTokenError(family: .ePass2003)).message.contains("Feitian ePass2003"))
        XCTAssertEqual(UserFacingError.describe(NSError(domain: "x", code: 1)).recovery, L10n.text(.ui_try_again))
        XCTAssertEqual(AppController.describe(CardError.pinBlocked).recovery, L10n.text(.ui_unblock_it_at_cev))
    }

    func testBridgeStateAndConsentDescriptions() {
        let states: [BridgeState] = [.stopped, .running, .identityRequired, .portBusy, .failed("boom")]
        XCTAssertEqual(Set(states.map(\.description)).count, states.count)
        XCTAssertTrue(BridgeState.running.description.contains("18480"))
        XCTAssertTrue(BridgeState.failed("boom").description.contains("boom"))
        let request = BridgeRequest(origin: "https://msign.gov.md", operation: .signPDF, documentName: "a.pdf", format: "PAdES", pinIncluded: false)
        XCTAssertEqual(ConsentRequest(request: request, holder: "ION", hasStoredPIN: false).originHost, "msign.gov.md")
        let local = BridgeRequest(origin: nil, operation: .signData, documentName: nil, format: nil, pinIncluded: true)
        XCTAssertEqual(ConsentRequest(request: local, holder: "ION", hasStoredPIN: true).originHost, L10n.text(.ui_a_local_application))
    }

    func testActivityItemsDistinguishSavedOutputsAndMissingFiles() throws {
        let folder = TestEnvironment.directory()
        let file = try Fixtures.file(in: folder, name: "a-semnat.pdf")
        let signed = ActivityItem(kind: .signed, title: "a", subtitle: "", ok: true, filePath: file.path)
        XCTAssertTrue(signed.isSignedDocument && signed.isSavedDocument && signed.isShowable)
        XCTAssertFalse(ActivityItem(kind: .failed, title: "a", subtitle: "", ok: false, filePath: file.path).isSavedDocument)
        XCTAssertTrue(ActivityItem(kind: .bridge, title: "a", subtitle: "", ok: true).isShowable)
        XCTAssertFalse(ActivityItem(kind: .signed, title: "a", subtitle: "", ok: true, filePath: folder.appendingPathComponent("gone").path).isShowable)
    }

    func testPlaceholderAndCardContentCoverEveryState() {
        let ready = CardSlot(reader: "Reader A", generation: 1, certificate: Fixtures.certificate("POPESCU ION"))
        let collapsed = CardItemContent(card: ready, index: 0, count: 2, busy: false, selected: true, expanded: false)
        XCTAssertEqual(collapsed.face.state, .ready)
        XCTAssertEqual(collapsed.face.surname, "POPESCU")
        XCTAssertTrue(collapsed.label.contains("POPESCU ION"))
        XCTAssertTrue(collapsed.label.contains("1"))
        XCTAssertEqual(collapsed.tooltip, L10n.text(.ui_card_details_switches_cards))
        XCTAssertEqual(CardItemContent(card: ready, index: 0, count: 1, busy: true, selected: true, expanded: false).face.state, .busy)
        let changing = CardItemContent(card: ready, index: 0, count: 1, busy: true, changingPIN: true, selected: true, expanded: false)
        XCTAssertEqual(changing.face.state, .changingPIN)
        XCTAssertTrue(changing.label.contains(L10n.text(.ui_changing_pin)))
        XCTAssertFalse(changing.label.contains(L10n.text(.ui_signing_2)))
        XCTAssertEqual(CardItemContent(card: ready, index: 0, count: 1, busy: false, selected: true, expanded: false).tooltip, L10n.text(.linux_card_details))
        let expanded = CardItemContent(card: ready, index: 0, count: 2, busy: false, selected: false, expanded: true)
        XCTAssertTrue(expanded.label.contains("POPESCU ION"))
        XCTAssertEqual(expanded.disclosureTooltip, L10n.text(.ui_close_list))
        let anonymous = CardItemContent(card: CardSlot(reader: "Reader C", generation: 1), index: 0, count: 1, busy: false, selected: false, expanded: true)
        XCTAssertTrue(anonymous.label.contains("Reader C"))
        XCTAssertEqual(anonymous.tooltip, "")
        XCTAssertEqual(PlaceholderContent(status: .reading(reader: "R")).kind, .noReader)
    }
}
