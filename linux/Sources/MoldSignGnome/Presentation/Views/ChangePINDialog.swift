import CAdwaita
import Foundation
import MoldSignKit

/// Change the PIN of the card or USB token in a reader: the current PIN, the new one twice, then the device's own
/// steps. The dialog stays open while the device is at work and says in plain words how the change ended.
/// The PINs live only in its three entries while it is open; for a token the new one also waits, after a
/// confirmed change, for the separate choice to save it. A token's form adds the device, its public attempt
/// counter, live requirements and one Show/Hide control.
final class ChangePINDialog {
    private let dialog: UnsafeMutablePointer<AdwDialog>
    private let controller: AppController
    private let target: AppController.PINChangeTarget
    private let current: Widget
    private let new: Widget
    private let repeated: Widget
    private let form: Widget
    private let hint: Widget
    private let progress: Widget
    private let progressLabel: Widget
    private let spinner: Widget
    private let result: Widget
    private let cancel: Widget
    private let submit: Widget
    /// The token's header, counter, requirements and Show/Hide control; nil for an identity card.
    private struct TokenForm {
        let certificate: SigningService.CertificateSummary
        let status: Widget
        let reveal: Widget
        let checks: [(icon: Widget, text: Widget)]
        let save: Widget
    }
    private var token: TokenForm?
    private var retries: TokenPINRetries?
    private var changedPIN: String?
    private var resultSaysAttempts = false
    private var savingPIN = false
    private var running = false
    private var finished = false
    private var open = true
    private var filtering = false
    private var observer: Int?

    private var deviceHeader: Widget?

    init?(controller: AppController, target: AppController.PINChangeTarget, parent: Widget, closed: @escaping () -> Void) {
        guard controller.canChangePIN(for: target), let device = controller.pinChangeCard(target) else { return nil }
        self.controller = controller
        self.target = target
        current = adw_password_entry_row_new()!
        new = adw_password_entry_row_new()!
        repeated = adw_password_entry_row_new()!
        dialog = adw_dialog_new()!
        let title = L10n.text(target.family == nil ? .pin_change_title : .token_change_pin)
        adw_dialog_set_title(dialog, title)
        adw_dialog_set_content_width(dialog, 440)
        let header = adw_header_bar_new()!
        adw_header_bar_set_title_widget(header.opaque, label(title, classes: ["heading"]))

        result = vbox(spacing: 6)
        hint = label("", classes: ["warning", "caption"], wrap: true)
        let titles: [L10n.Key] = target.family == nil ? [.pin_change_current, .pin_change_new, .pin_change_repeat]
            : [.token_change_current, .token_change_new, .token_change_repeat]
        for (entry, key) in zip([current, new, repeated], titles) {
            adw_preferences_row_set_title(entry.cast(), escapeMarkup(L10n.text(key)))
        }
        adw_entry_row_set_activates_default(repeated.cast(), 1)
        // Rows keep their titles while a PIN is typed, so the three fields stay told apart.
        let fields = boxedList()
        for entry in [current, new, repeated] { gtk_list_box_append(fields.opaque, entry) }
        if let family = target.family {
            let status = label("", classes: ["caption"], wrap: true)
            gtk_widget_set_name(status, "token-pin-status")
            gtk_widget_set_hexpand(status, 1)
            let reveal = gtk_button_new_with_label(L10n.text(.ui_show))!
            addClasses(reveal, ["flat"])
            gtk_widget_set_name(reveal, "pin-reveal")
            gtk_widget_set_halign(reveal, GTK_ALIGN_END)
            let checks = [L10n.Key.token_change_check_length, .token_change_check_different, .token_change_check_match].map { key in
                (icon: image("content-loading-symbolic", classes: ["dim-label"]), text: label(L10n.text(key), classes: ["caption"], wrap: true))
            }
            let list = vbox(spacing: 4, checks.map { hbox(spacing: 8, [$0.icon, $0.text]) })
            gtk_widget_set_margin_start(list, 6)
            let save = button(L10n.text(.token_change_save_new), classes: ["pill"]) {}
            gtk_widget_set_halign(save, GTK_ALIGN_CENTER)
            setVisible(save, false)
            token = TokenForm(certificate: device.certificate, status: status, reveal: reveal, checks: checks, save: save)
            form = vbox(spacing: 12, [hbox(spacing: 8, [status, reveal]), fields, list, hint,
                                      label(L10n.text(.token_change_scope), classes: ["dim-label", "caption"], wrap: true)])
            // One control shows all three fields, so the rows' own eye buttons go.
            for entry in [current, new, repeated] {
                for child in descendants(of: entry) where isWidget(child, gtk_button_get_type()) { setVisible(child, false) }
            }
            let holder = label(device.certificate.holder, wrap: true)
            let reader = label(device.card.reader, classes: ["dim-label", "caption"], wrap: true)
            let fingerprint = fingerprintLabel(device.certificate.der.sha256().hexString)
            let identity = vbox(spacing: 2, [label(family.signingDeviceName, classes: ["heading"]), holder, reader, fingerprint])
            gtk_widget_set_valign(identity, GTK_ALIGN_CENTER)
            gtk_widget_set_hexpand(identity, 1)
            deviceHeader = hbox(spacing: 14, [tokenIllustration(family), identity])
        } else {
            form = vbox(spacing: 12, [label(L10n.text(.pin_change_intro), classes: ["dim-label"], wrap: true), fields, hint])
        }
        spinner = gtk_spinner_new()!
        progressLabel = label("")
        progress = hbox(spacing: 8, [spinner, progressLabel])
        let content = vbox(spacing: 16, [deviceHeader, result, token?.save, form, token == nil ? progress : nil].compactMap { $0 })
        margins(content, 24)

        cancel = button(L10n.text(.ui_cancel), classes: ["pill"]) {}
        submit = button(title, classes: ["suggested-action", "pill"]) {}
        let actions = hbox(spacing: 12, [cancel, submit])
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        margins(actions, 16)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, header)
        if token != nil {   // above the buttons, in sight however far the form is scrolled
            margins(progress, 16)
            adw_toolbar_view_add_bottom_bar(toolbar.opaque, progress)
        }
        adw_toolbar_view_add_bottom_bar(toolbar.opaque, actions)
        adw_toolbar_view_set_content(toolbar.opaque, target.family == nil ? content : scrolledForm(content))
        adw_dialog_set_child(dialog, toolbar)
        adw_dialog_set_default_widget(dialog, submit)

