import SwiftUI
import MoldSignKit

/// Settings manages disconnected cards without changing the current signer. Each
/// sheet captures its own account, independent of subsequent reader selection.
struct MacSavedCardsView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: String?
    @State private var removal: SavedCardRemoval?
    @State private var readerRequest: ReaderRequest?
    @State private var preview: CardRecord?

    var body: some View {
        let cards = model.registeredCards
        let pins = cards.filter(\.hasPIN).map(\.id)
        VStack(spacing: 14) {
            HStack {
                Text(L10n.text(.card_on_mac)).font(.title3.weight(.semibold))
                Spacer()
                Button { readerRequest = ReaderRequest() } label: {
                    Label(L10n.text(.card_add), systemImage: "plus")
                }
                .buttonStyle(.bordered).controlSize(.regular)
                .disabled(!model.canChangeSigningMethod || model.demoMode)
                .accessibilityIdentifier("savedCard.read")
            }
            .padding(.horizontal, 3)
            ScrollView {
                VStack(spacing: 12) {
                    if cards.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "person.text.rectangle").font(.largeTitle).foregroundStyle(Theme.brand)
                            Text(L10n.text(.card_saved_empty)).font(.headline)
                            Text(L10n.text(.guided_reader_wait)).foregroundStyle(.secondary)
                        }
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, 32).cardPanel()
                    }
                    ForEach(cards) { card in
                        MacCardRow(record: card, expanded: $expanded, removal: $removal,
                                   readerRequest: $readerRequest, preview: $preview)
                    }
                    if pins.count > 1 {
                        Button(L10n.text(.ui_delete_all_pins), role: .destructive) { removal = .allPINs(pins) }
                            .disabled(!model.canChangeSigningMethod)
                    }
                    IdentityUnlockSettings()
                        .padding(.top, 6)
                }
                .padding(.bottom, 4)
            }
        }
        .padding(18)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { model.restoreSavedCards() }
        .onChange(of: cards.map(\.id), initial: true) { _, current in
            if let expanded, current.contains(expanded) { return }
            expanded = current.first { $0 == model.certificate?.sha1Hex } ?? current.first
        }
        .sheet(item: $readerRequest) { ReaderRequestSheet(request: $0) }
        .sheet(item: $preview) { RegisteredCopySheet(record: $0) }
        .modifier(SavedCardRemovalAlert(removal: $removal))
    }
}

private extension View {
    func cardPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return background(Color(nsColor: .controlBackgroundColor).opacity(0.4), in: shape)
            .overlay(shape.strokeBorder(.primary.opacity(0.13), lineWidth: 0.75))
    }
}

private struct MacCardRow: View {
    private static let actionLabelWidth: CGFloat = 124
    let record: CardRecord
    @Binding var expanded: String?
    @Binding var removal: SavedCardRemoval?
    @Binding var readerRequest: ReaderRequest?
    @Binding var preview: CardRecord?
    @Environment(AppModel.self) private var model
    @State private var showCertificate = false
    @State private var touchID = false

    private var isExpanded: Bool { expanded == record.id }
    private var certificate: SigningService.CertificateSummary? {
        model.knownSigningCertificates.first { $0.sha1Hex == record.id }
            ?? model.cards.compactMap(\.certificate).first { $0.sha1Hex == record.id }
    }

