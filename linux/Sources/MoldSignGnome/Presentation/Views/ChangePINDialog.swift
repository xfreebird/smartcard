import CAdwaita
import Foundation
import MoldSignKit

/// Change the PIN of the card in the reader: the current PIN, the new one twice, then the card's own steps.
/// The dialog stays open while the card is at work and says in plain words how the change ended.
/// The PINs live only in its three entries while it is open.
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
    private var running = false
    private var finished = false
    private var open = true
    private var filtering = false
    private var observer: Int?

    init?(controller: AppController, target: AppController.PINChangeTarget, parent: Widget, closed: @escaping () -> Void) {
        guard controller.canChangeCardPIN, controller.pinChangeTarget == target else { return nil }
        self.controller = controller
        self.target = target
        current = adw_password_entry_row_new()!
        new = adw_password_entry_row_new()!
        repeated = adw_password_entry_row_new()!
        dialog = adw_dialog_new()!
        adw_dialog_set_title(dialog, L10n.text(.pin_change_title))
        adw_dialog_set_content_width(dialog, 440)
        let header = adw_header_bar_new()!
        adw_header_bar_set_title_widget(header.opaque, label(L10n.text(.pin_change_title), classes: ["heading"]))

        result = vbox(spacing: 6)
        hint = label("", classes: ["warning", "caption"], wrap: true)
        for (entry, key) in [(current, L10n.Key.pin_change_current), (new, .pin_change_new), (repeated, .pin_change_repeat)] {
            adw_preferences_row_set_title(entry.cast(), escapeMarkup(L10n.text(key)))
        }
        adw_entry_row_set_activates_default(repeated.cast(), 1)
        // Rows keep their titles while a PIN is typed, so the three fields stay told apart.
        let fields = boxedList()
        for entry in [current, new, repeated] { gtk_list_box_append(fields.opaque, entry) }
        form = vbox(spacing: 12, [label(L10n.text(.pin_change_intro), classes: ["dim-label"], wrap: true), fields, hint])
        spinner = gtk_spinner_new()!
        progressLabel = label("")
        progress = hbox(spacing: 8, [spinner, progressLabel])
        let content = vbox(spacing: 16, [result, form, progress])
        margins(content, 24)

        cancel = button(L10n.text(.ui_cancel), classes: ["pill"]) {}
        submit = button(L10n.text(.pin_change_title), classes: ["suggested-action", "pill"]) {}
        let actions = hbox(spacing: 12, [cancel, submit])
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        margins(actions, 16)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, header)
        adw_toolbar_view_add_bottom_bar(toolbar.opaque, actions)
        adw_toolbar_view_set_content(toolbar.opaque, content)
        adw_dialog_set_child(dialog, toolbar)
        adw_dialog_set_default_widget(dialog, submit)

        for (entry, digitsOnly) in [(current, false), (new, true), (repeated, true)] {
            onSignal(entry, "changed") { [weak self] in self?.typed(entry, digitsOnly: digitsOnly) }
        }
        onSignal(cancel, "clicked") { [weak self] in
            guard let self, !self.running else { return }
            _ = adw_dialog_close(self.dialog)
        }
        onSignal(submit, "clicked") { [weak self] in
            guard let self else { return }
            if self.finished { _ = adw_dialog_close(self.dialog) } else { self.start() }
        }
        onSignal(dialog, "closed") { [weak self] in
            self?.open = false
            self?.clear()
            if let observer = self?.observer { controller.unobserve(observer) }
            closed()
        }
        observer = controller.observe { [weak self] in self?.controllerChanged() }
        refresh()
        adw_dialog_set_focus(dialog, current)
        adw_dialog_present(dialog, parent)
    }

    private func text(_ entry: Widget) -> String { String(cString: gtk_editable_get_text(entry.opaque)) }

    private func clear() {
        for entry in [current, new, repeated] { gtk_editable_set_text(entry.opaque, "") }
    }

    /// Eight characters at most; the new PIN takes digits only.
    private func typed(_ entry: Widget, digitsOnly: Bool) {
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
        guard open, !finished, !running, controller.canChangeCardPIN, controller.pinChangeTarget == target else { return false }
        let (old, fresh) = (text(current), text(new))
        return CardPINRules.isChangeableCurrent(old) && CardPINRules.isValidNew(fresh)
            && fresh == text(repeated) && fresh != old
    }

    private func refresh() {
        let (old, fresh, again) = (text(current), text(new), text(repeated))
        var problem: String?
        if fresh.count == CardPINRules.length, fresh == old {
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
        setSensitive(cancel, !running)
        gtk_button_set_label(submit.cast(), L10n.text(finished ? .ui_close : .pin_change_title))
        setSensitive(submit, finished || canSubmit)
        adw_dialog_set_can_close(dialog, running ? 0 : 1)
    }

    private func controllerChanged() {
        guard open, !finished else { return }
        if running {
            if let step = controller.pinChangeStep { setLabel(progressLabel, ChangePINText.step(step)) }
        } else if controller.pinChangeTarget != target {
            show(.unavailable)
        } else {
            setSensitive(submit, canSubmit)
        }
    }

    private func start() {
        guard canSubmit else { return }
        running = true
        clearBox(result)
        setLabel(progressLabel, ChangePINText.step(.checkingCard))
        gtk_spinner_start(spinner.opaque)
        refresh()
        controller.changeCardPIN(for: target, current: text(current), new: text(new)) { [weak self] outcome in
            guard let self else { return }
            self.running = false
            gtk_spinner_stop(self.spinner.opaque)
            guard self.open else { return }
            self.show(outcome)
        }
    }

    private func show(_ outcome: AppController.PINChangeOutcome) {
        finished = ChangePINText.isFinal(outcome) || controller.pinChangeTarget != target
        if finished {
            clear()
        } else if case .stopped(.wrongPIN, _) = outcome {
            // The typed current PIN was refused: it is typed again, never sent again as it is.
            gtk_editable_set_text(current.opaque, "")
        }
        let lines = ChangePINText.lines(outcome)
        var succeeded = false
        if case .changed = outcome { succeeded = true }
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

    /// False while another try with the typed PINs can still help: a wrong or refused PIN, a card that went away.
    static func isFinal(_ outcome: AppController.PINChangeOutcome) -> Bool {
        switch outcome {
        case .changed, .unavailable: return true
        case .failed: return false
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
    static func lines(_ outcome: AppController.PINChangeOutcome) -> [String] {
        switch outcome {
        case .changed(let counters, let saved):
            var lines = [L10n.text(.pin_change_done)]
            if let counters {
                lines.append(localized(.pin_change_attempts, String(counters.triesLeft), String(counters.maxTries)))
            }
            return lines + savedLines(saved)
        case .stopped(let error, let saved): return error.messages.map(text) + savedLines(saved)
        case .failed(let message, let recovery): return [message, recovery].filter { !$0.isEmpty }
        case .unavailable: return [L10n.text(.pin_change_reader_only)]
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