        for (entry, digitsOnly) in [(current, false), (new, true), (repeated, true)] {
            onSignal(entry, "changed") { [weak self] in self?.typed(entry, digitsOnly: digitsOnly) }
        }
        onSignal(cancel, "clicked") { [weak self] in
            guard let self else { return }
            // Until the PIN is sent, Cancel stops the change; the form closes when the token has been let go.
            if self.running { controller.cancelTokenPINChange() } else { _ = adw_dialog_close(self.dialog) }
        }
        onSignal(submit, "clicked") { [weak self] in
            guard let self else { return }
            if self.finished { _ = adw_dialog_close(self.dialog) } else { self.start() }
        }
        if let token {
            onSignal(token.reveal, "clicked") { [weak self] in
                guard let self else { return }
                self.reveal(!self.revealed)
            }
            onSignal(token.save, "clicked") { [weak self] in self?.saveChangedPIN() }
        }
        onSignal(dialog, "close-attempt") { [weak self] in
            if self?.running == true { controller.cancelTokenPINChange() }
        }
        onSignal(dialog, "closed") { [weak self] in
            self?.open = false
            self?.changedPIN = nil
            self?.clear()
            if let observer = self?.observer { controller.unobserve(observer) }
            closed()
        }
        observer = controller.observe { [weak self] in self?.controllerChanged() }
        refresh()
        adw_dialog_set_focus(dialog, current)
        adw_dialog_present(dialog, parent)
        // The menu this opens from takes the focus back while it closes: the first digits typed would be lost.
        after(milliseconds: 250) { [weak self] in
            guard let self, self.open, !self.running, !self.finished,
                  [self.current, self.new, self.repeated].allSatisfy({ self.text($0).isEmpty }) else { return }
            gtk_widget_grab_focus(self.current)
        }
        if target.family != nil {
            controller.readTokenPINStatus(for: target) { [weak self] status in
                guard let self, self.open, !self.finished, self.retries == nil else { return }
                self.retries = status
                self.refresh()
            }
        }
    }

    // MARK: - Token form

    private var revealed = false

    private func reveal(_ on: Bool) {
        guard let token else { return }
        revealed = on
        for entry in [current, new, repeated] {
            guard let text = gtk_editable_get_delegate(entry.opaque) else { continue }
            gtk_text_set_visibility(text.raw.assumingMemoryBound(to: GtkText.self), on ? 1 : 0)
        }
        gtk_button_set_label(token.reveal.cast(), L10n.text(on ? .pin_hide : .ui_show))
    }

    /// Fewer than two attempts: the core would refuse, so the form says it first.
    private var tooFewAttempts: Bool {
        guard target.family != nil, let retries, retries.meaning == .remaining, let left = retries.value else { return false }
        return left < 2
    }

    private func refreshTokenForm() {
        guard let token else { return }
        let (old, fresh, again) = (text(current), text(new), text(repeated))
        let digits = fresh.utf8.allSatisfy { (48...57).contains($0) }
        let met: [Bool?] = [fresh.isEmpty ? nil : (8...16).contains(fresh.utf8.count) && digits,
                            fresh.isEmpty || old.isEmpty ? nil : fresh != old,
                            again.isEmpty ? nil : again == fresh]
        for (check, state) in zip(token.checks, met) {
            let icon = state == nil ? "content-loading-symbolic" : state == true ? "object-select-symbolic" : "window-close-symbolic"
            gtk_image_set_from_icon_name(check.icon.opaque, icon)
            setClass(check.icon, "dim-label", state == nil)
            setClass(check.icon, "success", state == true)
            setClass(check.icon, "error", state == false)
            setClass(check.text, "dim-label", state == nil)
        }
        var line = ""
        if let retries {
            if retries.meaning == .remaining, let left = retries.value {
                line = tooFewAttempts ? L10n.text(left == 0 ? .token_change_blocked : .token_change_low)
                    : localized(.ui_attempts_remaining_value, String(left))
                setClass(token.status, "warning", left <= 2)
            } else if let maximum = retries.maximum {
                line = localized(.token_change_limit, String(maximum))
            }
        }
        setLabel(token.status, resultSaysAttempts && !tooFewAttempts ? "" : line)   // said once
        setClass(token.status, "dim-label", !tooFewAttempts)
        setVisible(token.save, changedPIN != nil)
        setSensitive(token.save, !savingPIN && (controller.isDemo || controller.vaultProblem == nil))
    }

    /// Only after a confirmed change, and only when asked: the ordinary protected vault, the account signing uses.
    private func saveChangedPIN() {
        guard let token, let pin = changedPIN, !savingPIN else { return }
        savingPIN = true
        refresh()
        controller.saveChangedTokenPIN(pin, for: token.certificate) { [weak self] saved in
            guard let self else { return }
            self.savingPIN = false
            guard self.open else { return }
            if saved { self.changedPIN = nil }
            let line = L10n.text(saved ? .ui_the_pin_is_saved_in_gnome_keyring : .token_saved_pin_save_failed)
            append(self.result, label(line, classes: saved ? ["success"] : ["warning"], wrap: true))
            announce(self.dialog, line)
            self.refresh()
        }
    }

    private func text(_ entry: Widget) -> String { String(cString: gtk_editable_get_text(entry.opaque)) }

    private func clear() {
        for entry in [current, new, repeated] { gtk_editable_set_text(entry.opaque, "") }
    }

    /// Eight characters at most; the new PIN takes digits only.
    private func typed(_ entry: Widget, digitsOnly: Bool) {
        // A token's PIN is taken exactly as typed; the requirements below the fields say what is missing.
        guard target.family == nil else { return refresh() }
        guard !filtering else { return }
        let value = text(entry)
        let kept = String(value.filter { digitsOnly ? ("0"..."9").contains($0) : $0.isASCII && !$0.isWhitespace }
            .prefix(CardPINRules.length))
        if kept != value {
            filtering = true
            gtk_editable_set_text(entry.opaque, kept)
            gtk_editable_set_position(entry.opaque, -1)
            filtering = false
        }
        refresh()
    }

    private var canSubmit: Bool {
        guard open, !finished, !running, controller.canChangePIN(for: target) else { return false }
        let (old, fresh) = (text(current), text(new))
        if target.family != nil {
            return !tooFewAttempts && controller.tokenPINIssue(target, current: old, new: fresh, confirmation: text(repeated)) == nil
        }
        return CardPINRules.isChangeableCurrent(old) && CardPINRules.isValidNew(fresh)
            && fresh == text(repeated) && fresh != old
    }

    private func refresh() {
        let (old, fresh, again) = (text(current), text(new), text(repeated))
        var problem: String?
        if token != nil {
            refreshTokenForm()
        } else if fresh.count == CardPINRules.length, fresh == old {
            problem = L10n.text(.pin_change_same)
        } else if !again.isEmpty, again.count >= fresh.count, again != fresh {
            problem = L10n.text(.pin_change_mismatch)
        } else if !old.isEmpty, old.count < CardPINRules.length, !fresh.isEmpty {
            problem = L10n.text(.pin_change_current_length)
        }
        setLabel(hint, problem ?? "")
        setVisible(hint, problem != nil && !finished)
        setVisible(form, !finished)
        setSensitive(form, !running)
        setVisible(progress, running)
        setVisible(cancel, !finished)
        setSensitive(cancel, !running || controller.canCancelTokenPINChange)
        gtk_button_set_label(submit.cast(), L10n.text(finished ? .ui_close : target.family == nil ? .pin_change_title : .token_change_pin))
        setSensitive(submit, finished || canSubmit)
        adw_dialog_set_can_close(dialog, running ? 0 : 1)
    }

    private func controllerChanged() {
        guard open, !finished else { return }
        if running {
            if let step = controller.pinChangeStep { setLabel(progressLabel, ChangePINText.step(step)) }
            if let step = controller.tokenPINChangeStep { setLabel(progressLabel, ChangePINText.step(step)) }
            setSensitive(cancel, controller.canCancelTokenPINChange)
        } else if controller.pinChangeCard(target) == nil {
            show(.unavailable)
        } else {
            setSensitive(submit, canSubmit)
        }
    }

    private func start() {
        guard canSubmit else { return }
        running = true
        resultSaysAttempts = false
        clearBox(result)
        setLabel(progressLabel, target.family == nil ? ChangePINText.step(PINChangeStep.checkingCard)
            : ChangePINText.step(TokenPINChangeStep.checkingCard))
        gtk_spinner_start(spinner.opaque)
        reveal(false)
        refresh()
        let done: (AppController.PINChangeOutcome) -> Void = { [weak self] outcome in
            guard let self else { return }
            self.running = false
            gtk_spinner_stop(self.spinner.opaque)
            guard self.open else { return }
            if case .tokenCancelled = outcome {
                self.refresh()
                _ = adw_dialog_close(self.dialog)
                return
            }
            self.show(outcome)
        }
        if target.family != nil {
            controller.changeTokenPIN(for: target, current: text(current), new: text(new), confirmation: text(repeated),
                                      completion: done)
        } else {
            controller.changeCardPIN(for: target, current: text(current), new: text(new), completion: done)
        }
    }

    private func show(_ outcome: AppController.PINChangeOutcome) {
        finished = ChangePINText.isFinal(outcome) || controller.pinChangeCard(target) == nil
        var succeeded = false
        switch outcome {
        case .changed: succeeded = true
        case .token(let answer, _):
            succeeded = answer.kind == .changed || answer.kind == .changedPostcheckUnavailable
            if succeeded { changedPIN = text(new) }
            if let left = answer.remaining {
                retries = TokenPINRetries(meaning: .remaining, value: left)
                resultSaysAttempts = answer.kind == .wrongCurrent
            }
        default: break
        }
        if finished {
            clear()
        } else if case .stopped(.wrongPIN, _) = outcome {
            // The typed current PIN was refused: it is typed again, never sent again as it is.
            gtk_editable_set_text(current.opaque, "")
        } else if case .token(let answer, _) = outcome, answer.kind == .wrongCurrent {
            gtk_editable_set_text(current.opaque, "")
        }
        let lines = ChangePINText.lines(outcome, family: target.family)
        clearBox(result)
        let icon = image(succeeded ? "object-select-symbolic" : "dialog-warning-symbolic", classes: [succeeded ? "success" : "warning"])
        gtk_widget_set_valign(icon, GTK_ALIGN_START)
        let texts = vbox(spacing: 6)
        gtk_widget_set_hexpand(texts, 1)
        for (index, line) in lines.enumerated() {
            let row = label(line, classes: index == 0 ? ["heading"] : ["dim-label"], wrap: true)
            gtk_widget_set_hexpand(row, 1)
            append(texts, row)
        }
        append(result, hbox(spacing: 8, [icon, texts]))
        announce(dialog, lines.joined(separator: " "))
        refresh()
        if !finished, text(current).isEmpty { gtk_widget_grab_focus(current) }
    }
}

