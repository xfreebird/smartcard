import CAdwaita
import Foundation
import XCTest
@testable import MoldSignKit
@testable import MoldSignGnome

/// Change PIN for a native USB token: a stand-in token, an in-memory keyring and synthetic certificates.
final class TokenPINChangeTests: GnomeTestCase {
    private var harness: ControllerHarness?
    private var window: UnsafeMutablePointer<GtkWindow>!
    private let safeNet = Fixtures.safeNetChoices[0]
    private let epass = Fixtures.tokenChoices[0]
    private let old = "123456", fresh = "87651234"

    override func setUpWithError() throws {
        try super.setUpWithError()
        try GTKTest.require()
        window = GTKTest.window()
    }

    override func tearDown() {
        if let window { GTKTest.dismissDialogs(window) }
        GTKTest.close(window)
        harness?.controller.shutdown()
        harness = nil
        super.tearDown()
    }

    private func make(_ certificate: SigningService.CertificateSummary, saved: Bool = false) -> ControllerHarness {
        let h = ControllerHarness()
        harness = h
        h.cardData.certificates[Fixtures.readers[0]] = certificate
        if saved, let account = certificate.linuxPINCredentialID {
            h.vault.stored[account] = old
            h.cardData.stored.insert(account)
        }
        h.controller.rereadCards()
        h.controller.tokenPINStatusReader = { _, target in
            target.family == .idPrime ? TokenPINRetries(meaning: .remaining, value: 12) : TokenPINRetries(maximum: 10)
        }
        return h
    }

    private func answer(_ stage: TokenPINChangeStage, _ reply: TokenPINChangeReply, remaining: Int? = nil,
                        postcheckUnavailable: Bool = false) -> TokenPINChangeOutcome {
        TokenPINChangeOutcome(result: TokenPINChangeContract.classify(stage: stage, reply: reply, trusted: reply != .transportFailure,
            refusalProvesNoMutation: true, remaining: remaining, postcheckUnavailable: postcheckUnavailable), affectedAccounts: [])
    }

    private func run(_ h: ControllerHarness, _ reply: @escaping () throws -> TokenPINChangeOutcome)
        throws -> (outcome: AppController.PINChangeOutcome, sent: Int) {
        var sent = 0
        var outcome: AppController.PINChangeOutcome?
        // Like the core: a throw at a step ends the change before the command.
        h.controller.tokenPINChanger = { _, _, _, _, _, progress in
            try progress(.checkingCard); try progress(.readingStatus); try progress(.changing)
            sent += 1
            return try reply()
        }
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        h.controller.changeTokenPIN(for: target, current: old, new: fresh, confirmation: fresh) { outcome = $0 }
        XCTAssertTrue(h.settle(until: { outcome != nil }, timeout: 3))
        XCTAssertFalse(h.controller.isSigning)
        XCTAssertNil(h.controller.tokenPINChangeStep)
        return (try XCTUnwrap(outcome), sent)
    }

    /// The core stops while reading the token, before `.changing`.
    private func stop(_ h: ControllerHarness, _ error: Error) throws -> AppController.PINChangeOutcome {
        var outcome: AppController.PINChangeOutcome?
        h.controller.tokenPINChanger = { _, _, _, _, _, progress in
            try progress(.checkingCard); try progress(.readingStatus)
            throw error
        }
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        h.controller.changeTokenPIN(for: target, current: old, new: fresh, confirmation: fresh) { outcome = $0 }
        XCTAssertTrue(h.settle(until: { outcome != nil }, timeout: 3))
        return try XCTUnwrap(outcome)
    }

    // MARK: - Policy

    func testOnlyTheNativeUserPINOfAConnectedTokenCanBeChanged() throws {
        for certificate in [safeNet, epass] {
            let h = make(certificate)
            XCTAssertEqual(h.controller.pinChangeTarget?.family, certificate.tokenFamily)
            let entry = try XCTUnwrap(SavedTokenPIN(certificate))
            XCTAssertNotNil(h.controller.pinChangeTarget(for: entry))
            let target = try XCTUnwrap(h.controller.pinChangeTarget)
            h.insert(1, generation: 2)
            XCTAssertFalse(h.controller.canChangePIN(for: target), "A form belongs to one insertion")
            h.monitor.emit(ReaderSnapshot())
            GTKTest.pump()
            XCTAssertNil(h.controller.pinChangeTarget(for: entry))
            h.controller.shutdown()
        }
        for certificate in [Fixtures.safeNetChoices[1], Fixtures.safeNetClientChoices[0], Fixtures.cryptoMateChoices[0]] {
            let h = make(certificate)
            XCTAssertNil(h.controller.pinChangeTarget)
            h.controller.shutdown()
        }
    }

