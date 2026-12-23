import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// The local reader and connected phone share a details view. Only the local
/// reader has a chip-read form or access to saved chip credentials.
struct IdentityDocumentSheet: View {
    let card: CardSlot
    var phoneCard: PhoneIdentityPreview.Card? = nil
    var phoneAction: CardDetailsAction? = nil
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var closing = false
    @Environment(\.redactionReasons) private var redaction
    @State private var choosing = false
    @State private var camera = false
    @State private var entering = false
    @State private var scanned = false
    @State private var number = ""
    @State private var birth = ""
    @State private var expiry = ""
    @State private var message: L10n.Key?
    @State private var job: Task<Void, Never>?
    @State private var reading = false
    @State private var rememberAccess = false
    @State private var usingSavedAccess = false
    @State private var unlockingPreview = false
    @State private var offeredPreview = false
    @State private var useChip = false
    @State private var scanID: UUID?
    @FocusState private var focus: PrintedField?

    private var showsPrivateContent: Bool {
        IdentityDisplayPrivacy.shared.isActive && redaction.isEmpty
    }

    private var fields: IdentityDocumentScan.Fields? {
        IdentityDocumentScan.manual(documentNumber: number, birthDate: birth, expiryDate: expiry)
    }

    // Setup may span removal so the owner can show the back to the camera. A new
    // insertion must present the original certificate before Read card becomes available.
    private var inserted: CardSlot? {
        if let phoneCard { return model.livePhoneCard == phoneCard ? card : nil }
        guard let selected = model.selectedCard, !model.cardIsOnPhone,
              selected.reader == card.reader, let certificate = card.certificate,
              selected.certificate?.der == certificate.der else { return nil }
        return selected
    }

    private var currentDocument: IdentityDocument? {
        guard let inserted else { return nil }
        if phoneCard != nil { return model.phoneSigner.preview.document }
        return model.identityDocument(for: inserted)
    }

    private var savedAccess: Bool {
        guard phoneCard == nil else { return false }
        guard let id = card.certificate?.sha1Hex else { return false }
        return model.hasStoredIdentityAccess(certID: id)
    }

    private var savedPreview: Bool {
        guard let id = card.certificate?.sha1Hex else { return false }
        return model.hasStoredIdentityPreview(certID: id)
    }

    private var showUnlock: Bool { !useChip && savedPreview }

    private var canRead: Bool {
        if let phoneCard { return model.canOpenPhoneDetails(phoneCard) }
        guard let inserted else { return false }
        return model.canReadIdentityDocument(for: inserted)
    }