/// Opens the form from a list that is rebuilt while the form is open; the form lives until it closes.
func showChangePIN(controller: AppController, target: AppController.PINChangeTarget, parent: Widget) {
    var form: ChangePINDialog?
    form = ChangePINDialog(controller: controller, target: target, parent: parent) { form = nil }
    _ = form
}

private func isWidget(_ widget: Widget, _ type: GType) -> Bool {
    g_type_check_instance_is_a(widget.cast(GTypeInstance.self), type) != 0
}

private func descendants(of root: Widget) -> [Widget] {
    var found = [Widget]()
    var child = gtk_widget_get_first_child(root)
    while let current = child {
        found.append(current)
        found += descendants(of: current)
        child = gtk_widget_get_next_sibling(current)
    }
    return found
}

/// A token's form is taller than an identity card's: it scrolls in a low window and otherwise keeps its height.
private func scrolledForm(_ content: Widget) -> Widget {
    let scroll = gtk_scrolled_window_new()!
    gtk_scrolled_window_set_policy(scroll.opaque, GTK_POLICY_NEVER, GTK_POLICY_AUTOMATIC)
    gtk_scrolled_window_set_propagate_natural_height(scroll.opaque, 1)
    gtk_scrolled_window_set_child(scroll.opaque, content)
    return scroll
}

