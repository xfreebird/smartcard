import CAdwaita
import Foundation

/// A folder grant, an explicit switch and revocable clients. No device, PIN or
/// signing method is configured here. Those choices stay inside the approval UI.
func presentMCPSettings(parent: Widget, controller: AppController) {
    guard !controller.isDemo else { return }
    let dialog = adw_preferences_dialog_new()!
    adw_dialog_set_title(dialog, L10n.text(.automation_mcp_title))
    adw_dialog_set_content_width(dialog, 540)
    adw_dialog_set_content_height(dialog, 620)
    let page = adw_preferences_page_new()!
    let server = preferencesGroup(title: nil, description: L10n.text(.automation_mcp_scope))
    let enabled = adw_switch_row_new()!
    adw_preferences_row_set_title(enabled.cast(), L10n.text(.automation_mcp_enable))
    groupAdd(server, enabled)
    let scope = preferencesGroup(title: nil, description: L10n.text(.automation_mcp_folder_hint))
    let folder = actionRow(title: L10n.text(.automation_mcp_folder), icon: "folder-symbolic",
                           suffix: [image("go-next-symbolic")])
    gtk_list_box_row_set_activatable(folder.cast(), 1)
    groupAdd(scope, folder)
    let clients = preferencesGroup(title: L10n.text(.automation_mcp_clients))
    var rows: [Widget] = []
    var closed = false

    func toast(_ message: String) {
        guard !closed else { return }
        adw_preferences_dialog_add_toast(dialog.cast(), adw_toast_new(escapeMarkup(message)))
    }

    func changeFolder(_ selection: MCPFolder.Selection?) {
        guard !closed, selection != controller.settings.mcp.selection else { return }
        if controller.settings.mcp.selection == nil {
            controller.updateMCP { $0.selection = selection }
            refresh()
            return
        }
        let forget = selection == nil
        presentConfirmDialog(parent: parent,
            heading: L10n.text(forget ? .automation_mcp_forget_question : .automation_mcp_replace_question),
            body: L10n.text(.automation_mcp_folder_warning),
            action: L10n.text(forget ? .automation_mcp_forget_action : .automation_mcp_replace_action),
            defaultApprove: false, destructive: true) { yes in
                guard !closed, yes else { return }
                controller.updateMCP { $0.selection = selection }
                refresh()
            }
    }

    let forget = gtk_button_new_with_label(L10n.text(.automation_mcp_forget))!
    let add = gtk_button_new_with_label(L10n.text(.automation_mcp_add))!
    for button in [forget, add] { addClasses(button, ["flat"]) }
    onSignal(forget, "clicked") { changeFolder(nil) }
    adw_preferences_group_set_header_suffix(scope.cast(), forget)
    onSignal(add, "clicked") {
        presentMCPClient(parent: parent, controller: controller) { message in
            guard !closed else { return }
            refresh()
            toast(message)
        }
    }
    adw_preferences_group_set_header_suffix(clients.cast(), add)

    func refresh() {
        let settings = controller.settings.mcp
        let selected = settings.selection != nil
        setSensitive(enabled, selected)
        adw_switch_row_set_active(enabled.opaque, settings.enabled ? 1 : 0)
        adw_action_row_set_subtitle(enabled.cast(), settings.enabled && !controller.mcp.running
            ? L10n.text(.automation_mcp_retry) : controller.mcp.status)
        adw_action_row_set_subtitle(folder.cast(), settings.selection.map { escapeMarkup($0.path) })
        setVisible(forget, selected)
        setSensitive(add, selected && settings.clients.count < 16)
        adw_preferences_group_set_description(clients.cast(),
            L10n.text(settings.clients.count >= 16 ? .automation_mcp_limit : .automation_mcp_add_hint))
        for row in rows { adw_preferences_group_remove(clients.cast(), row) }
        rows = settings.clients.map { client in
            let revoke = iconButton("user-trash-symbolic", tooltip: localized(.automation_mcp_revoke_client, client.name)) {
                presentConfirmDialog(parent: parent, heading: localized(.automation_mcp_revoke_question, client.name),
                    body: "", action: L10n.text(.automation_mcp_revoke_action),
                    defaultApprove: false, destructive: true) { yes in
                        guard !closed, yes else { return }
                        controller.updateMCP { $0.clients.removeAll { $0.id == client.id } }
                        refresh()
                    }
            }
            let row = actionRow(title: client.name, icon: "application-x-executable-symbolic", suffix: [revoke])
            groupAdd(clients, row)
            return row
        }
    }

    onSignal(enabled, "notify::active") { _ in
        let active = adw_switch_row_get_active(enabled.opaque) != 0
        guard active != controller.settings.mcp.enabled else { return }
        controller.updateMCP { $0.enabled = active }
        refresh()
    }
    onSignal(folder, "activated") {
        let picker = gtk_file_dialog_new()
        gtk_file_dialog_set_title(picker, L10n.text(.automation_mcp_folder))
        let (callback, data) = asyncReady { result in
            defer { g_object_unref(picker?.raw) }
            var error: UnsafeMutablePointer<GError>?
            guard let file = gtk_file_dialog_select_folder_finish(picker, result, &error) else {
                _ = takeError(error); return
            }
            defer { g_object_unref(file.raw) }
            guard let path = filePath(file),
                  let grant = try? MCPFolder.select(url: URL(fileURLWithPath: path)) else {
                toast(L10n.text(.automation_mcp_folder_error)); return
            }
            changeFolder(grant)
        }
        gtk_file_dialog_select_folder(picker, parent.cast(), nil, callback, data)
    }
    for group in [server, scope, clients] { adw_preferences_page_add(page.cast(), group.cast()) }
    adw_preferences_dialog_add(dialog.cast(), page.cast())
    refresh()
    onSignal(dialog, "closed") { closed = true }
    adw_dialog_present(dialog, parent)
}

