import AppKit
import SwiftUI

struct MacMCPSettingsRow: View {
    @Environment(AppModel.self) private var model
    @State private var managing = false

    var body: some View {
        HStack {
            Button(L10n.text(.automation_mcp_manage)) { managing = true }
                .disabled(model.demoMode)
                .accessibilityIdentifier("settings.mcp.manage")
            Spacer()
            if model.demoMode {
                Text(L10n.text(.automation_mcp_demo)).foregroundStyle(.secondary)
            } else {
                MacMCPStatus()
            }
        }
        .sheet(isPresented: $managing) { MacMCPSettings() }
        .onChange(of: model.demoMode) { _, demo in if demo { managing = false } }
    }
}

private struct MacMCPStatus: View {
    var body: some View {
        Group {
            switch MacMCPService.shared.status {
            case .off:
                Text(L10n.text(.automation_mcp_off)).foregroundStyle(.secondary)
            case .starting:
                Text(L10n.text(.automation_mcp_starting)).foregroundStyle(.secondary)
            case .running:
                Label(L10n.text(.automation_mcp_running), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.success)
            case .unavailable:
                Label(L10n.text(.automation_mcp_unavailable), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Theme.warning)
            }
        }
        .frame(minHeight: 20)
        .accessibilityIdentifier("settings.mcp.status")
    }
}

private struct MacMCPSettings: View {
    @Environment(\.dismiss) private var dismiss
    private let service = MacMCPService.shared
    @State private var addingClient = false
    @State private var revoking: MacMCPClient?
    @State private var confirmFolderChange = false
    @State private var replacement: URL?
    @State private var folderFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            HStack {
                Text(L10n.text(.automation_mcp_title)).font(.title2.weight(.semibold))
                Spacer()
                MacMCPStatus()
            }
            if !service.hasFolder {
                introduction
            } else {
                configuration
                if service.folderURL != nil || !service.clients.isEmpty { clients }
            }
            if folderFailed {
                Text(L10n.text(.automation_mcp_folder_error)).font(.callout).foregroundStyle(Theme.danger)
            }
            Divider()
            HStack(alignment: .top, spacing: Theme.Space.s) {
                Image(systemName: "lock.shield").font(.title3).accessibilityHidden(true)
                Text(L10n.text(.automation_mcp_scope)).font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }.foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button(L10n.text(.ui_done)) { dismiss() }
                    .keyboardShortcut(service.clients.isEmpty ? .cancelAction : .defaultAction)
                    .accessibilityIdentifier("settings.mcp.done")
            }
        }
        .padding(20)
        .frame(width: 528)
        .sheet(isPresented: $addingClient) { MacMCPAddClient() }
    }

    private var introduction: some View {
        VStack(spacing: Theme.Space.m) {
            Image(systemName: "folder.badge.plus")
                .font(.system(size: 36)).foregroundStyle(Theme.brand).accessibilityHidden(true)
            Text(L10n.text(.automation_mcp_folder)).font(.title3.weight(.semibold))
            Text(L10n.text(.automation_mcp_folder_hint))
                .frame(maxWidth: 374).fixedSize(horizontal: false, vertical: true)
            Button(L10n.text(.store_choose_folder), action: chooseFolder)
                .nativeButtonStyle(.prominent).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("settings.mcp.chooseFolder")
        }
        .multilineTextAlignment(.center)
        .padding(.vertical, Theme.Space.xl)
        .frame(maxWidth: .infinity)
        .background(Theme.brandSoft.opacity(0.55), in: RoundedRectangle(cornerRadius: Theme.Radius.card))
    }

    private var configuration: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                if service.folderURL != nil || service.enabled {
                    let failed = service.status == .unavailable && service.folderURL != nil
                    Toggle(isOn: Binding(get: { service.enabled }, set: { service.setEnabled($0) })) {
                        VStack(alignment: .leading, spacing: Theme.Space.xs) {
                            Text(L10n.text(.automation_mcp_enable)).fontWeight(.medium)
                            if failed {
                                Text(L10n.text(.automation_mcp_retry)).font(.caption).foregroundStyle(Theme.warning)
                            } else {
                                Text(verbatim: MacMCPConfig.endpoint)
                                    .font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .accessibilityLabel(L10n.text(.automation_mcp_enable))
                    .accessibilityHint(failed ? L10n.text(.automation_mcp_retry) : "")
                    .accessibilityIdentifier("settings.mcp.enabled")
                    Divider()
                }
                HStack(spacing: Theme.Space.m) {
                    Image(systemName: "folder.fill").font(.system(size: 26))
                        .foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: Theme.Space.xs) {
                        if let url = service.folderURL {
                            let path = url.path(percentEncoded: false)
                            Text(verbatim: url.lastPathComponent).fontWeight(.medium)
                                .lineLimit(1).truncationMode(.middle)
                            Text(verbatim: path).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle).textSelection(.enabled).help(path)
                        } else {
                            Text(L10n.text(.store_folder_unavailable)).foregroundStyle(Theme.warning)
                        }
                    }
                    Spacer(minLength: 0)
                }
                HStack {
                    Button(L10n.text(.store_choose_folder), action: chooseFolder)
                        .accessibilityIdentifier("settings.mcp.chooseFolder")
                    Button(L10n.text(.automation_mcp_forget), role: .destructive) { changeFolder(to: nil) }
                        .accessibilityIdentifier("settings.mcp.forgetFolder")
                }
            }.padding(8)
        }
        .alert(L10n.text(replacement == nil ? .automation_mcp_forget_question : .automation_mcp_replace_question),
               isPresented: $confirmFolderChange) {
            Button(L10n.text(replacement == nil ? .automation_mcp_forget_action : .automation_mcp_replace_action),
                   role: .destructive) { applyFolderChange() }
            Button(L10n.text(.ui_cancel), role: .cancel) { replacement = nil }
        } message: {
            Text(L10n.text(.automation_mcp_folder_warning))
        }
    }

    private var clients: some View {
        VStack(alignment: .leading, spacing: Theme.Space.s) {
            HStack {
                Text(L10n.text(.automation_mcp_clients)).font(.headline)
                Spacer()
                if service.folderURL != nil && service.clients.count < MacMCPService.maxClients {
                    Button { addingClient = true } label: {
                        Label(L10n.text(.automation_mcp_add), systemImage: "plus")
                    }
                    .nativeButtonStyle(service.clients.isEmpty ? .prominent : .standard)
                    .keyboardShortcut(service.clients.isEmpty ? .defaultAction : nil)
                    .accessibilityIdentifier("settings.mcp.addClient")
                }
            }
            if service.clients.isEmpty && service.folderURL != nil {
                Text(L10n.text(.automation_mcp_add_hint)).font(.callout).foregroundStyle(.secondary)
            } else if service.clients.count >= MacMCPService.maxClients {
                Text(L10n.text(.automation_mcp_limit)).font(.callout).foregroundStyle(.secondary)
            }
            if !service.clients.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(service.clients) { client in
                            HStack(spacing: Theme.Space.s) {
                                Image(systemName: "key").foregroundStyle(.secondary).accessibilityHidden(true)
                                Text(verbatim: client.name).lineLimit(1).truncationMode(.middle).help(client.name)
                                Spacer()
                                Button(L10n.text(.automation_mcp_revoke), role: .destructive) { revoking = client }
                                    .fixedSize()
                                    .accessibilityLabel(L10n.text(.automation_mcp_revoke_client, client.name))
                                    .accessibilityIdentifier("settings.mcp.revoke.\(client.id)")
                            }
                            .frame(height: 40).padding(.horizontal, Theme.Space.m)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(height: CGFloat(min(service.clients.count, 3)) * 40)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            }
        }
        .alert(L10n.text(.automation_mcp_revoke_question, revoking?.name ?? ""),
               isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
               presenting: revoking) { client in
            Button(L10n.text(.automation_mcp_revoke_action), role: .destructive) { service.revoke(client.id) }
            Button(L10n.text(.ui_cancel), role: .cancel) {}
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.message = L10n.text(.automation_mcp_folder_hint)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        changeFolder(to: url)
    }

    private func changeFolder(to url: URL?) {
        replacement = url
        if service.enabled || !service.clients.isEmpty {
            confirmFolderChange = true
        } else {
            applyFolderChange()
        }
    }

    private func applyFolderChange() {
        defer { replacement = nil }
        folderFailed = false
        guard let replacement else { service.forgetFolder(); return }
        do { try service.chooseFolder(replacement) }
        catch { folderFailed = true }
    }
}