/// The words for a PIN change, from the rules the core shares with the other apps.
enum ChangePINText {
    static func step(_ step: PINChangeStep) -> String {
        switch step {
        case .checkingCard: return L10n.text(.pin_change_step_card)
        case .checkingCurrentPIN: return L10n.text(.pin_change_step_current)
        case .changing(let reference):
            return localized(.pin_change_step_changing, String((CardPINReference.changeOrder.firstIndex(of: reference) ?? 0) + 1))
        case .done: return L10n.text(.pin_change_done)
        }
    }

    static func step(_ step: TokenPINChangeStep) -> String {
        switch step {
        case .checkingCard, .readingStatus: return L10n.text(.token_change_step_token)
        case .changing: return L10n.text(.token_change_step_changing)
        case .done: return L10n.text(.pin_change_done)
        }
    }

    /// False while another try with the typed PINs can still help: a wrong or refused PIN, a card that went away.
    static func isFinal(_ outcome: AppController.PINChangeOutcome) -> Bool {
        switch outcome {
        case .changed, .unavailable: return true
        case .failed, .savedPINKept, .tokenCancelled: return false
        case .token(let result, _):
            switch result.kind {
            // The person may correct the PIN and submit again, as a new action.
            case .wrongCurrent, .policyRefusedUnchanged, .stoppedBeforeChange, .notStarted, .cancelledBeforeSecret: return false
            case .blocked, .authenticationUnknown, .changeOutcomeUnknown, .changed, .changedPostcheckUnavailable: return true
            }
        case .tokenStopped(let stop, _):
            switch stop {
            case .input, .statusUnknown: return false
            default: return true
            }
        case .stopped(let error, _):
            return !error.messages.contains { message in
                switch message {
                case .runAgain, .wrongPIN, .newPINFormat, .currentPINLength, .newPINSameAsCurrent: return true
                default: return false
                }
            }
        }
    }