    func testTheSavedPINsAreGoneBeforeThePINIsSentAndTheNewOneIsNotSavedByItself() throws {
        let h = make(safeNet, saved: true)
        let account = try XCTUnwrap(safeNet.linuxPINCredentialID)
        let provider = try XCTUnwrap(safeNet.linuxPINCredentialID(mpass: true))
        h.vault.stored[provider] = old
        h.vault.stored["other-card"] = "1234"
        var storedWhenSent: [String: String]?
        let result = try run(h) { storedWhenSent = h.vault.stored; return self.answer(.changeConfirmed, .success) }
        guard case .token(let answer, let removed) = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertEqual(answer.kind, .changed)
        XCTAssertTrue(removed)
        XCTAssertEqual(storedWhenSent, ["other-card": "1234"], "Every saved copy of this PIN is deleted before the command")
        XCTAssertTrue(h.vault.saves.isEmpty)
        XCTAssertFalse(h.controller.identityCards.tokenPINs.contains { $0.id == account })
        XCTAssertTrue(h.bridge.forgotten.contains(safeNet.sha1Hex))
    }

    func testNothingIsSentWhenTheSavedPINCannotBeDeleted() throws {
        let h = make(epass, saved: true)
        XCTAssertFalse(h.controller.identityCards.tokenPINs.isEmpty)
        h.vault.unavailable = "Keyring locked"
        let result = try run(h) { XCTFail("Nothing may be sent"); return self.answer(.changeConfirmed, .success) }
        guard case .savedPINKept = result.outcome else { return XCTFail("\(result.outcome)") }
        XCTAssertEqual(result.sent, 0)
        XCTAssertEqual(ChangePINText.lines(result.outcome), [L10n.text(.token_change_saved_kept)])
        XCTAssertFalse(ChangePINText.isFinal(result.outcome))
    }

    func testAnEarlyStopKeepsTheSavedPIN() throws {
        for error: Error in [TokenPINChangeStop.retryBudgetUnsafe(remaining: 1), TokenPINChangeStop.statusUnknown,
                             CardError.cardNotResponding] {
            let h = make(safeNet, saved: true)
            let account = try XCTUnwrap(safeNet.linuxPINCredentialID)
            let outcome = try stop(h, error)
            XCTAssertFalse(ChangePINText.lines(outcome).contains(L10n.text(.pin_change_saved_deleted)))
            XCTAssertEqual(h.vault.stored, [account: old])
            XCTAssertTrue(h.vault.deleted.isEmpty)
            XCTAssertTrue(h.controller.identityCards.tokenPINs.contains { $0.id == account })
            h.controller.shutdown()
        }
    }