    var body: some View {
        let document = currentDocument
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.text(document == nil ? .identity_title : .identity_details),
                      systemImage: "person.text.rectangle")
                    .font(.title2.weight(.semibold))
                if document != nil {
                    Spacer()
                    let shared = phoneCard != nil && model.phoneSigner.preview.source == .phone
                    let restored = phoneCard != nil || model.identityFromSavedPreview
                    let source: L10n.Key = shared ? .phone_preview_source : (restored ? .identity_preview_source : .identity_chip)
                    Label(L10n.text(source),
                          systemImage: shared ? "iphone" : (restored ? "lock.open.fill" : "checkmark.circle.fill"))
                        .font(.callout.weight(.medium))
                        .foregroundStyle(restored ? Theme.brand : Theme.success)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(restored ? Theme.brandSoft : Theme.successSoft, in: Capsule())
                        .accessibilityIdentifier("identity.chipStatus")
                }
            }
            if document != nil {
                let source = inserted
                MacIdentityValues(certificateExpiry: card.certificate?.notAfter, message: $message) {
                    guard !closing, let source, inserted == source else { return nil }
                    return currentDocument
                }
                storageControls
            } else if camera {
                IdentityCamera(expectedHolderID: card.certificate?.subjectSerialNumber) { result in
                    guard camera, !closing else { return }
                    camera = false
                    review(result)
                } capture: { frame in
                    guard camera, !closing else { return }
                    camera = false
                    scan { try await IdentityDocumentScan.scan(frame) }
                } failed: { error in
                    guard camera, !closing else { return }
                    camera = false
                    message = error
                }
            } else if job != nil {
                HStack(spacing: 14) {
                    ProgressView().controlSize(.small)
                    Text(L10n.text(progressLabel))
                }.frame(maxWidth: .infinity, minHeight: 110)
            } else if phoneCard != nil && !showUnlock {
                Label(L10n.text(.phone_preview_hint), systemImage: "iphone")
                    .fixedSize(horizontal: false, vertical: true)
            } else if showUnlock {
                previewControls
            } else if entering {
                entry
                if !savedAccess {
                    Toggle(L10n.text(.identity_remember), isOn: $rememberAccess)
                        .accessibilityIdentifier("identity.remember")
                }
            } else if savedAccess {
                Label(L10n.text(.identity_access_intro), systemImage: "touchid")
                    .fixedSize(horizontal: false, vertical: true)
                accessControls
            } else {
                introduction
            }
            if let message {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(document == nil ? Color.primary : Theme.danger).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("identity.error")
            }
            if phoneCard == nil && (entering || savedAccess || savedPreview) && inserted == nil && !reading && !camera {
                Label(L10n.text(.identity_reinsert), systemImage: "creditcard")
                    .foregroundStyle(Theme.brand)
            }
            if phoneCard != nil && !savedPreview {
                Label(L10n.text(.phone_preview_privacy), systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if job == nil && !camera && (!entering || inserted != nil) && !(showUnlock && document == nil) {
                Label(L10n.text(savedPreview ? .identity_preview_retention :
                                (document == nil ? .identity_private : .identity_export_privacy)), systemImage: "lock")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            actions(hasDocument: document != nil)
        }
        .padding(24).frame(width: document == nil ? 582 : 632, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.jpeg, .heic, .heif, .png, .tiff]) { result in
            guard job == nil, !camera else { return }
            switch result {
            case .success(let url): scan { try await IdentityDocumentScan.scan(url) }
            case .failure: message = .identity_scan_failed
            }
        }
        // Opening the sheet is an explicit action. Re-rendering it or cancelling
        // authentication must never start a second prompt or a transfer.
        .task {
            guard !offeredPreview else { return }
            offeredPreview = true
            guard document == nil else { return }
            if let phoneCard {
                guard card == inserted else { close(); return }
                // A saved copy may have disappeared between the click and presentation.
                // Never turn View or Unlock into an implicit request to another device.
                guard phoneAction == (savedPreview ? .unlock : .importPhone) else { return }
                openPhone(phoneCard)
            } else if showUnlock, card == inserted { unlockPreview() }
        }
        .task(id: scanID) {
            guard let id = scanID else { return }
            // A cold accurate model can spend minutes compiling. Cap the entire scan, including fallback.
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            guard scanID == id else { return }
            reset()
            message = .identity_scan_failed
        }
        .onChange(of: document != nil) { old, present in if old && !present { close() } }
        .onChange(of: model.cardIsOnPhone) { _, phone in if phone != (phoneCard != nil) { close() } }
        .onChange(of: model.livePhoneCard?.id) { _, id in
            if let phoneCard, id != phoneCard.id { close() }
        }
        .onChange(of: model.selectedCard) { _, selected in
            guard phoneCard == nil, let selected, let certificate = selected.certificate else { return }
            // A second reader can become the fallback while the original card is in front of the camera.
            if selected.reader == card.reader && certificate.der != card.certificate?.der { close() }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in close() }
        .onDisappear { reset() }
    }

    private var progressLabel: L10n.Key {
        if unlockingPreview { return .identity_preview_progress }
        if phoneCard != nil { return .phone_preview_wait }
        if usingSavedAccess { return .identity_saved_reading }
        return reading ? .identity_reading : .identity_scanning
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L10n.text(.identity_introduction)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 22) {
                CardGuide(back: true).frame(width: 194)
                VStack(alignment: .leading, spacing: 12) {
                    Text(L10n.text(.identity_back)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        if IdentityCamera.available {
                            Button {
                                message = nil
                                camera = true
                            } label: {
                                Label(L10n.text(.identity_camera), systemImage: "camera")
                            }
                            .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                            .accessibilityIdentifier("identity.camera")
                        }
                        Button(L10n.text(.identity_choose)) { choosing = true }
                            .accessibilityIdentifier("identity.choose")
                    }.controlSize(.large)
                    if message == .identity_camera_denied {
                        Button(L10n.text(.identity_camera_settings)) {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") {
                                NSWorkspace.shared.open(url)
                            }
                        }.buttonStyle(.link)
                    }
                }
            }
        }
    }

    private var entry: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.text(scanned ? .identity_review : .identity_front)).fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 22) {
                VStack(spacing: 8) {
                    CardGuide(back: false, focus: focus) { focus = $0 }
                        .frame(width: 288)
                    Text(L10n.text(.identity_example)).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 10) {
                    field(.number, value: $number)
                    field(.birth, value: $birth)
                    field(.expiry, value: $expiry)
                }
                .opacity(showsPrivateContent ? 1 : 0)
                .accessibilityHidden(!showsPrivateContent)
            }
            if let focus {
                Text(L10n.text(focus.hint)).foregroundStyle(.secondary)
            }
            if fields == nil && !number.isEmpty && !birth.isEmpty && !expiry.isEmpty && message == nil {
                Text(L10n.text(.identity_invalid)).foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ item: PrintedField, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(L10n.text(item.title), systemImage: "\(item.rawValue).circle.fill")
                .font(.body.weight(.medium)).foregroundStyle(focus == item ? Theme.brand : .primary)
            TextField(item == .number ? "E12345678" : L10n.text(.identity_date_hint), text: value)
                .textFieldStyle(.roundedBorder).controlSize(.large).autocorrectionDisabled()
                .focused($focus, equals: item)
                .accessibilityLabel(L10n.text(item.title)).accessibilityHint(L10n.text(item.hint))
                .accessibilityIdentifier("identity.field.\(item.rawValue)")
                .onChange(of: value.wrappedValue) { _, text in
                    message = nil
                    if text.count > 32 { value.wrappedValue = String(text.prefix(32)) }
                }
        }
    }

    private func actions(hasDocument: Bool) -> some View {
        HStack(spacing: 12) {
            if hasDocument {
                Button(L10n.text(savedPreview ? .identity_preview_clear : .identity_clear), role: .destructive) {
                    model.clearCardDetails(card, onPhone: phoneCard != nil)
                    close()
                }.accessibilityIdentifier("identity.clear")
                Spacer()
                Button(L10n.text(.ui_done)) { close() }.keyboardShortcut(.defaultAction)
            } else if let phoneCard {
                Spacer()
                Button(L10n.text(.ui_cancel)) { close() }.keyboardShortcut(.cancelAction)
                if job == nil {
                    Button(L10n.text(savedPreview ? .identity_preview_open : .phone_preview_get)) {
                        openPhone(phoneCard)
                    }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(!canRead).accessibilityIdentifier("phone.identity.retry")
                }
            } else if showUnlock {
                if job == nil {
                    Button(L10n.text(.identity_preview_chip)) {
                        message = nil
                        useChip = true
                    }.buttonStyle(.link).accessibilityIdentifier("identity.preview.chip")
                }
                Spacer()
                Button(L10n.text(.ui_cancel)) { close() }.keyboardShortcut(.cancelAction)
                if job == nil {
                    Button(L10n.text(.identity_preview_open)) { unlockPreview() }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(!canRead).accessibilityIdentifier("identity.preview.unlock")
                }
            } else {
                if !reading {
                    Button(L10n.text(entering || camera ? .ui_back : .identity_manual)) {
                        let manual = !entering && !camera
                        reset()
                        entering = manual
                        focus = manual ? .number : nil
                    }.buttonStyle(.link).accessibilityIdentifier("identity.method")
                }
                Spacer()
                Button(L10n.text(.ui_cancel)) { close() }.keyboardShortcut(.cancelAction)
                if savedAccess && !entering && !camera && job == nil {
                    Button(L10n.text(.identity_read)) { read(saved: true) }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(!canRead).accessibilityIdentifier("identity.readSaved")
                } else if entering && job == nil {
                    Button(L10n.text(.identity_read)) { read() }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .disabled(fields == nil || !canRead)
                        .accessibilityIdentifier("identity.read")
                }
            }
        }
    }

    /// Saving the three access fields alone never grants consent to store a photo.
    private var storageControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            previewControls
            if phoneCard == nil && (savedAccess || !savedPreview) {
                accessControls
            }
        }
    }

    @ViewBuilder private var previewControls: some View {
        if let id = card.certificate?.sha1Hex {
            let saved = savedPreview
            HStack(spacing: 12) {
                Image(systemName: saved ? "lock.shield.fill" : "lock.shield")
                    .font(.title3).foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    let offer: L10n.Key = phoneCard == nil ? .identity_preview_offer : .phone_preview_offer
                    Text(L10n.text(saved ? .identity_preview_ready : offer))
                        .fontWeight(.semibold).accessibilityIdentifier("identity.previewStatus")
                    Text(L10n.text(saved ? .identity_preview_locked : .identity_preview_explain))
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                if saved {
                    Button(L10n.text(.identity_preview_delete), role: .destructive) {
                        message = model.forgetIdentityPreview(certID: id) ? nil : .identity_access_delete_failed
                    }
                    .disabled(!model.canChangeSigningMethod)
                    .accessibilityIdentifier("identity.preview.delete")
                } else if let inserted {
                    Button(L10n.text(.identity_preview_save)) {
                        do {
                            if let phoneCard { try model.savePhonePreview(phoneCard) }
                            else { try model.saveIdentityPreview(for: inserted) }
                            message = nil
                        } catch { message = .identity_preview_error }
                    }
                    .disabled(!model.canChangeSigningMethod || !showsPrivateContent)
                    .accessibilityIdentifier("identity.preview.save")
                }
            }
            .padding(14)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: Theme.Radius.control))
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var accessControls: some View {
        if let id = card.certificate?.sha1Hex {
            HStack(spacing: 10) {
                if savedAccess {
                    Label(L10n.text(savedPreview ? .identity_preview_access : .identity_access_ready),
                          systemImage: "key.fill")
                        .help(L10n.text(.identity_access_summary))
                    Spacer()
                    Button(L10n.text(.identity_access_forget), role: .destructive) {
                        message = model.forgetIdentityAccess(certID: id) ? nil : .identity_access_delete_failed
                    }
                    .disabled(!model.canChangeSigningMethod).accessibilityIdentifier("identity.forget")
                } else if let inserted {
                    Text(L10n.text(.identity_preview_access_info))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(L10n.text(.identity_access_save)) { saveAccess(for: inserted) }
                        .disabled(!model.canChangeSigningMethod).accessibilityIdentifier("identity.save")
                        .help(L10n.text(.identity_access_summary))
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func openPhone(_ selected: PhoneIdentityPreview.Card) {
        guard !closing, canRead, job == nil, currentDocument == nil else { return }
        message = nil
        let local = savedPreview
        unlockingPreview = local
        job = Task { @MainActor in
            defer { job = nil; unlockingPreview = false }
            do {
                try await model.openPhoneDetails(selected, from: local ? .keychain : .phone)
            } catch is CancellationError {
                // The user can still choose to unlock explicitly after cancelling.
            } catch {
                guard !Task.isCancelled else { return }
                if local { message = .identity_preview_failed; return }
                switch (error as? PhoneSignerFailure)?.code {
                case .declined, .cancelled: message = .phone_preview_declined
                case .noCard: message = .phone_preview_missing
                case .busy: message = .phone_preview_busy
                case .cardChanged: message = .phone_preview_mismatch
                default: message = .phone_preview_failed
                }
            }
        }
    }

    private func unlockPreview() {
        guard !closing, let selected = inserted, showUnlock, canRead, job == nil,
              model.identityDocument(for: selected) == nil else { return }
        message = nil
        unlockingPreview = true
        job = Task { @MainActor in
            defer { job = nil; unlockingPreview = false }
            do {
                try await model.restoreIdentityPreview(for: selected)
            } catch is CancellationError {
                // Leave an explicit choice, without a second prompt or a chip read.
            } catch {
                if !Task.isCancelled { message = .identity_preview_failed }
            }
        }
    }

    private func saveAccess(for selected: CardSlot) {
        do {
            try model.saveIdentityAccess(for: selected)
            message = nil
        } catch { message = .identity_access_error }
    }

    private func review(_ result: IdentityDocumentScan.Fields) {
        message = nil
        guard let id = result.holderID, id == card.certificate?.subjectSerialNumber else {
            message = .identity_mismatch
            return
        }
        number = String(result.documentNumber.prefix { $0 != "<" })
        birth = IdentityCardContent.printedDate(result.birthDate)
        expiry = IdentityCardContent.printedDate(result.expiryDate, expiry: true)
        scanned = true
        entering = true
    }

    private func scan(_ operation: @escaping () async throws -> IdentityDocumentScan.Fields) {
        message = nil
        let id = UUID()
        scanID = id
        job = Task { @MainActor in
            defer {
                if scanID == id {
                    scanID = nil
                    job = nil
                }
            }
            do {
                let result = try await operation()
                guard !Task.isCancelled, scanID == id else { return }
                review(result)
            } catch {
                if !Task.isCancelled, scanID == id { message = .identity_scan_failed }
            }
        }
    }

    private func read(saved: Bool = false) {
        let input = fields
        guard let inserted, job == nil, canRead, saved ? savedAccess : input != nil else { return }
        focus = nil
        message = nil
        reading = true
        usingSavedAccess = saved
        job = Task { @MainActor in
            defer { job = nil; reading = false; usingSavedAccess = false }
            do {
                if saved {
                    try await model.readUsingSavedAccess(for: inserted)
                } else if let input {
                    try await model.readIdentityDocument(for: inserted, documentNumber: input.documentNumber,
                                                         birthDate: input.birthDate, expiryDate: input.expiryDate)
                } else { return }
                guard !Task.isCancelled else { return }
                if rememberAccess && !saved { saveAccess(for: inserted) }
                clearFields()
            } catch is CancellationError {
                if !Task.isCancelled && !saved { message = .identity_failed }
            } catch let error as AppModel.CardStorageError {
                if !Task.isCancelled {
                    switch error {
                    case .invalidAccess: message = .identity_access_invalid
                    case .unavailable: message = .identity_failed
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? TravelDocumentReader.Failure {
                case .wrongCard: message = .identity_mismatch
                case .authenticationFailed, .invalidInput: message = .identity_auth_failed
                case .readerBusy: message = .identity_reader_busy
                case .applicationUnavailable: message = .identity_unavailable
                case .fileUnavailable: message = .identity_missing_data
                case .integrityFailed, .invalidDocument, .invalidResponse: message = .identity_integrity
                default: message = .identity_failed
                }
            }
        }
    }

    private func reset() {
        camera = false
        scanID = nil
        job?.cancel()
        job = nil
        clearFields()
        message = nil
    }

    private func clearFields() {
        number = ""
        birth = ""
        expiry = ""
        entering = false
        scanned = false
        rememberAccess = false
        focus = nil
    }

    private func close() {
        guard !closing else { return }
        closing = true
        reset()
        dismiss()
    }
}

/// A registered copy uses the same portrait, field actions and export checks as a live read.
/// The caller supplies the currently authorized document, never a retained snapshot.
struct MacIdentityValues: View {
    let certificateExpiry: Date?
    @Binding var message: L10n.Key?
    let currentDocument: () -> IdentityDocument?
    @Environment(\.redactionReasons) private var redaction
    @State private var copied: L10n.Key?
    @State private var savePanel: NSSavePanel?
    @State private var exportTask: Task<Void, Never>?
    @State private var exported = false

    private var showsPrivateContent: Bool {
        IdentityDisplayPrivacy.shared.isActive && redaction.isEmpty
    }

    var body: some View {
        Group {
            if let document = currentDocument() { details(document) }
        }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(1.6)) } catch { return }
            copied = nil
        }
        .task(id: exported) {
            guard exported else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            exported = false
        }
        .onDisappear {
            savePanel?.cancel(nil)
            savePanel = nil
            exportTask?.cancel()
            exportTask = nil
        }
    }

    private func details(_ doc: IdentityDocument) -> some View {
        HStack(alignment: .top, spacing: 24) {
            DocumentPortrait(data: doc.portrait, exporting: exportTask != nil, exported: exported,
                             export: exportPhoto)
                .disabled(savePanel != nil)
                .padding(.top, 4)
            ViewThatFits(in: .vertical) {
                values(doc).fixedSize(horizontal: false, vertical: true)
                ScrollView { values(doc).padding(.trailing, 12) }
                    .frame(height: 344)
            }
            .frame(maxHeight: 344)
        }
        .opacity(showsPrivateContent ? 1 : 0)
        .accessibilityHidden(!showsPrivateContent)
        .disabled(!showsPrivateContent)
        .accessibilityIdentifier("identity.document")
    }

    private func values(_ doc: IdentityDocument) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            detail(.identity_name, doc.fullName ?? [doc.surname, doc.givenNames].joined(separator: " "))
            detail(.identity_number, doc.documentNumber)
            detail(.identity_personal, doc.personalNumber)
            detail(.identity_birth, IdentityCardContent.printedDate(doc.fullBirthDate ?? doc.birthDate))
            detail(.identity_expiry, IdentityCardContent.printedDate(doc.expiryDate, expiry: true))
            detail(.identity_sex, doc.sex == "<" ? nil : doc.sex)
            detail(.identity_nationality, doc.nationality)
            detail(.identity_state, doc.issuingState)
            detail(.identity_place, doc.birthPlace)
            detail(.identity_address, doc.address)
            if let until = certificateExpiry {
                Divider().padding(.vertical, 6)
                detail(.identity_certificate, until.formatted(date: .long, time: .omitted))
                    .accessibilityIdentifier("identity.signingExpiry")
            }
        }
    }

    @ViewBuilder private func detail(_ key: L10n.Key, _ text: String?) -> some View {
        if let text, !text.isEmpty {
            let label = L10n.text(key)
            let feedback = copied == key
            let hint = L10n.text(feedback ? .identity_copied : .identity_copy_value, label)
            HStack(spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(label).foregroundStyle(.primary.opacity(0.65))
                        .frame(width: 154, alignment: .leading)
                    Text(verbatim: text).fontWeight(.medium)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Button { copy(text, key: key) } label: {
                    Image(systemName: feedback ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(feedback ? Theme.success : Color.secondary)
                        .frame(width: 26, height: 26).contentShape(Circle())
                }
                .nativeButtonStyle(.borderless)
                .buttonBorderShape(.circle)
                .help(hint).accessibilityLabel(hint)
                .accessibilityIdentifier("identity.copy.\(key.rawValue)")
            }
            .padding(.vertical, 1)
        }
    }

    private func copy(_ value: String, key: L10n.Key, to pasteboard: NSPasteboard = .general) {
        guard showsPrivateContent, currentDocument() != nil else { return }
        pasteboard.prepareForNewContents(with: .currentHostOnly)
        guard pasteboard.setString(value, forType: .string) else {
            copied = nil
            message = .identity_copy_error
            return
        }
        if message == .identity_copy_error { message = nil }
        copied = key
        AccessibilityNotification.Announcement(L10n.text(.identity_copied, L10n.text(key))).post()
    }

    private func exportPhoto() {
        guard showsPrivateContent, savePanel == nil, exportTask == nil,
              currentDocument() != nil,
              let window = NSApp.keyWindow else { return }
        let panel = NSSavePanel()
        panel.title = L10n.text(.identity_export_title)
        panel.nameFieldStringValue = L10n.text(.identity_photo_filename) + ".png"
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        savePanel = panel
        exported = false
        if message == .identity_export_error { message = nil }
        panel.beginSheetModal(for: window) { response in
            guard savePanel === panel else { return }
            savePanel = nil
            guard response == .OK, let url = panel.url else { return }
            savePhoto(to: url)
        }
    }

    // Revalidate the insertion or authorization after confirmation and again after decoding.
    private func savePhoto(to url: URL) {
        guard let data = currentDocument()?.portrait else { return }
        exportTask = Task { @MainActor in
            defer { exportTask = nil }
            do {
                let png = try await Task.detached(priority: .userInitiated) {
                    try IdentityPortraitExport.png(from: data)
                }.value
                guard !Task.isCancelled, currentDocument() != nil else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                try png.write(to: url, options: .atomic)
                exported = true
                AccessibilityNotification.Announcement(L10n.text(.identity_exported)).post()
            } catch {
                if !Task.isCancelled { message = .identity_export_error }
            }
        }
    }
}

/// Decode with the same size and type limits as the card face.
private struct DocumentPortrait: View {
    let data: Data
    let exporting: Bool
    let exported: Bool
    let export: () -> Void
    @State private var thumbnail: CGImage?
    @State private var failed = false
    @Environment(\.redactionReasons) private var redaction

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                if let thumbnail, redaction.isEmpty {
                    Image(decorative: thumbnail, scale: 1).resizable().scaledToFit()
                } else {
                    Image(systemName: "person.crop.rectangle").font(.largeTitle).foregroundStyle(.secondary)
                }
            }
            .frame(width: 136, height: 170)
            .background(.white)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.black.opacity(0.12)))
            .accessibilityHidden(true)
            if failed {
                Text(L10n.text(.identity_photo_unavailable)).foregroundStyle(.secondary)
            } else {
                Button(action: export) {
                    Label(L10n.text(exported ? .identity_exported : .identity_export),
                          systemImage: exported ? "checkmark" : "square.and.arrow.up")
                        .foregroundStyle(exported ? Theme.success : Theme.brand)
                        .frame(minWidth: 112)
                }
                .disabled(thumbnail == nil || exporting || !redaction.isEmpty)
                .accessibilityIdentifier("identity.export")
            }
        }
        .frame(minWidth: 136)
        .task(id: data) {
            thumbnail = nil
            failed = false
            let bytes = data
            let decoded = await Task.detached(priority: .userInitiated) { IDCardFace.thumbnail(bytes) }.value
            if !Task.isCancelled { thumbnail = decoded; failed = decoded == nil }
        }
        .onDisappear { thumbnail = nil }
    }
}