    /// What the dialog says, most important first.
    static func lines(_ outcome: AppController.PINChangeOutcome, family: TokenFamily? = nil) -> [String] {
        switch outcome {
        case .changed(let counters, let saved):
            var lines = [L10n.text(.pin_change_done)]
            if let counters {
                lines.append(localized(.pin_change_attempts, String(counters.triesLeft), String(counters.maxTries)))
            }
            return lines + savedLines(saved)
        case .stopped(let error, let saved): return error.messages.map(text) + savedLines(saved)
        case .failed(let message, let recovery): return [message, recovery].filter { !$0.isEmpty }
        case .unavailable: return [L10n.text(family == nil ? .pin_change_reader_only : .token_change_connect)]
        case .token(let result, let removed): return lines(result) + savedLines(removed ? .delete : .keep)
        case .tokenStopped(let stop, let removed): return [text(stop)] + savedLines(removed ? .delete : .keep)
        case .tokenCancelled: return [L10n.text(.token_change_stopped)]
        case .savedPINKept: return [L10n.text(.token_change_saved_kept)]
        }
    }

    private static func lines(_ result: TokenPINChangeResult) -> [String] {
        switch result.kind {
        case .changed: return [L10n.text(.pin_change_done)]
        case .changedPostcheckUnavailable: return [L10n.text(.pin_change_done), L10n.text(.token_change_postcheck)]
        case .wrongCurrent:
            return [L10n.text(.token_change_wrong)] + (result.remaining.map { [localized(.ui_attempts_remaining_value, String($0))] } ?? [])
        case .blocked: return [L10n.text(.token_change_blocked)]
        case .authenticationUnknown, .changeOutcomeUnknown: return [L10n.text(.token_change_unknown)]
        case .policyRefusedUnchanged: return [L10n.text(.token_change_refused)]
        case .notStarted, .cancelledBeforeSecret, .stoppedBeforeChange: return [L10n.text(.token_change_stopped)]
        }
    }

