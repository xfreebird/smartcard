import CAdwaita
import Foundation
import MoldSignKit

/// A single approval for one login certificate. Never consults the signing PIN vault.
final class HUBLoginDialog {
    let attempt: RomanianHUB.Attempt
    private let finished: (URL?) -> Void
    private let dialog = adw_dialog_new()!
    private let body = vbox(spacing: 12)
    private let status = label("", wrap: true)
    private var entry: Widget?
    private var operation: Task<Void, Never>?
    private var active = true

    init(attempt: RomanianHUB.Attempt, finished: @escaping (URL?) -> Void) {
        self.attempt = attempt
        self.finished = finished
    }

    func present(readers: [HUBReader], phone: PhoneSignerComputerSession? = nil, parent: Widget) {
        adw_dialog_set_title(dialog, L10n.text(.hub_cei_login))
        adw_dialog_set_content_width(dialog, 440)
        adw_dialog_set_content_height(dialog, 354)
        let toolbar = adw_toolbar_view_new()!
        adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)
        margins(body, 16)
        append(body, label(RomanianHUB.authenticationHost, classes: ["heading"], wrap: true))
        append(body, status)
        adw_toolbar_view_set_content(toolbar.opaque, scrolledPage(body))
        adw_dialog_set_child(dialog, toolbar)
        onSignal(dialog, "closed") { [weak self] in self?.finish(nil, close: false) }
        adw_dialog_present(dialog, parent)
        after(milliseconds: 300_000) { [weak self] in self?.cancel() }
        if readers.count == 1 && phone == nil {
            identify(readers[0])
        } else {
            setLabel(status, L10n.text(.phone_source_label))
            let choices = vbox(spacing: 8)
            for reader in readers {
                append(choices, button(reader.name) { [weak self] in
                    setVisible(choices, false)
                    self?.identify(reader)
                })
            }
            if let phone {
                append(choices, button(L10n.text(.phone_source_phone) + " · " + phone.phoneName) { [weak self] in
                    setVisible(choices, false)
                    self?.login(phone)
                })
            }
            append(body, choices)
        }
    }

    private func login(_ phone: PhoneSignerComputerSession) {
        guard active, operation == nil, phone.supportsHUB else { cancel(); return }
        setLabel(status, phone.phoneName)
        operation = Task.detached { [weak self] in
            let destination = try? await phone.requestHUBLogin()
            onMain { [weak self] in
                guard let self, self.active else { return }
                guard let destination, phone.isOpen, ContinuousClock.now < self.attempt.expiry else {
                    self.fail(L10n.text(.hub_failed))
                    return
                }
                self.finish(destination)
            }
        }
    }

    func cancel() { finish(nil) }

    private func finish(_ destination: URL?, close: Bool = true) {
        guard active else { return }
        active = false
        operation?.cancel()
        if let entry { gtk_editable_set_text(entry.opaque, "") }
        if close { adw_dialog_force_close(dialog) }
        finished(destination)
    }

    private func run<T>(_ reader: HUBReader, work: @escaping () throws -> T,
                        complete: @escaping (HUBLoginDialog, Result<T, Error>) -> Void) {
        guard active, operation == nil, ContinuousClock.now < attempt.expiry, reader.begin() else {
            cancel()
            return
        }
        setLabel(status, L10n.text(.ui_reading_the_card))
        operation = Task.detached { [weak self] in
            let result = Result { try Task.checkCancellation(); return try work() }
            onMain { [weak self] in
                reader.end()
                guard let self, self.active else { return }
                self.operation = nil
                guard ContinuousClock.now < self.attempt.expiry else { self.cancel(); return }
                complete(self, result)
            }
        }
    }

    private func identify(_ reader: HUBReader) {
        run(reader, work: reader.identify) { view, result in
            switch result {
            case .success(let identity): view.approve(reader, identity: identity)
            case .failure: view.fail(L10n.text(.hub_certificate_failed))
            }
        }
    }

    private func approve(_ reader: HUBReader, identity: SigningService.CertificateSummary) {
        setLabel(status, reader.name)
        append(body, label(identity.holder, classes: ["title-3"], wrap: true))
        let input = adw_password_entry_row_new()!
        entry = input
        adw_preferences_row_set_title(input.cast(), L10n.text(.hub_pin))
        let fields = boxedList()
        gtk_list_box_append(fields.opaque, input)
        append(body, fields)
        append(body, label(L10n.text(.hub_pin_hint), wrap: true))
        let actions = hbox(spacing: 8)
        gtk_widget_set_halign(actions, GTK_ALIGN_END)
        let cancel = button(L10n.text(.ui_cancel)) { [weak self] in self?.cancel() }
        append(actions, cancel)
        let submit = gtk_button_new_with_label(L10n.text(.hub_cei_login))!
        addClasses(submit, ["suggested-action"])
        setSensitive(submit, false)
        append(actions, submit)
        append(body, actions)
        func value() -> String { String(cString: gtk_editable_get_text(input.opaque)) }
        onSignal(input, "changed") { setSensitive(submit, RomanianCEIProfile.PINRole.authentication.accepts(value())) }
        onSignal(submit, "clicked") { [weak self] in
            guard let self, self.active, self.entry != nil else { return }
            let pin = value()
            guard RomanianCEIProfile.PINRole.authentication.accepts(pin) else { return }
            gtk_widget_grab_focus(cancel)
            self.entry = nil
            gtk_editable_set_text(input.opaque, "")
            setSensitive(input, false)
            setSensitive(submit, false)
            self.run(reader, work: { try reader.authenticate(identity.der, pin) }) { view, result in
                switch result {
                case .success(let url): view.finish(url)
                case .failure(CardError.pinBlocked): view.fail(L10n.text(.hub_pin_blocked))
                case .failure(let error):
                    if case CardError.wrongPIN = error {
                        let text = UserFacingError.describe(error)
                        view.fail([text.message, text.recovery].filter { !$0.isEmpty }.joined(separator: " "))
                    } else {
                        view.fail(L10n.text(.hub_failed))
                    }
                }
            }
        }
        adw_entry_row_set_activates_default(input.cast(), 1)
        adw_dialog_set_default_widget(dialog, submit)
        gtk_widget_grab_focus(input)
    }

    private func fail(_ message: String) {
        addClasses(status, ["error"])
        setLabel(status, message)
        announce(status, message)
    }
}