    var body: some View {
        let cert = certificate
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    showCertificate = false
                    expanded = isExpanded ? nil : record.id
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.text.rectangle")
                            .font(.system(size: 21, weight: .medium)).foregroundStyle(Theme.brand)
                            .frame(width: 40, height: 40)
                            .background(Theme.brand.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(cert?.holder ?? L10n.text(.ui_identity_card))
                                .font(.system(size: 15, weight: .semibold))
                                .fixedSize(horizontal: false, vertical: true)
                            Text(isExpanded || cert == nil ? record.reference : L10n.text(record.summary))
                                .foregroundStyle(.secondary).font(.callout)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(L10n.text(isExpanded ? .disclosure_expanded : .disclosure_collapsed))
                .accessibilityIdentifier("savedCard.identity.\(record.id)")
                options
            }
            .padding(.vertical, 12)
            if isExpanded {
                Divider()
                VStack(spacing: 0) {
                    row(record.hasPreview ? (touchID ? "touchid" : "lock") : "photo",
                        .card_photo_details, hint: record.hasAccess && !record.hasPreview ? .card_scan_remembered : nil) {
                        Button {
                            if record.hasPreview { preview = record }
                            else { readerRequest = ReaderRequest(record: record) }
                        } label: {
                            Text(L10n.text(record.hasPreview ? .card_preview : .card_add_details))
                                .frame(minWidth: Self.actionLabelWidth)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.demoMode)
                        .accessibilityIdentifier("savedPreview.open.\(record.id)")
                    }
                    separator
                    row("key", .card_signing_pin) {
                        if record.hasPIN {
                            Label(L10n.text(.card_pin_saved), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(Theme.success)
                        } else if !model.demoMode {
                            Button { readerRequest = ReaderRequest(record: record, savePIN: true) } label: {
                                Text(L10n.text(.card_pin_save)).frame(minWidth: Self.actionLabelWidth)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("savedCard.savePIN.\(record.id)")
                        } else {
                            Text(L10n.text(.card_pin_not_saved)).foregroundStyle(.secondary)
                        }
                    }
                    if let cert {
                        separator
                        Button { showCertificate.toggle() } label: {
                            row("checkmark.seal", .ui_signing_certificate) {
                                Image(systemName: showCertificate ? "chevron.down" : "chevron.right")
                                    .foregroundStyle(.secondary).fontWeight(.medium)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(L10n.text(showCertificate ? .disclosure_expanded : .disclosure_collapsed))
                        .accessibilityIdentifier("savedCard.certificate.\(record.id)")
                        if showCertificate {
                            VStack(spacing: 9) { MacCertificateFields(cert: cert) }
                                .labeledContentStyle(CardScreen.CertificateRow())
                                .padding(.leading, 44).padding(.bottom, 14)
                                .multilineTextAlignment(.trailing)
                        }
                    }
                }
                .controlSize(.regular)
                .disabled(!model.canChangeSigningMethod)
                .onAppear { touchID = CardDetailsAction.touchIDAvailable }
            }
        }
        .padding(.horizontal, 16)
        .cardPanel()
    }

    private var options: some View {
        Menu {
            if record.hasPIN {
                Button(L10n.text(.card_pin_remove) + "…", role: .destructive) { removal = .pin(record.id) }
                    .accessibilityIdentifier("savedPIN.delete.\(record.id)")
            }
            if record.hasPreview || record.hasAccess {
                Button(L10n.text(record.hasPreview ? .identity_preview_delete : .card_delete_details) + "…",
                       role: .destructive) { removal = .preview(record.id) }
                    .accessibilityIdentifier("savedPreview.delete.\(record.id)")
            }
            if record.hasPIN || record.hasAccess || record.hasPreview { Divider() }
            Button(L10n.text(.card_forget) + "…", role: .destructive) { removal = .card(record.id) }
                .accessibilityIdentifier("savedCard.forget.\(record.id)")
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 17))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .disabled(!model.canChangeSigningMethod)
        .help(L10n.text(.card_actions))
        .accessibilityLabel(L10n.text(.card_actions))
        .accessibilityIdentifier("savedCard.options.\(record.id)")
    }

    private var separator: some View { Divider().padding(.leading, 44) }

    private func row<Actions: View>(_ image: String, _ title: L10n.Key, hint: L10n.Key? = nil,
                                    @ViewBuilder actions: () -> Actions) -> some View {
        HStack(spacing: 12) {
            Image(systemName: image).font(.system(size: 16))
                .foregroundStyle(.secondary).frame(width: 32).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(title)).fixedSize(horizontal: false, vertical: true)
                if let hint {
                    Text(L10n.text(hint)).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            actions().fixedSize()
        }
        .frame(minHeight: 30).padding(.vertical, 9).contentShape(Rectangle())
    }
}

private struct IdentityUnlockSettings: View {
    @Environment(AppModel.self) private var model

    private var unlockHint: L10n.Key {
        switch model.identityUnlockMinutes {
        case -1: .identity_unlock_until_lock_hint
        case 0: .identity_unlock_every_time_hint
        default: .identity_unlock_hint
        }
    }

    var body: some View {
        @Bindable var model = model
        HStack(spacing: 12) {
            Text(L10n.text(.card_keep_unlocked))
            Spacer()
            Picker(L10n.text(.card_keep_unlocked), selection: $model.identityUnlockMinutes) {
                Text(L10n.text(.identity_unlock_every_time)).tag(0)
                ForEach([1, 5, 15, 30, 60], id: \.self) { minutes in
                    Text(L10n.text(.identity_unlock_minutes, minutes)).tag(minutes)
                }
                Text(L10n.text(.identity_unlock_until_lock)).tag(-1)
            }
            .labelsHidden().fixedSize()
            .help(L10n.text(unlockHint)).accessibilityHint(L10n.text(unlockHint))
            .accessibilityIdentifier("settings.identityUnlockMinutes")
            Button(L10n.text(.identity_lock_now)) { model.lockIdentityDetails() }
                .disabled(!model.canLockIdentityDetails)
                .accessibilityIdentifier("settings.lockIdentityDetails")
        }
        .padding(.horizontal, 14).padding(.vertical, 11).cardPanel()
    }
}

private struct ReaderRequest: Identifiable {
    let id = UUID()
    var record: CardRecord?
    var savePIN = false
}

/// Wait for the right card before opening the existing read or PIN flow. Once it
/// opens the original slot stays fixed, including when the card goes to the camera.
private struct ReaderRequestSheet: View {
    let request: ReaderRequest
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var slot: CardSlot?

    private var ready: CardSlot? {
        guard let card = model.selectedCard, let cert = card.certificate, model.canReadIdentityDocument(for: card)
        else { return nil }
        if let record = request.record {
            guard cert.sha1Hex == record.id, record.certificateDER.map({ $0 == cert.der }) ?? true else { return nil }
        }
        return card
    }

    var body: some View {
        Group {
            if let slot {
                if request.savePIN { SaveSigningPINSheet(card: slot) }
                else { IdentityDocumentSheet(card: slot) }
            } else {
                VStack(alignment: .leading, spacing: 18) {
                    Text(L10n.text(request.savePIN ? .card_pin_save : .identity_read)).font(.title2.bold())
                    if model.cardIsOnPhone {
                        SigningSourcePicker()
                    } else {
                        CardSelector(size: .compact).frame(maxWidth: .infinity)
                    }
                    Text(L10n.text(request.record == nil ? .guided_reader_wait : .card_insert_same))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .center)
                    HStack {
                        Spacer()
                        Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                        if let ready {
                            Button(L10n.text(request.savePIN ? .card_pin_save : .identity_read)) { slot = ready }
                                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        }
                    }
                }
                .frame(width: 400).padding(24)
                .onChange(of: ready, initial: true) { _, card in
                    if model.cards.count == 1 { slot = card }
                }
            }
        }
        .onChange(of: model.demoMode) { _, _ in dismiss() }
    }
}

private struct RegisteredCopySheet: View {
    let record: CardRecord
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var message: L10n.Key?
    @State private var loading = true