    func testCancelBeforeChangingSendsNothingAndIsRefusedAfterwards() throws {
        let h = make(safeNet, saved: true)
        let account = try XCTUnwrap(safeNet.linuxPINCredentialID)
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        let reading = DispatchSemaphore(value: 0)
        var sent = 0
        var outcome: AppController.PINChangeOutcome?
        h.controller.tokenPINChanger = { _, _, _, _, _, progress in
            try progress(.readingStatus)
            _ = reading.wait(timeout: .now() + 10)
            try progress(.changing)
            sent += 1
            _ = reading.wait(timeout: .now() + 10)
            return self.answer(.changeConfirmed, .success)
        }
        h.controller.changeTokenPIN(for: target, current: old, new: fresh, confirmation: fresh) { outcome = $0 }
        XCTAssertTrue(h.settle(until: { h.controller.tokenPINChangeStep == .readingStatus }, timeout: 3))
        XCTAssertTrue(h.controller.canCancelTokenPINChange)
        XCTAssertEqual(h.controller.signStatusLight, StatusLight(light: .busy, text: L10n.text(.ui_changing_pin)), "Not signing")
        XCTAssertEqual(h.controller.status.subtitle, L10n.text(.ui_changing_pin))
        XCTAssertTrue(h.controller.cancelTokenPINChange())
        reading.signal()
        XCTAssertTrue(h.settle(until: { outcome != nil }, timeout: 3))
        guard case .tokenCancelled? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(sent, 0)
        XCTAssertFalse(h.controller.isChangingPIN)
        XCTAssertEqual(h.controller.signStatusLight.light, .ready)
        XCTAssertEqual(h.vault.stored, [account: old])

        outcome = nil
        h.controller.changeTokenPIN(for: target, current: old, new: fresh, confirmation: fresh) { outcome = $0 }
        reading.signal()
        XCTAssertTrue(h.settle(until: { h.controller.tokenPINChangeStep == .changing }, timeout: 3))
        XCTAssertFalse(h.controller.canCancelTokenPINChange)
        XCTAssertFalse(h.controller.cancelTokenPINChange())
        reading.signal()
        XCTAssertTrue(h.settle(until: { outcome != nil }, timeout: 3))
        guard case .token(let answer, true)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        XCTAssertEqual(answer.kind, .changed)
        XCTAssertEqual(sent, 1)
    }

