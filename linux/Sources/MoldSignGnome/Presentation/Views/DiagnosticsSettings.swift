import CAdwaita
import Foundation

/// Preferences › Diagnostics (spec/diagnostics.md): the log a person can send to the developer, and the
/// report about a device the app does not drive yet. Nothing leaves this computer unless the person saves a
/// copy and sends it. `say` shows a short message in the dialog; the second value brings the rows up to date.
func diagnosticsGroup(parent: Widget, controller: AppController,
                      say: @escaping (String) -> Void) -> (group: Widget, refresh: () -> Void) {
    let group = preferencesGroup(title: L10n.text(.diag_title), description: L10n.text(.diag_log_detail))
    let log = adw_switch_row_new()!
    adw_preferences_row_set_title(log.cast(), escapeMarkup(L10n.text(.diag_log)))
    groupAdd(group, log)
    let save = actionRow(title: L10n.text(.diag_save), icon: "document-save-symbolic")
    gtk_list_box_row_set_activatable(save.cast(), 1)
    groupAdd(group, save)
    let delete = actionRow(title: L10n.text(.diag_delete), icon: "user-trash-symbolic")
    gtk_list_box_row_set_activatable(delete.cast(), 1)
    groupAdd(group, delete)

    var updating = false
    onSignal(log, "notify::active") { _ in
        guard !updating else { return }
        controller.setDiagnosticLogEnabled(adw_switch_row_get_active(log.opaque) != 0)
    }
    onSignal(save, "activated") {
        guard controller.diagnosticLogHasContent else { return }
        chooseSaveLocation(parent: parent.cast(), title: L10n.text(.diag_save), name: "esemnbun-diagnostics.jsonl") { path in
            guard let path else { return }
            let saved = controller.saveDiagnosticLog(to: URL(fileURLWithPath: path))
            say(L10n.text(saved ? .protect_saved : .diag_save_failed))
        }
    }
    onSignal(delete, "activated") { controller.deleteDiagnosticLog() }
    // The demo has no reader and reads none.
    if !controller.isDemo {
        let probe = actionRow(title: L10n.text(.diag_probe), icon: "auth-smartcard-symbolic", suffix: [image("go-next-symbolic")])
        gtk_list_box_row_set_activatable(probe.cast(), 1)
        onSignal(probe, "activated") { presentDeviceReport(parent: parent, controller: controller) }
        groupAdd(group, probe)
    }
    let refresh = {
        updating = true
        adw_switch_row_set_active(log.opaque, controller.settings.diagnosticLogEnabled ? 1 : 0)
        let written = controller.diagnosticLogHasContent
        adw_action_row_set_subtitle(save.cast(), written ? "" : escapeMarkup(L10n.text(.diag_empty)))
        gtk_widget_set_sensitive(save, written ? 1 : 0)
        gtk_widget_set_sensitive(delete, written ? 1 : 0)
        updating = false
    }
    return (group, refresh)
}

/// Reads the device in the reader with read-only commands (no PIN, no authentication) and shows the report
/// before anything is saved or copied: the person reads what they are about to send.
func presentDeviceReport(parent: Widget, controller: AppController) {
    let dialog = adw_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.diag_probe_title))
    adw_dialog_set_content_width(dialog, 620)
    adw_dialog_set_content_height(dialog, 640)
    let toolbar = adw_toolbar_view_new()!
    adw_toolbar_view_add_top_bar(toolbar.opaque, adw_header_bar_new()!)

    let detail = label(L10n.text(.diag_probe_detail), wrap: true)
    let run = gtk_button_new_with_label(L10n.text(.diag_probe_run))!
    addClasses(run, ["suggested-action"])
    let spinner = gtk_spinner_new()!
    setVisible(spinner, false)
    let start = hbox(spacing: 12, [run, spinner])
    let failed = label(L10n.text(.diag_probe_none), classes: ["error"], wrap: true)
    setVisible(failed, false)
    let text = label("", classes: ["monospace"], selectable: true)
    gtk_widget_set_valign(text, GTK_ALIGN_START)
    margins(text, 12)
    let frame = gtk_scrolled_window_new()!
    gtk_scrolled_window_set_policy(frame.opaque, GTK_POLICY_AUTOMATIC, GTK_POLICY_AUTOMATIC)
    gtk_scrolled_window_set_child(frame.opaque, text)
    gtk_widget_set_vexpand(frame, 1)
    addClasses(frame, ["card"])
    setVisible(frame, false)
    let save = gtk_button_new_with_label(L10n.text(.diag_probe_save))!
    let copy = gtk_button_new_with_label(L10n.text(.diag_copy))!
    let actions = hbox(spacing: 12, [save, copy])
    gtk_widget_set_halign(actions, GTK_ALIGN_END)
    setVisible(actions, false)
    let body = vbox(spacing: 16, [detail, start, failed, frame, actions])
    margins(body, 20)
    let toasts = OpaquePointer(adw_toast_overlay_new()!)
    adw_toast_overlay_set_child(toasts, body)
    adw_toolbar_view_set_content(toolbar.opaque, toasts.widget)
    adw_dialog_set_child(dialog, toolbar)

    var report: String?
    var open = true
    onSignal(run, "clicked") {
        setSensitive(run, false)
        setVisible(spinner, true)
        gtk_spinner_start(spinner.opaque)
        setVisible(failed, false)
        controller.readDeviceReport { result in
            guard open else { return }
            gtk_spinner_stop(spinner.opaque)
            setVisible(spinner, false)
            setSensitive(run, true)
            report = result
            setLabel(text, result ?? "")
            setVisible(failed, result == nil)
            setVisible(frame, result != nil)
            setVisible(actions, result != nil)
        }
    }
    onSignal(save, "clicked") {
        guard let current = report else { return }
        chooseSaveLocation(parent: parent.cast(), title: L10n.text(.diag_probe_save), name: "esemnbun-device-report.txt") { path in
            guard open, let path else { return }
            let saved = (try? Data(current.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)) != nil
            adw_toast_overlay_add_toast(toasts, adw_toast_new(escapeMarkup(L10n.text(saved ? .protect_saved : .diag_save_failed))))
        }
    }
    onSignal(copy, "clicked") {
        if let current = report { copyToClipboard(current) }
    }
    onSignal(dialog, "closed") { open = false }
    adw_dialog_present(dialog, parent)
}