    var body: some View {
        let open = model.registeredPreview(for: record.id) != nil
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.text(.identity_details), systemImage: "person.text.rectangle")
                    .font(.title2.weight(.semibold))
                Spacer()
                Label(L10n.text(.identity_preview_source), systemImage: open ? "lock.open.fill" : "lock.fill")
                    .foregroundStyle(Theme.brand)
            }
            if open {
                let expiry = model.knownSigningCertificates.first { $0.sha1Hex == record.id }?.notAfter
                MacIdentityValues(certificateExpiry: expiry, message: $message) {
                    model.registeredPreview(for: record.id)
                }
            } else if loading {
                ProgressView(L10n.text(.identity_preview_progress)).frame(maxWidth: .infinity, minHeight: 90)
            }
            if let message {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger)
            }
            Divider()
            HStack {
                Spacer()
                if open {
                    Button(L10n.text(.ui_done)) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(24).frame(width: 632).fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .task {
            do {
                _ = try await model.loadRegisteredPreview(certID: record.id)
            } catch is CancellationError { dismiss() }
            catch { if !Task.isCancelled { message = .identity_preview_failed } }
            loading = false
        }
        .onChange(of: open) { _, visible in if !visible { dismiss() } }
        .onDisappear { model.clearRegisteredPreview() }
    }
}