private struct MacMCPAddClient: View {
    @Environment(\.dismiss) private var dismiss
    private let service = MacMCPService.shared
    @State private var customName: String?
    @State private var format = MacMCPConfig.claude
    @State private var copied = false
    @State private var copiedURL = false
    @State private var failure: L10n.Key?

    // Keep a person's label across format changes. Only an untouched suggestion follows the picker.
    private var name: String {
        if let customName { return customName }
        guard format != .other else { return "" }
        var suggestion = format.title
        for suffix in 2...(MacMCPService.maxClients + 1) {
            if service.availableClientName(suggestion) != nil { break }
            suggestion = "\(format.title) \(suffix)"
        }
        return suggestion
    }

    private var validName: String? { service.availableClientName(name) }
    private var showInvalidName: Bool { validName == nil && (customName != nil || format != .other) }

    private var copiedMessage: String {
        L10n.text(format == .other ? .automation_mcp_header_copied : .automation_mcp_copied)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.l) {
            if copied {
                Label(copiedMessage, systemImage: "checkmark.circle.fill")
                    .font(.title3.weight(.semibold)).foregroundStyle(Theme.success)
            } else {
                Text(L10n.text(.automation_mcp_add_title)).font(.title3.weight(.semibold))
                Picker(selection: $format) {
                    ForEach(MacMCPConfig.allCases.filter { $0 != .other }, id: \.self) { client in
                        Text(verbatim: client.title).tag(client)
                    }
                    Divider()
                    Text(L10n.text(.automation_mcp_other)).tag(MacMCPConfig.other)
                } label: {
                    Text(L10n.text(.automation_mcp_format)).fontWeight(.medium)
                }
                .pickerStyle(.menu).controlSize(.large)
                .accessibilityIdentifier("settings.mcp.config")
                .onChange(of: format) { _, _ in
                    failure = nil
                    copiedURL = false
                }
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    Text(L10n.text(.automation_mcp_name)).fontWeight(.medium)
                    // AppKit keeps the focused field's old value when a menu changes its suggestion.
                    TextField(L10n.text(.automation_mcp_name), text: Binding(
                        get: { name }, set: { if $0 != name { customName = $0 } }))
                        .id(format)
                        .labelsHidden().textFieldStyle(.roundedBorder).controlSize(.large)
                        .accessibilityIdentifier("settings.mcp.clientName")
                    Text(L10n.text(showInvalidName ? .automation_mcp_invalid_name : .automation_mcp_name_hint))
                        .font(.callout).foregroundStyle(showInvalidName ? Theme.danger : Color.secondary)
                }
            }
            GroupBox {
                VStack(alignment: .leading, spacing: Theme.Space.s) {
                    if let path = format.destination {
                        Label {
                            Text(verbatim: path).font(.body.monospaced().weight(.medium))
                                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        } icon: {
                            Image(systemName: "doc.text").foregroundStyle(Theme.brand)
                        }
                        Text(L10n.text(.automation_mcp_destination, format == .codex ? "TOML" : "JSON"))
                            .font(.callout).fixedSize(horizontal: false, vertical: true)
                    } else {
                        manualSetup
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(6)
            }
            if !copied || format != .other {
                Label(L10n.text(copied ? .automation_mcp_paste_hint : .automation_mcp_secret),
                      systemImage: copied ? "clock" : "key.fill")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let failure { Text(L10n.text(failure)).foregroundStyle(Theme.danger) }
            HStack {
                Spacer()
                if copied {
                    Button(L10n.text(.ui_done)) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(L10n.text(.automation_mcp_create_copy), action: createAndCopy)
                        .disabled(validName == nil).keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("settings.mcp.createClient")
                }
            }
        }
        .padding(20)
        .frame(width: 446)
    }

    @ViewBuilder private var manualSetup: some View {
        HStack {
            Label {
                Text(verbatim: MacMCPConfig.endpoint).font(.body.monospaced().weight(.medium))
                    .textSelection(.enabled)
            } icon: {
                Image(systemName: "link").foregroundStyle(Theme.brand)
            }
            Spacer()
            // Once issued, don't offer a copy action that would overwrite the one-time credential.
            if !copied {
                let hint = L10n.text(copiedURL ? .identity_copied : .identity_copy_value, "URL")
                Button {
                    let board = NSPasteboard.general
                    board.prepareForNewContents(with: .currentHostOnly)
                    copiedURL = board.setString(MacMCPConfig.endpoint, forType: .string)
                    failure = copiedURL ? nil : .identity_copy_error
                    if copiedURL {
                        AccessibilityNotification.Announcement(L10n.text(.identity_copied, "URL")).post()
                    }
                } label: {
                    Image(systemName: copiedURL ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(copiedURL ? Theme.success : Color.secondary)
                        .frame(width: 26, height: 26).contentShape(Circle())
                }
                .nativeButtonStyle(.borderless).buttonBorderShape(.circle)
                .accessibilityLabel(hint).help(hint)
                .accessibilityIdentifier("settings.mcp.copyURL")
                .task(id: copiedURL) {
                    guard copiedURL else { return }
                    try? await Task.sleep(for: .seconds(2))
                    if !Task.isCancelled { copiedURL = false }
                }
            }
        }
        Text(L10n.text(copied ? .automation_mcp_manual_paste : .automation_mcp_manual_setup))
            .font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    private func createAndCopy() {
        guard let validName else { return }
        do {
            let token = try service.createClient(name: validName)
            guard MacMCPClipboard.copy(format.snippet(token: token)) else {
                // A credential the user never received must not remain authorized.
                if let client = service.clients.first(where: { $0.name == validName }) { service.revoke(client.id) }
                failure = .identity_copy_error
                return
            }
            failure = nil
            copied = true
            AccessibilityNotification.Announcement(copiedMessage).post()
        } catch {
            failure = .automation_mcp_create_error
        }
    }
}

@MainActor
private enum MacMCPClipboard {
    /// Never retain the token in view state, sync it to other devices, or clear a later copy.
    static func copy(_ configuration: String) -> Bool {
        let item = NSPasteboardItem()
        guard !configuration.isEmpty,
              item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType")),
              item.setString(configuration, forType: .string) else { return false }
        let board = NSPasteboard.general
        board.prepareForNewContents(with: .currentHostOnly)
        guard board.writeObjects([item]) else { return false }
        let change = board.changeCount
        let onQuit = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { clearIfUnchanged(change) }
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(60))
            NotificationCenter.default.removeObserver(onQuit)
            clearIfUnchanged(change)
        }
        return true
    }

    private static func clearIfUnchanged(_ change: Int) {
        let board = NSPasteboard.general
        if board.changeCount == change { board.clearContents() }
    }
}