    func testCancelInTheFormClosesItWithoutSending() throws {
        let h = make(epass, saved: true)
        let (form, shown, entries, submit) = try open(h)
        let reading = DispatchSemaphore(value: 0)
        var sent = false
        h.controller.tokenPINChanger = { _, _, _, _, _, progress in
            try progress(.readingStatus)
            _ = reading.wait(timeout: .now() + 10)
            try progress(.changing)
            sent = true
            return self.answer(.changeConfirmed, .success)
        }
        entries.forEach { _ = g_object_ref($0.raw) }
        defer { entries.forEach { g_object_unref($0.raw) } }
        for (entry, value) in zip(entries, [old, fresh, fresh]) { GTKTest.setText(entry, value) }
        GTKTest.click(submit)
        GTKTest.pump(0.1)
        let cancel = try XCTUnwrap(GTKTest.buttons(shown, labelled: L10n.text(.ui_cancel)).first)
        XCTAssertEqual(gtk_widget_get_sensitive(cancel), 1)
        GTKTest.click(cancel)
        XCTAssertEqual(gtk_widget_get_sensitive(cancel), 0)
        reading.signal()
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.visibleDialog(self.window) == nil }, timeout: 3))
        XCTAssertFalse(sent)
        // GTK may already have disposed of the closed form's fields: then there is no text at all.
        XCTAssertEqual(entries.map { GTKTest.text($0) ?? "" }, ["", "", ""])
        XCTAssertEqual(h.vault.stored.count, 1)
        withExtendedLifetime(form) {}
    }

    func testAComputerWithoutAKeyringCanStillChangeAPINThatWasNeverSaved() throws {
        let h = make(epass)
        h.vault.unavailable = "No keyring"
        let result = try run(h) { self.answer(.changeConfirmed, .success) }
        XCTAssertEqual(result.sent, 1)
    }

    func testEveryOutcomeIsSaidOnceAndOnlyACorrectableOneKeepsTheForm() throws {
        let cases: [(TokenPINChangeOutcome, L10n.Key, Bool)] = [
            (answer(.changeConfirmed, .success), .pin_change_done, true),
            (answer(.changeConfirmed, .success, postcheckUnavailable: true), .token_change_postcheck, true),
            (answer(.changeDispatched, .wrongCurrent, remaining: 7), .token_change_wrong, false),
            (answer(.changeDispatched, .blocked), .token_change_blocked, true),
            (answer(.changeDispatched, .transportFailure), .token_change_unknown, true),
            (answer(.authenticationDispatched, .transportFailure), .token_change_unknown, true)]
        let h = make(epass)
        for (reply, key, final) in cases {
            let result = try run(h) { reply }
            XCTAssertEqual(result.sent, 1, "Nothing is retried")
            XCTAssertTrue(ChangePINText.lines(result.outcome).contains(L10n.text(key)))
            XCTAssertEqual(ChangePINText.isFinal(result.outcome), final)
        }
        let lost = try run(h) { throw CardError.cardNotResponding }
        XCTAssertEqual(ChangePINText.lines(lost.outcome), [L10n.text(.token_change_unknown)],
                       "An error after the PIN could be sent never says nothing changed")
        let low = try stop(h, TokenPINChangeStop.retryBudgetUnsafe(remaining: 1))
        XCTAssertEqual(ChangePINText.lines(low), [L10n.text(.token_change_low)])
        XCTAssertTrue(ChangePINText.isFinal(low))
    }

    func testAnUnsuitablePINIsRefusedBeforeTheKeyringOrTheToken() throws {
        let h = make(safeNet, saved: true)
        h.controller.tokenPINChanger = { _, _, _, _, _, _ in XCTFail("Nothing may be sent"); throw CardError.noReader }
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        for (new, again) in [("1234567", "1234567"), ("87651234", "87651235"), (old, old), ("8765123a", "8765123a")] {
            var outcome: AppController.PINChangeOutcome?
            h.controller.changeTokenPIN(for: target, current: old, new: new, confirmation: again) { outcome = $0 }
            guard case .tokenStopped(.input, false)? = outcome else { return XCTFail("\(String(describing: outcome))") }
        }
        XCTAssertTrue(h.vault.deleted.isEmpty && h.vault.loads.isEmpty)
    }

    // MARK: - Form

    private func open(_ h: ControllerHarness) throws -> (form: ChangePINDialog, shown: Widget, entries: [Widget], submit: Widget) {
        let target = try XCTUnwrap(h.controller.pinChangeTarget)
        let form = try XCTUnwrap(ChangePINDialog(controller: h.controller, target: target, parent: window.widget) {})
        GTKTest.pump(0.5)   // libadwaita 1.5 ignores a close while the dialog is still opening
        let shown = try XCTUnwrap(GTKTest.visibleDialog(window)).widget
        let entries = GTKTest.widgets(shown, ofType: adw_password_entry_row_get_type())
        XCTAssertEqual(entries.count, 3)
        return (form, shown, entries, try XCTUnwrap(GTKTest.buttons(shown, labelled: L10n.text(.token_change_pin)).last))
    }

    private func isShown(_ entry: Widget) -> Bool {
        gtk_text_get_visibility(gtk_editable_get_delegate(entry.opaque)!.raw.assumingMemoryBound(to: GtkText.self)) != 0
    }

    func testTheFormChecksLiveHidesOnSubmitAndSavesTheNewPINOnlyWhenAsked() throws {
        let h = make(safeNet, saved: true)
        let account = try XCTUnwrap(safeNet.linuxPINCredentialID)
        let (form, shown, entries, submit) = try open(h)
        XCTAssertTrue(GTKTest.contains(shown, text: localized(.ui_attempts_remaining_value, "12")))
        XCTAssertTrue(GTKTest.contains(shown, text: safeNet.holder) && GTKTest.contains(shown, text: Fixtures.readers[0]))
        XCTAssertTrue(GTKTest.contains(shown, text: L10n.text(.token_change_scope)))
        try GTKTest.captureEvidence("token-change-form-empty")
        GTKTest.setText(entries[0], "12345678901234567890")
        XCTAssertEqual(GTKTest.text(entries[0]), "12345678901234567890", "The current PIN is never shortened silently")
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)
        GTKTest.setText(entries[0], old)
        GTKTest.setText(entries[1], fresh)
        GTKTest.setText(entries[2], "8765")
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0)
        try GTKTest.captureEvidence("token-change-form-unmet")
        GTKTest.setText(entries[2], fresh)
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 1)

        XCTAssertFalse(entries.contains(where: isShown))
        GTKTest.click(GTKTest.button(shown, labelled: L10n.text(.ui_show)))
        XCTAssertTrue(entries.allSatisfy(isShown))
        let release = DispatchSemaphore(value: 0)
        var reply = answer(.changeDispatched, .wrongCurrent, remaining: 11)
        h.controller.tokenPINChanger = { _, _, _, _, _, progress in
            try progress(.changing)
            _ = release.wait(timeout: .now() + 20)
            return reply
        }
        GTKTest.click(submit)
        XCTAssertFalse(entries.contains(where: isShown), "Submitting hides the PINs again")
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown, text: L10n.text(.token_change_step_changing)) }, timeout: 3))
        XCTAssertEqual(adw_dialog_get_can_close(shown.cast()), 0)
        XCTAssertEqual(gtk_widget_get_sensitive(GTKTest.buttons(shown, labelled: L10n.text(.ui_cancel)).first), 0)
        try GTKTest.captureEvidence("token-change-progress")
        release.signal()
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown, text: L10n.text(.token_change_wrong)) }, timeout: 3))
        XCTAssertEqual(entries.map { GTKTest.text($0) }, ["", fresh, fresh])
        XCTAssertEqual(gtk_widget_get_sensitive(submit), 0, "A refused PIN is not sent again")
        XCTAssertEqual(GTKTest.texts(shown).filter { $0 == localized(.ui_attempts_remaining_value, "11") }.count, 1)
        XCTAssertNil(h.vault.stored[account])
        try GTKTest.captureEvidence("token-change-wrong")

        reply = answer(.changeConfirmed, .success)
        GTKTest.setText(entries[0], "654321")
        GTKTest.click(submit)
        release.signal()
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown, text: L10n.text(.pin_change_done)) }, timeout: 3))
        XCTAssertEqual(entries.map { GTKTest.text($0) }, ["", "", ""])
        h.settle()
        XCTAssertTrue(h.vault.saves.isEmpty, "A change alone saves nothing")
        try GTKTest.captureEvidence("token-change-changed")
        GTKTest.click(GTKTest.button(shown, labelled: L10n.text(.token_change_save_new)))
        XCTAssertTrue(GTKTest.pump(until: { h.vault.stored[account] == self.fresh }, timeout: 3))
        XCTAssertTrue(GTKTest.pump(until: { h.controller.identityCards.tokenPINs.contains { $0.id == account } }, timeout: 3))
        XCTAssertEqual(h.vault.saves.count, 1)
        withExtendedLifetime(form) {}
    }

    func testBlockedAndUnknownEndTheFormWithoutAnOfferToSave() throws {
        for (reply, key, name) in [(answer(.changeDispatched, .blocked), L10n.Key.token_change_blocked, "blocked"),
                                   (answer(.changeDispatched, .transportFailure), .token_change_unknown, "unknown")] {
            let h = make(epass)
            let (form, shown, entries, submit) = try open(h)
            XCTAssertTrue(GTKTest.contains(shown, text: localized(.token_change_limit, "10")))
            h.controller.tokenPINChanger = { _, _, _, _, _, progress in try progress(.changing); return reply }
            for (entry, value) in zip(entries, [old, fresh, fresh]) { GTKTest.setText(entry, value) }
            GTKTest.click(submit)
            XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(shown, text: L10n.text(key)) }, timeout: 3))
            XCTAssertEqual(entries.map { GTKTest.text($0) }, ["", "", ""])
            let save = try XCTUnwrap(GTKTest.buttons(shown, labelled: L10n.text(.token_change_save_new)).first)
            XCTAssertEqual(gtk_widget_get_visible(save), 0)
            try GTKTest.captureEvidence("token-change-" + name)
            GTKTest.click(GTKTest.buttons(shown, labelled: L10n.text(.ui_close)).last)
            GTKTest.pump(0.4)
            withExtendedLifetime(form) {}
            h.controller.shutdown()
        }
    }

    func testTooFewAttemptsDisableTheFormAndAFailedReadDoesNot() throws {
        let h = make(safeNet)
        h.controller.tokenPINStatusReader = { _, _ in TokenPINRetries(meaning: .remaining, value: 1) }
        var opened = try open(h)
        for (entry, value) in zip(opened.entries, [old, fresh, fresh]) { GTKTest.setText(entry, value) }
        XCTAssertTrue(GTKTest.contains(opened.shown, text: L10n.text(.token_change_low)))
        XCTAssertEqual(gtk_widget_get_sensitive(opened.submit), 0)
        GTKTest.dismissDialogs(window)
        GTKTest.pump(0.4)
        h.controller.tokenPINStatusReader = { _, _ in throw CardError.cardNotResponding }
        opened = try open(h)
        for (entry, value) in zip(opened.entries, [old, fresh, fresh]) { GTKTest.setText(entry, value) }
        XCTAssertEqual(gtk_widget_get_sensitive(opened.submit), 1)
        // Pulling the token out ends the form and wipes it.
        h.monitor.emit(ReaderSnapshot())
        XCTAssertTrue(GTKTest.pump(until: { GTKTest.contains(opened.shown, text: L10n.text(.token_change_connect)) }, timeout: 3))
        XCTAssertEqual(opened.entries.map { GTKTest.text($0) }, ["", "", ""])
        withExtendedLifetime(opened.form) {}
    }

    // MARK: - Saved tokens

    func testSavedTokensListConnectedFirstWithChangePINOnlyWhenConnected() throws {
        let h = make(safeNet, saved: true)
        let away = Fixtures.certificate("CIOBANU MARIA", sha1: "999988887777", isEPass2003: true)
        h.controller.identityCards.rememberToken(away)
        h.controller.identityCards.rememberToken(safeNet)
        XCTAssertEqual(h.controller.orderedTokenPINs.map(\.holder), [safeNet.holder, away.holder])
        presentUSBTokenSettings(parent: window.widget, controller: h.controller)
        GTKTest.pump(0.5)
        let shown = try XCTUnwrap(GTKTest.visibleDialog(window)).widget
        let change = GTKTest.rows(shown, titled: L10n.text(.token_change_pin))
        XCTAssertEqual(change.map { gtk_widget_get_sensitive($0) }, [1, 0])
        XCTAssertTrue(GTKTest.contains(shown, text: L10n.text(.token_change_connect)))
        XCTAssertEqual(GTKTest.texts(shown).filter { $0 == L10n.text(.token_status_connected) }.count, 1)
        GTKTest.scrollIntoView(change[1])
        try GTKTest.captureEvidence("saved-tokens")
        GTKTest.activateRow(change[0])
        GTKTest.pump(0.5)
        let form = try XCTUnwrap(GTKTest.visibleDialog(window))
        XCTAssertTrue(GTKTest.contains(form.widget, text: L10n.text(.token_change_scope)))
        // The change deletes the saved entry, and with it the row the form came from.
        let account = try XCTUnwrap(safeNet.linuxPINCredentialID)
        h.controller.forgetPIN(forCertificateID: account)
        XCTAssertTrue(GTKTest.pump(until: { !h.controller.identityCards.tokenPINs.contains { $0.id == account } }))
        GTKTest.pump(0.5)
        XCTAssertEqual(GTKTest.rows(shown, titled: L10n.text(.token_change_pin)).count, 1)
        XCTAssertEqual(GTKTest.visibleDialog(window)?.raw, form.raw, "The page owns the form, not the row")
    }

    // MARK: - Change saved PIN

    private func account(_ certificate: SigningService.CertificateSummary) throws -> String {
        try XCTUnwrap(certificate.linuxPINCredentialID)
    }

    func testChangeSavedPINReplacesOnlyTheStoredValueWithoutTheToken() throws {
        for certificate in [safeNet, epass, Fixtures.safeNetChoices[1]] {
            let h = make(certificate, saved: true)
            let id = try account(certificate)
            h.monitor.emit(ReaderSnapshot())
            GTKTest.pump()
            XCTAssertTrue(h.controller.canReplaceSavedPIN(id), "It works with the token away")
            h.controller.replaceSavedPIN(account: id)
            let prompt = try XCTUnwrap(h.pinRequests.last)
            XCTAssertTrue(prompt.request.replacing && prompt.request.saveOnly)
            XCTAssertFalse(prompt.request.purpose.contains(old))
            XCTAssertEqual(prompt.request.certificateFingerprint?.lowercased(), certificate.der.sha256().hexString.lowercased())
            h.controller.replaceSavedPIN(account: id)
            XCTAssertEqual(h.pinRequests.count, 1, "One form at a time")
            prompt.answer(PinEntry(pin: fresh, remember: true))
            XCTAssertTrue(h.settle(until: { !h.toasts.isEmpty }, timeout: 3))
            XCTAssertEqual(h.toasts, [L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)])
            XCTAssertEqual(h.vault.stored, [id: fresh])
            XCTAssertTrue(h.vault.loads.isEmpty, "The old value is never read")
            XCTAssertTrue(h.signer.signed.isEmpty && h.confirmations.isEmpty)
            XCTAssertTrue(h.controller.identityCards.tokenPINs.contains { $0.id == id })
            h.controller.shutdown()
        }
    }

    func testChangeSavedPINNeedsASavedPINOfANativeTokenOrCard() throws {
        let h = make(safeNet)
        let id = try account(safeNet)
        XCTAssertFalse(h.controller.canReplaceSavedPIN(id))
        h.controller.replaceSavedPIN(account: id)
        let card = String(repeating: "c", count: 40)
        h.controller.identityCards.register(card)
        XCTAssertFalse(h.controller.canReplaceSavedPIN(card))
        for client in [Fixtures.safeNetClientChoices[0], Fixtures.cryptoMateChoices[0]] {
            h.controller.identityCards.rememberToken(client)
            if let id = client.linuxPINCredentialID { XCTAssertFalse(h.controller.canReplaceSavedPIN(id)) }
        }
        XCTAssertTrue(h.pinRequests.isEmpty)
        h.vault.stored[card] = "1234"
        h.controller.identityCards.register(card, pin: true)
        XCTAssertTrue(h.controller.canReplaceSavedPIN(card))
        h.controller.replaceSavedPIN(account: card)
        try XCTUnwrap(h.pinRequests.last).answer(PinEntry(pin: "5678", remember: true))
        XCTAssertTrue(h.settle(until: { h.vault.stored[card] == "5678" }, timeout: 3))
        XCTAssertEqual(h.bridge.forgotten, [card], "The browser's approval of the old PIN ends")
    }

    func testChangeSavedPINWritesNothingAfterADeletionOrALock() throws {
        let id = try account(safeNet)
        let withdrawals: [(ControllerHarness) -> Void] = [
            { $0.controller.forgetPIN(forCertificateID: id) },
            { $0.controller.forgetAllPINs() },
            { $0.controller.identityCards.lock() },
        ]
        for withdraw in withdrawals {
            let h = make(safeNet, saved: true)
            h.controller.replaceSavedPIN(account: id)
            let prompt = try XCTUnwrap(h.pinRequests.last)
            var closed = 0
            prompt.request.presented? { closed += 1; prompt.answer(nil) }
            withdraw(h)
            XCTAssertTrue(h.settle(until: { closed > 0 }, timeout: 3))
            XCTAssertEqual(closed, 1, "The form closes by itself")
            XCTAssertTrue(h.vault.saves.isEmpty)
            h.controller.shutdown()
            // The same with a form that answers late.
            let late = make(safeNet, saved: true)
            late.controller.replaceSavedPIN(account: id)
            withdraw(late)
            try XCTUnwrap(late.pinRequests.last).answer(PinEntry(pin: fresh, remember: true))
            late.settle(timeout: 0.5)
            XCTAssertTrue(late.vault.saves.isEmpty)
            XCTAssertFalse(late.toasts.contains(L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
            late.controller.shutdown()
        }
        // Deleted by another program: the keyring is asked again before anything is written.
        let h = make(safeNet, saved: true)
        h.controller.replaceSavedPIN(account: id)
        h.vault.stored = [:]
        try XCTUnwrap(h.pinRequests.last).answer(PinEntry(pin: fresh, remember: true))
        XCTAssertTrue(h.settle(until: { !h.toasts.isEmpty }, timeout: 3))
        XCTAssertTrue(h.vault.saves.isEmpty && h.vault.stored.isEmpty)
        XCTAssertFalse(h.toasts.contains(L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)))
    }

    func testAFailedSaveIsSaidAndOffersTheFormAgain() throws {
        let h = make(safeNet, saved: true)
        let id = try account(safeNet)
        h.vault.saveFails = true
        h.controller.replaceSavedPIN(account: id)
        try XCTUnwrap(h.pinRequests.last).answer(PinEntry(pin: fresh, remember: true))
        XCTAssertTrue(h.settle(until: { h.pinRequests.count == 2 }, timeout: 3))
        XCTAssertNotNil(h.pinRequests[1].request.saveProblem)
        XCTAssertTrue(h.toasts.isEmpty, "Never claimed as saved")
        h.vault.saveFails = false
        h.pinRequests[1].answer(PinEntry(pin: fresh, remember: true))
        XCTAssertTrue(h.settle(until: { h.vault.stored[id] == self.fresh }, timeout: 3))
        XCTAssertTrue(h.settle(until: { h.toasts == [L10n.text(.ui_the_pin_is_saved_in_gnome_keyring)] }, timeout: 3))
    }

    func testTheSavedPINFormAsksTwiceAndCanBeWithdrawn() throws {
        var request = PinRequest(holder: "TEST", purpose: "TEST", attemptsLeft: nil, canRemember: false, vaultProblem: nil,
                                 tokenPIN: .safeNetUser, certificateFingerprint: safeNet.der.sha256().hexString)
        request.saveOnly = true
        request.replacing = true
        var close: (() -> Void)?
        request.presented = { close = $0 }
        var answers: [PinEntry?] = []
        presentPINDialog(parent: window.widget, request: request) { answers.append($0) }
        GTKTest.pump(0.4)
        let first = try XCTUnwrap(GTKTest.visibleDialog(window))
        XCTAssertEqual(String(cString: adw_alert_dialog_get_heading(first.cast())), L10n.text(.saved_pin_change))
        XCTAssertTrue(GTKTest.contains(first.widget, text: Format.fingerprint(safeNet.der.sha256().hexString)))
        let fields = GTKTest.widgets(first.widget, ofType: gtk_password_entry_get_type())
        XCTAssertEqual(fields.count, 2)
        let focus = try XCTUnwrap(gtk_window_get_focus(window))
        XCTAssertTrue(focus == fields[0] || gtk_widget_is_ancestor(focus, fields[0]) != 0, "Typing goes to the PIN")
        func enabled() -> Bool { adw_alert_dialog_get_response_enabled(first.cast(), "sign") != 0 }
        GTKTest.setText(fields[0], fresh)
        XCTAssertFalse(enabled())
        GTKTest.setText(fields[1], "87651235")
        XCTAssertFalse(enabled())
        let mismatch = try XCTUnwrap(GTKTest.widgets(first.widget, ofType: gtk_label_get_type()).first {
            String(cString: gtk_label_get_text($0.opaque)) == L10n.text(.pin_change_mismatch)
        })
        XCTAssertNotEqual(gtk_widget_get_visible(mismatch), 0)
        try GTKTest.captureEvidence("saved-pin-change-mismatch")
        GTKTest.setText(fields[1], fresh)
        XCTAssertEqual(gtk_widget_get_visible(mismatch), 0)
        XCTAssertTrue(enabled())
        GTKTest.respond(first, "sign")
        XCTAssertEqual(answers.compactMap { $0?.pin }, [fresh])
        GTKTest.dismissDialogs(window)
        presentPINDialog(parent: window.widget, request: request) { answers.append($0) }
        close?()
        XCTAssertTrue(GTKTest.pump(until: { answers.count == 2 && GTKTest.visibleDialog(self.window) == nil }))
        XCTAssertNil(answers[1])
    }

    // MARK: - Demo

    func testDemoTokensShowEveryOutcomeWithoutAKeyringOrReader() throws {
        let demo = DemoMode("tokens")
        XCTAssertEqual(demo.snapshot.slots.map(\.name), DemoTokens.readers)
        XCTAssertEqual(DemoTokens.readers.compactMap { demo.certificates[$0]?.tokenFamily }, [.idPrime, .ePass2003])
        XCTAssertEqual(demo.savedTokens.count, 2)
        let kinds = ["changed", "postcheck", "wrong", "blocked", "unknown"].map { DemoTokens.outcome($0).result.kind }
        XCTAssertEqual(kinds, [.changed, .changedPostcheckUnavailable, .wrongCurrent, .blocked, .changeOutcomeUnknown])
    }
}