private func presentMCPClient(parent: Widget, controller: AppController, created: @escaping (String) -> Void) {
    let dialog = adw_preferences_dialog_new()!
    adw_dialog_set_content_width(dialog, 500)
    adw_dialog_set_content_height(dialog, 560)
    adw_dialog_set_title(dialog, L10n.text(.automation_mcp_add_title))
    let page = adw_preferences_page_new()!
    let form = preferencesGroup(title: nil)
    let choices = MCPConfig.allCases
    let format = comboRow(title: L10n.text(.automation_mcp_format),
                          labels: choices.map { $0 == .other ? L10n.text(.automation_mcp_other) : $0.title })
    let name = adw_entry_row_new()!
    adw_preferences_row_set_title(name.cast(), L10n.text(.automation_mcp_name))
    groupAdd(form, format); groupAdd(form, name)
    let setup = preferencesGroup(title: nil, description: L10n.text(.automation_mcp_secret))
    let destination = actionRow(title: "", subtitleSelectable: true)
    groupAdd(setup, destination)
    var preset = choices[0]
    var issued = false
    func enteredName() -> String { String(cString: gtk_editable_get_text(name.opaque)) }
    let create = button(L10n.text(.automation_mcp_create_copy), classes: ["suggested-action", "pill"]) {
        guard !issued, controller.settings.mcp.canAdd(enteredName()),
              let (client, token) = try? MCPClient.issue(name: enteredName()),
              copyMCPConfig(preset.snippet(token: token)) else {
            adw_preferences_dialog_add_toast(dialog.cast(), adw_toast_new(L10n.text(.automation_mcp_create_error)))
            return
        }
        issued = true
        controller.updateMCP { $0.clients.append(client) }
        adw_dialog_close(dialog)
        created(L10n.text(preset == .other ? .automation_mcp_header_copied : .automation_mcp_copied)
            + " · " + L10n.text(preset == .other ? .automation_mcp_manual_paste : .automation_mcp_paste_hint))
    }
    gtk_widget_set_halign(create, GTK_ALIGN_CENTER)
    let actions = preferencesGroup(title: nil)
    groupAdd(actions, create)

    func validate() {
        let valid = controller.settings.mcp.canAdd(enteredName())
        setSensitive(create, valid)
        adw_preferences_group_set_description(form.cast(),
            L10n.text(valid || enteredName().isEmpty ? .automation_mcp_name_hint : .automation_mcp_invalid_name))
    }
    func update() {
        let index = Int(adw_combo_row_get_selected(format.cast()))
        guard choices.indices.contains(index) else { return }
        let previous = preset
        preset = choices[index]
        if enteredName().isEmpty || enteredName() == previous.title {
            gtk_editable_set_text(name.opaque, preset == .other ? "" : preset.title)
        }
        let hint = preset == .other ? L10n.text(.automation_mcp_manual_setup)
            : localized(.automation_mcp_destination, preset == .codex ? "TOML" : "JSON")
        adw_preferences_row_set_title(destination.cast(), escapeMarkup(hint))
        adw_action_row_set_subtitle(destination.cast(), preset.destination ?? MCPConfig.endpoint)
        validate()
    }
    onSignal(format, "notify::selected") { _ in update() }
    onSignal(name, "changed") { validate() }
    update()
    for group in [form, setup, actions] { adw_preferences_page_add(page.cast(), group.cast()) }
    adw_preferences_dialog_add(dialog.cast(), page.cast())
    adw_dialog_present(dialog, parent)
}

/// Clear only this clipboard provider. Never inspect or replace later copies.
private func copyMCPConfig(_ value: String) -> Bool {
    guard !value.isEmpty, let display = gdk_display_get_default(),
          let clipboard = gdk_display_get_clipboard(display) else { return false }
    gdk_clipboard_set_text(clipboard, value)
    guard let provider = gdk_clipboard_get_content(clipboard) else { return false }
    g_object_ref(provider.raw)
    after(milliseconds: 60_000) {
        if gdk_clipboard_get_content(clipboard) == provider { gdk_clipboard_set_content(clipboard, nil) }
        g_object_unref(provider.raw)
    }
    return true
}