private enum PrintedField: Int, CaseIterable {
    case number = 1, birth, expiry
    var title: L10n.Key {
        switch self {
        case .number: .identity_number
        case .birth: .identity_birth
        case .expiry: .identity_expiry
        }
    }
    var hint: L10n.Key {
        switch self {
        case .number: .identity_number_hint
        case .birth: .identity_birth_hint
        case .expiry: .identity_expiry_hint
        }
    }
}

/// Schematic of the Moldovan ID. Only the three locations needed for access are interactive.
/// The examples never change to reflect a person's data.
private struct CardGuide: View {
    let back: Bool
    var focus: PrintedField? = nil
    var select: (PrintedField) -> Void = { _ in }
    private let ink = Color(rgb: 0x273A70)
    private let blue = Color(rgb: 0x214CCD)

    var body: some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let shape = RoundedRectangle(cornerRadius: 0.055 * w)
            ZStack(alignment: .topLeading) {
                shape.fill(LinearGradient(colors: [Color(rgb: 0xF6EAF1), Color(rgb: 0xE6EDFC), Color(rgb: 0xF8F4E9)],
                                          startPoint: .topLeading, endPoint: .bottomTrailing))
                if back {
                    Image(systemName: "cpu").font(.system(size: w * 0.15)).foregroundStyle(ink)
                        .offset(x: w * 0.08, y: h * 0.14)
                    ForEach(0..<4, id: \.self) { row in
                        line(w * (row == 2 ? 0.36 : 0.52)).offset(x: w * 0.34, y: h * (0.13 + Double(row) * 0.09))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(0..<3, id: \.self) { _ in
                            Text(verbatim: "‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹‹")
                                .font(.system(size: w * 0.043, weight: .bold, design: .monospaced))
                        }
                    }
                    .foregroundStyle(blue).frame(width: w * 0.89, height: h * 0.33)
                    .background(.white.opacity(0.9), in: RoundedRectangle(cornerRadius: 5))
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(blue, lineWidth: 2))
                    .offset(x: w * 0.055, y: h * 0.58)
                } else {
                    HStack {
                        Text(verbatim: "REPUBLICA MOLDOVA")
                        Spacer()
                        Text(verbatim: "CARTE DE IDENTITATE")
                    }.font(.system(size: w * 0.033, weight: .bold)).foregroundStyle(ink)
                        .frame(width: w * 0.88).offset(x: w * 0.06, y: h * 0.09)
                    Image(systemName: "person.fill").resizable().scaledToFit()
                        .foregroundStyle(ink.opacity(0.42)).frame(width: w * 0.19, height: h * 0.42, alignment: .bottom)
                        .padding(.horizontal, w * 0.02).background(ink.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                        .offset(x: w * 0.07, y: h * 0.26)
                    line(w * 0.32).offset(x: w * 0.36, y: h * 0.26)
                    line(w * 0.25).offset(x: w * 0.36, y: h * 0.38)
                    line(w * 0.055).offset(x: w * 0.36, y: h * 0.54)
                    line(w * 0.11).offset(x: w * 0.48, y: h * 0.54)
                    marker(.number, "E12345678").offset(x: w * 0.35, y: h * 0.62)
                    marker(.birth, "14 06 1990").offset(x: w * 0.65, y: h * 0.46)
                    marker(.expiry, "25 11 2035").offset(x: w * 0.35, y: h * 0.78)
                    Image(systemName: "signature").font(.system(size: 19)).foregroundStyle(ink.opacity(0.5))
                        .offset(x: w * 0.75, y: h * 0.78)
                }
                shape.strokeBorder(ink.opacity(0.18)).allowsHitTesting(false)
            }
        }.aspectRatio(1.586, contentMode: .fit).accessibilityHidden(true)
    }

    private func line(_ width: CGFloat) -> some View {
        Capsule().fill(ink.opacity(0.26)).frame(width: width, height: 5)
    }

    private func marker(_ field: PrintedField, _ example: String) -> some View {
        let selected = focus == field
        return Button { select(field) } label: {
            HStack(spacing: 3) {
                Image(systemName: "\(field.rawValue).circle.fill").font(.system(size: 14))
                Text(verbatim: example).font(.system(size: 10.5, weight: .semibold, design: .monospaced))
            }.frame(width: 90, height: 23)
                .foregroundStyle(selected ? .white : blue)
                .background(selected ? blue : Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(blue, lineWidth: selected ? 2 : 1))
        }.buttonStyle(.plain).focusable(false).help(L10n.text(field.title))
    }
}