    static func text(_ stop: TokenPINChangeStop) -> String {
        switch stop {
        case .input(.sameAsCurrent): return L10n.text(.pin_change_same)
        case .input(.confirmationMismatch): return L10n.text(.pin_change_mismatch)
        case .input(.newFormat): return L10n.text(.token_change_new) + ": " + L10n.text(.token_change_check_length)
        case .input: return L10n.text(.token_change_current_format)
        case .retryBudgetUnsafe(let left): return L10n.text(left == 0 ? .token_change_blocked : .token_change_low)
        case .unsupportedProfile, .preparation, .notLocalReader: return L10n.text(.token_change_unsupported)
        case .cardChanged, .statusUnknown, .consentRequired: return L10n.text(.token_change_unverified)
        }
    }

    private static func savedLines(_ saved: SavedPINAction) -> [String] {
        switch saved {
        case .keep: return []
        case .replace: return [L10n.text(.pin_change_saved_replaced)]
        case .delete: return [L10n.text(.pin_change_saved_deleted)]
        }
    }

    static func text(_ message: PINChangeMessage) -> String {
        switch message {
        case .newPINFormat: return L10n.text(.pin_change_new_format)
        case .currentPINLength: return L10n.text(.pin_change_current_length)
        case .newPINSameAsCurrent: return L10n.text(.pin_change_same)
        case .wrongPIN(let remaining): return localized(.pin_change_wrong, String(remaining))
        case .blocked: return L10n.text(.pin_change_blocked)
        case .anotherPINBlocked: return L10n.text(.pin_change_blocked_other)
        case .differentPIN(let remaining): return localized(.pin_change_different, String(remaining))
        case .refused(let status): return localized(.pin_change_refused, String(format: "%04X", status))
        case .interrupted: return L10n.text(.pin_change_interrupted)
        case .runAgain: return L10n.text(.pin_change_incomplete)
        case .signingUsesCurrentPIN: return L10n.text(.pin_change_still_current)
        case .signingMayUseNewPIN: return L10n.text(.pin_change_main_unknown)
        }
    }
}
