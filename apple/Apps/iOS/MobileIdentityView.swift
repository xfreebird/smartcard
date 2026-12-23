import SwiftUI
import MoldSignKit

/// A reader shortcut refers to the selected slot, independently of the NFC viewer.
enum MobileIdentitySource {
    case settings, nfc, reader(CardSlot), saved(String), read(expected: String?)

    var expected: String? {
        if case .read(let expected) = self { return expected }
        return nil
    }

    var fromRegistry: Bool {
        switch self {
        case .read, .saved: true
        default: false
        }
    }
}

/// Conceal the sheet in the app switcher without discarding the in-memory setup.
/// Losing access to protected data ends the entire session, including the draft.
struct MobileIdentityView: View {
    var source: MobileIdentitySource = .settings
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @State private var session = UUID()
    @State private var protected = UIApplication.shared.isProtectedDataAvailable

    var body: some View {
        ZStack {
            Color(uiColor: .systemGroupedBackground).ignoresSafeArea()
            if !model.demoMode && protected {
                IdentitySession(source: source)
                    .id(session)
                    .privacySensitive()
                    .opacity(phase == .active ? 1 : 0)
                    .allowsHitTesting(phase == .active)
                    .accessibilityHidden(phase != .active)
            }
            if !protected {
                Image(systemName: "lock.fill").font(.largeTitle).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(L10n.text(.identity_title))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: phase) { _, next in
            if next == .active { protected = UIApplication.shared.isProtectedDataAvailable }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            protected = false
            session = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataDidBecomeAvailableNotification)) { _ in
            protected = true
        }
    }
}

private struct IdentitySession: View {
    let source: MobileIdentitySource
    @Environment(MobileIdentityPreview.self) private var preview
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(AppModel.self) private var model
    @State private var draft = MobileIdentityDraft()
    @State private var result = MobileIdentityResult.empty
    @State private var useNFC = true
    @State private var selectedReader: String?
    @State private var accounts = [String]()
    private var copy: MobileIdentityVault.Copy? { result.copy }
    @State private var copied: L10n.Key?
    private var fromSaved: Bool { result.fromSaved }
    @State private var adding = false
    @State private var pendingDeletion: String?
    @State private var pinRequest: MobilePINRequest?
    @State private var cardDecision = DecisionChannel<Bool>()
    @State private var confirmation: MobileCertificateConfirmation?
    @State private var detailsOnly = false
    @State private var error: String?
    @State private var progress: L10n.Key?
    @State private var work: Task<Void, Never>?
    @State private var started = false
    private let vault = MobileIdentityVault()

    private var nfcAvailable: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if model.identitySample != nil { return true }
        #endif
        return model.nfcAvailable
    }
    private var reader: CardSlot? {
        #if DEBUG && targetEnvironment(simulator)
        // A reader can briefly lose its certificate while the chip session resets the slot.
        if !useNFC, model.identitySample == "reader-recheck" {
            return CardSlot(reader: "Test reader", generation: 1,
                            certificate: progress == nil ? MobileIdentitySample.readerCertificate() : nil)
        }
        #endif
        guard !useNFC, model.status != .unavailable else { return nil }
        if let selectedReader { return model.cards.first { $0.reader == selectedReader } }
        return model.cards.first
    }
    private var ready: Bool {
        guard model.canReadCardDetails else { return false }
        return useNFC ? nfcAvailable : reader?.certificate != nil && reader?.problemText == nil
    }
    private var sourceCard: CardSlot? {
        if case .reader(let card) = source { return card }
        return nil
    }
    private var unlockedDocument: IdentityDocument? {
        guard let expected = source.expected, let copy = preview.copy,
              copy.account == expected, accounts.contains(expected) else { return nil }
        return copy.document
    }
    private var viewingList: Bool { !accounts.isEmpty && copy == nil && !adding }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                #if DEBUG && targetEnvironment(simulator)
                if model.identitySample != nil {
                    Text(L10n.text(.demo_mode_title)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                #endif
                if let confirmation {
                    confirmCard(confirmation)
                } else if let copy {
                    details(copy).accessibilityElement(children: .contain).accessibilityIdentifier("identity.result")
                } else if viewingList {
                    saved
                } else {
                    entry
                }
            }
            .frame(maxWidth: 520)
            .padding(.horizontal, 20).padding(.vertical, 16)
            .frame(maxWidth: .infinity)
            .disabled(progress != nil && confirmation == nil)
        }
        .id(confirmation != nil ? 3 : copy == nil ? (viewingList ? 1 : 0) : 2)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let copy { resultActions(copy) }
        }
        .interactiveDismissDisabled(progress == .mobile_identity_saving ||
                                    copy.map { !accounts.contains($0.account) } == true)
        .sheet(item: $pinRequest) { MobileSavePINSheet(certificate: $0.certificate) }
        // Keep the scanned fields mounted for recovery without showing competing instructions.
        .opacity(progress == .identity_reading ? 0 : 1)
        .accessibilityHidden(progress == .identity_reading)
        .overlay {
            if let progress, confirmation == nil {
                ProgressView(L10n.text(progress)).multilineTextAlignment(.center)
                    .accessibilityIdentifier("identity.progress")
                    .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .padding(20)
            }
        }
        .alert(L10n.text(.identity_title), isPresented: Binding(
            get: { error != nil }, set: { if !$0 { error = nil } }
        ), presenting: error) { _ in
            Button(L10n.text(.ui_done)) { error = nil }
        } message: { text in Text(verbatim: text) }
        .toolbar {
            if copy == nil {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(.mobile_identity_close)) { dismiss() }
                        .accessibilityIdentifier("settings.sheet.done")
                }
            }
            if !source.fromRegistry && sourceCard == nil && !viewingList && !accounts.isEmpty {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        draft.clear()
                        result = .empty
                        adding = false
                        error = nil
                    } label: {
                        Label(L10n.text(.mobile_identity_list), systemImage: "chevron.backward")
                    }
                    .disabled(progress != nil).accessibilityIdentifier("identity.back")
                }
            }
        }
        .confirmationDialog(L10n.text(.identity_preview_delete), isPresented: Binding(
            get: { pendingDeletion != nil }, set: { if !$0 { pendingDeletion = nil } }
        ), titleVisibility: .visible, presenting: pendingDeletion) { account in
            Button(L10n.text(.ui_delete), role: .destructive) { delete(account) }
            Button(L10n.text(.ui_cancel), role: .cancel) {}
        } message: { _ in Text(L10n.text(.mobile_identity_delete)) }
        .onAppear {
            guard !started else { return }
            started = true
            useNFC = nfcAvailable && model.cards.isEmpty
            if !model.identityOffline {
                preview.refresh(model.mobileIdentityIndex())
                accounts = preview.accounts
            }
            #if DEBUG && targetEnvironment(simulator)
            if let mode = model.identitySample { loadSample(mode) }
            #endif
            preview.refresh(accounts)
            switch source {
            case .settings: return
            case .read(let expected):
                if let expected, let slot = model.cards.first(where: { $0.certificate?.sha1Hex == expected }) {
                    selectedReader = slot.reader
                    useNFC = false
                }
                adding = true
                return
            case .saved(let account):
                guard accounts.contains(account) else { error = L10n.text(.identity_preview_failed); return }
                if let copy = preview.copy, copy.account == account { result = .saved(copy) }
                else { unlock(account) }
                return
            case .nfc:
                useNFC = nfcAvailable
                let certificate = model.signingCertificate
                if let copy = preview.matching(requiresHolder: certificate != nil, holder: certificate?.subjectSerialNumber,
                                               certificate: certificate?.der) {
                    result = .saved(copy)
                    return
                }
            case .reader(let card):
                useNFC = false
                selectedReader = card.reader
                guard model.selectedCard == card, model.cards.contains(card) else { adding = true; return }
                if let copy = preview.matching(requiresHolder: true, holder: card.certificate?.subjectSerialNumber,
                                               certificate: card.certificate?.der) {
                    result = .saved(copy)
                    return
                }
            }
            let certificate = sourceCard?.certificate ?? model.signingCertificate
            let candidates = preview.index.candidates(for: certificate?.der)
            if candidates.isEmpty || (sourceCard != nil && candidates.count == 1 && candidates.first == preview.copy?.account) {
                // No saved match. Go directly to the printed fields for this reader.
                adding = true
            } else if candidates.count == 1, let account = candidates.first, preview.copy?.account != account {
                unlock(account)
            }
        }
        .onChange(of: phase) { _, next in
            if next == .background {
                draft.clearSavedFields()
                pendingDeletion = nil
                copied = nil
                result.background()
                // An interrupted read needs another explicit tap. A completed scan
                // awaiting the user's decision and an approved save can finish.
                if confirmation == nil && progress != .mobile_identity_saving {
                    work?.cancel()
                    work = nil
                    progress = nil
                }
            } else if next == .active, UIApplication.shared.isProtectedDataAvailable {
                if !preview.checkedAccounts {
                    if model.identityOffline { preview.refresh(accounts) }
                    else {
                        preview.refresh(model.mobileIdentityIndex())
                        accounts = preview.accounts
                    }
                }
                if let account = result.takeLockedAccount(in: accounts) { unlock(account) }
            }
        }
        .onDisappear {
            work?.cancel()
            cardDecision.resolve(false)
            work = nil
            progress = nil
        }
    }

    private func confirmCard(_ prompt: MobileCertificateConfirmation) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "person.text.rectangle").font(.largeTitle).foregroundStyle(Theme.brand)
            Text(L10n.text(.mobile_same_card_title)).font(.title2.bold())
                .multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            VStack(spacing: 10) {
                Text(verbatim: prompt.holder).font(.headline)
                LabeledContent(L10n.text(.identity_number), value: "•••• " + prompt.documentSuffix)
                LabeledContent(L10n.text(.ui_signing_certificate), value: "•••• " + prompt.certificateSuffix)
            }.monospacedDigit().padding(16).panel()
            Text(L10n.text(.mobile_same_card_hint)).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button { cardDecision.resolve(true) } label: {
                Label(L10n.text(.mobile_same_card_yes), systemImage: "checkmark")
                    .font(.headline).frame(maxWidth: .infinity)
            }
            .nativeButtonStyle(.prominent).controlSize(.large)
            .accessibilityIdentifier("identity.confirmCard")
            Button {
                detailsOnly = source.expected == nil
                cardDecision.resolve(false)
            } label: {
                Text(L10n.text(source.expected == nil ? .mobile_details_only : .ui_cancel))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }.accessibilityIdentifier("identity.declineLink")
        }.padding(.top, 12)
    }

    @ViewBuilder private var entry: some View {
        VStack(spacing: 12) {
            if let expected = source.expected, MobileIdentityVault.validAccount(expected) {
                Label(L10n.text(.card_unlinked_copy_hint), systemImage: "link")
                    .font(.subheadline.weight(.medium)).fixedSize(horizontal: false, vertical: true)
            }
            if nfcAvailable {
                Picker(L10n.text(.mobile_identity_how), selection: $useNFC) {
                    Text(L10n.text(.browser_nfc_method)).tag(true)
                    Text(L10n.text(.mobile_identity_reader)).tag(false)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("identity.method")
                .onChange(of: useNFC) { _, _ in error = nil }
            }
            if unlockedDocument == nil {
                Text(L10n.text(useNFC ? .mobile_identity_near : .mobile_identity_usb))
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .multilineTextAlignment(.center)
            }
            if !useNFC && progress == nil {
                if model.cards.count > 1 {
                    Picker(L10n.text(.mobile_identity_reader), selection: Binding(
                        get: { reader?.id ?? "" }, set: { selectedReader = $0 }
                    )) {
                        ForEach(model.cards) { card in Text(verbatim: card.reader).tag(card.id) }
                    }.pickerStyle(.menu)
                }
                if let reader {
                    if reader.certificate != nil {
                        Label(reader.reader, systemImage: "checkmark.circle.fill")
                            .font(.footnote).foregroundStyle(Theme.success)
                    } else if reader.problemText != nil {
                        Text(L10n.text(.identity_failed)).font(.callout).foregroundStyle(Theme.danger)
                    } else {
                        Text(L10n.text(.mobile_identity_wait))
                            .font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("identity.reader.checking")
                    }
                } else {
                    Label(L10n.text(.mobile_identity_no_reader), systemImage: "cable.connector")
                        .font(.footnote).foregroundStyle(Theme.brand)
                        .accessibilityIdentifier("identity.reader.missing")
                }
            }
            if !model.canReadCardDetails && (useNFC || reader?.certificate != nil) && progress == nil {
                Text(L10n.text(.mobile_identity_busy)).font(.footnote)
            }
        }
        .onChange(of: model.cards.map(\.id)) { _, ids in
            if let selectedReader, !ids.contains(selectedReader) { self.selectedReader = nil }
        }
        MobileIdentityEntry(expectedHolderID: reader?.certificate?.subjectSerialNumber,
                            isNFC: useNFC, ready: ready, read: read, savedDocument: unlockedDocument, draft: draft)
    }

    @ViewBuilder private var saved: some View {
        VStack(spacing: 12) {
            Image(systemName: "lock.shield").font(.system(size: 44)).foregroundStyle(Theme.brand)
            Text(L10n.text(.mobile_identity_saved)).font(.title3.bold())
            Text(L10n.text(.mobile_identity_unlock_hint)).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }.padding(.top, 12)
        VStack(spacing: 0) {
            ForEach(Array(accounts.enumerated()), id: \.element) { index, account in
                if index != 0 { Divider() }
                HStack {
                    Button { unlock(account) } label: {
                        Label(L10n.text(.mobile_identity_card, String(account.suffix(6)).uppercased()),
                              systemImage: "lock.open")
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(Rectangle())
                    }.accessibilityIdentifier("identity.saved.\(index)")
                    Menu {
                        Button(L10n.text(.identity_preview_delete), role: .destructive) { pendingDeletion = account }
                    } label: { Image(systemName: "ellipsis.circle").frame(width: 44, height: 44) }
                    .accessibilityLabel(L10n.text(.identity_preview_delete))
                }
            }
        }.padding(.leading, 16).padding(.trailing, 6).panel()
        Button { error = nil; adding = true } label: {
            Label(L10n.text(.mobile_identity_read_new), systemImage: "plus")
                .frame(maxWidth: .infinity, minHeight: 44)
        }.accessibilityIdentifier("identity.add")
    }

    private func resultActions(_ result: MobileIdentityVault.Copy) -> some View {
        let saved = accounts.contains(result.account)
        let close = Button { dismiss() } label: {
            Text(L10n.text(.mobile_identity_close))
                .frame(maxWidth: saved ? .infinity : nil, minHeight: 24)
        }
        .nativeButtonStyle(saved ? .prominent : .standard)
        .accessibilityIdentifier("settings.sheet.done")
        let saveCard = Button { save(result) } label: {
            Text(L10n.text(.mobile_save_card)).font(.headline)
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .nativeButtonStyle(.prominent)
        .accessibilityIdentifier("identity.save")

        return VStack(spacing: 0) {
            Divider()
            VStack(spacing: 10) {
                if saved {
                    Label(L10n.text(.identity_preview_ready), systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.medium)).foregroundStyle(Theme.success)
                        .accessibilityIdentifier("identity.savedStatus")
                    close
                } else {
                    Text(L10n.text(.mobile_identity_keychain))
                        .font(.footnote).foregroundStyle(.secondary)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            close.fixedSize(horizontal: true, vertical: false)
                            saveCard.lineLimit(1)
                        }
                        VStack(spacing: 8) { saveCard; close }
                    }
                }
            }
            .controlSize(.large)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 520)
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity)
        .background(.bar)
        .disabled(progress != nil)
    }

    @ViewBuilder private func details(_ result: MobileIdentityVault.Copy) -> some View {
        let document = result.document
        let account = result.account
        let saved = accounts.contains(account)
        let certificate = model.knownSigningCertificates.first { card in
            if let der = result.certificateDER {
                guard card.der == der else { return false }
            } else if !fromSaved { return false }
            guard !saved || preview.index.confirmsLink(account: account, certificate: card.der) else { return false }
            return document.matchesSigningCertificate(card.der)
        }
        if !fromSaved && !model.identityOffline && certificate == nil && !detailsOnly {
            Label {
                Text(result.certificateDER != nil ? L10n.text(.mobile_registration_failed) :
                     (useNFC ? NFCIdentityReader.certificateWarning() : L10n.text(.mobile_certificate_missing)))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            .font(.subheadline)
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(.background, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("identity.certificateWarning")
        }
        VStack(spacing: 12) {
            IDCardFace(card: face(document), portrait: document.portrait)
                .frame(maxWidth: 410)
                .accessibilityLabel(L10n.text(fromSaved ? .identity_preview_source : .identity_chip))
            MobilePhotoExportButton(portrait: document.portrait, error: $error)
        }
        if saved {
            VStack(spacing: 4) {
                if !fromSaved, certificate != nil {
                    Label(L10n.text(.card_link_done), systemImage: "checkmark.circle.fill")
                }
                Text(L10n.text(.mobile_identity_card, String(account.suffix(6)).uppercased())).monospacedDigit()
            }.font(.subheadline).foregroundStyle(.secondary)
        }
        if let certificate {
            if model.hasStoredPIN(certID: certificate.sha1Hex) {
                Label(L10n.text(.ui_pin_is_saved), systemImage: "key.fill")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                Button { pinRequest = MobilePINRequest(certificate: certificate) } label: {
                    Label(L10n.text(.mobile_pin_set), systemImage: "key").frame(maxWidth: .infinity)
                }
                .nativeButtonStyle(.automatic).controlSize(.large)
                .disabled(!model.canSaveMobilePIN(for: certificate))
                .accessibilityIdentifier("identity.savePIN")
            }
        }
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text(.identity_details))
                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, 16).accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                field(.identity_name, document.fullName ?? "\(document.surname) \(document.givenNames)", first: true)
                field(.identity_number, document.documentNumber)
                field(.identity_personal, document.personalNumber)
                field(.identity_birth, IdentityCardContent.documentBirthDate(document.fullBirthDate ?? document.birthDate))
                field(.identity_expiry, IdentityCardContent.documentExpiryDate(document.expiryDate))
                field(.identity_sex, document.sex == "<" ? nil : document.sex)
                field(.identity_nationality, document.nationality)
                field(.identity_state, document.issuingState)
                field(.identity_place, document.birthPlace)
                field(.identity_address, document.address)
            }.padding(.horizontal, 16).panel()
            if saved {
                Text(L10n.text(.mobile_identity_cleared))
                    .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 16)
            }
        }
        if accounts.contains(account) {
            Button(L10n.text(.identity_preview_delete), role: .destructive) { pendingDeletion = account }
                .frame(minHeight: 44)
        }
    }

    private func face(_ document: IdentityDocument) -> IdentityCardContent {
        .mobile(document, saved: fromSaved)
    }

    @ViewBuilder private func field(_ key: L10n.Key, _ value: String?, first: Bool = false) -> some View {
        if let value, !value.isEmpty {
            if !first { Divider() }
            MobileDetailRow(key: key, value: value, copied: $copied)
                .padding(.vertical, 6)
        }
    }

    private func perform(_ label: L10n.Key, failure: L10n.Key,
                         action: @escaping @MainActor () async throws -> Void) {
        guard work == nil, !model.demoMode else { return }
        error = nil
        progress = label
        work = Task { @MainActor in
            defer { if !Task.isCancelled { progress = nil; work = nil } }
            do {
                try Task.checkCancellation()
                try await action()
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = L10n.text(failure)
            }
        }
    }

    private func read(_ fields: IdentityDocumentScan.Fields) {
        guard ready else { return }
        let slot = reader, contactless = useNFC
        guard contactless || slot != nil else { return }
        detailsOnly = false
        perform(contactless ? .identity_nfc_hold : .identity_reading, failure: .identity_failed) {
            do {
                func readCard() async throws -> MobileIdentityVault.Copy {
                    try await model.readMobileIdentity(fields, reader: slot, expected: source.expected,
                                                       unlocked: preview.copy) { prompt in
                        await cardDecision.request(fallback: false, present: {
                            confirmation = prompt
                        }, dismiss: {
                            confirmation = nil
                        })
                    }
                }
                let result: MobileIdentityVault.Copy
                #if DEBUG && targetEnvironment(simulator)
                if let mode = model.identitySample {
                    // Hold the simulated read long enough to inspect the simultaneous slot check.
                    if mode == "reader-recheck" { try await Task.sleep(for: .seconds(15)) }
                    result = try MobileIdentitySample.copy(0)
                } else {
                    result = try await readCard()
                }
                #else
                result = try await readCard()
                #endif
                try Task.checkCancellation()
                if !model.identityOffline {
                    let index = model.mobileIdentityIndex()
                    accounts = index.accounts
                    preview.refresh(index)
                }
                let display = result.usingSavedAccount(in: accounts, preferred: source.expected)
                draft.clear()
                self.result = .chip(display)
                if accounts.contains(display.account) {
                    preview.show(display, accounts: accounts)
                }
            } catch is CancellationError {
                return
            } catch MobileIdentityVault.Failure.mismatch {
                self.error = L10n.text(.card_link_failed)
            } catch MobileIdentityVault.Failure.certificateUnavailable {
                self.error = contactless ? NFCIdentityReader.certificateWarning() : L10n.text(.mobile_certificate_missing)
            } catch MobileIdentityVault.Failure.registrationFailed {
                self.error = L10n.text(.mobile_registration_failed)
            } catch {
                try Task.checkCancellation()
                let message = NFCIdentityReader.message(for: error)
                if contactless { self.error = NFCIdentityReader.description(for: error) }
                else {
                    switch message {
                    case .identity_nfc_lost: self.error = L10n.text(.identity_failed)
                    case .identity_nfc_mismatch: self.error = L10n.text(.identity_mismatch)
                    case .nfc_busy: self.error = L10n.text(.mobile_identity_busy)
                    default: self.error = L10n.text(message)
                    }
                }
            }
        }
    }

    private func save(_ result: MobileIdentityVault.Copy) {
        let account = result.account
        perform(.mobile_identity_saving, failure: .identity_preview_error) {
            if !model.identityOffline {
                do {
                    try await Task.detached(priority: .userInitiated) { [vault] in
                        try vault.save(result.document, certificateDER: result.certificateDER)
                    }.value
                } catch MobileIdentityVault.Failure.alreadySaved { /* Keep the original. */ }
                model.mobileCopiesChanged()
                preview.refresh(model.mobileIdentityIndex())
            }
            try Task.checkCancellation()
            if !accounts.contains(account) { accounts.append(account) }
            if phase != .background { preview.show(result, accounts: accounts) }
        }
    }

    private func unlock(_ account: String) {
        guard work == nil else { return }
        result = .unlocking(account)
        perform(.identity_preview_progress, failure: .identity_preview_failed) {
            defer {
                if !Task.isCancelled, case .unlocking = self.result { self.result = .empty }
            }
            let result: MobileIdentityVault.Copy?
            if model.identityOffline {
                #if DEBUG && targetEnvironment(simulator)
                result = try (0...1).map(MobileIdentitySample.copy)
                    .first { $0.account == account }
                #else
                return
                #endif
            } else {
                result = try await vault.load(account: account, reason: L10n.text(.mobile_identity_unlock))
            }
            try Task.checkCancellation()
            guard let result else { throw MobileIdentityVault.Failure.invalidCopy }
            if !model.identityOffline {
                guard vault.accounts().contains(account) else { throw CancellationError() }
                model.registerMobileIdentity(result)
                preview.refresh(model.mobileIdentityIndex())
            }
            if let card = sourceCard {
                guard model.selectedCard == card, model.cards.contains(card),
                      let certificate = card.certificate,
                      preview.index.candidates(for: certificate.der).contains(result.account),
                      result.certificateDER == nil || result.certificateDER == certificate.der,
                      let holder = certificate.subjectSerialNumber, !holder.isEmpty,
                      result.document.personalNumber == holder else {
                    adding = true
                    error = L10n.text(.mobile_entry_mismatch)
                    return
                }
            }
            self.result = .saved(result)
            preview.show(result, accounts: accounts)
        }
    }

    private func delete(_ account: String) {
        guard work == nil, !model.demoMode else { return }
        guard model.identityOffline || vault.delete(account: account) else {
            error = L10n.text(.identity_access_delete_failed)
            return
        }
        error = nil
        if !model.identityOffline { model.mobileCopiesChanged() }
        accounts.removeAll { $0 == account }
        preview.refresh(accounts)
        result = .empty
        if source.fromRegistry { dismiss() }
        adding = sourceCard != nil
    }

    #if DEBUG && targetEnvironment(simulator)
    private func loadSample(_ mode: String) {
        useNFC = !["dongle", "home-reader", "reader-recheck"].contains(mode)
        do {
            if ["home", "home-locked", "home-reader-other", "home-reader-saved"].contains(mode) {
                accounts = [try MobileIdentitySample.copy(0).account]
            }
            if mode == "saved" || mode == "restored" || mode == "home-multiple" {
                accounts = try (0...1).map { try MobileIdentitySample.copy($0).account }
            }
            if mode == "fresh" || mode == "restored" {
                let sample = try MobileIdentitySample.copy(0)
                result = mode == "restored" ? .saved(sample) : .chip(sample)
            }
        } catch { self.error = L10n.text(.identity_missing_data) }
    }
    #endif
}

private extension View {
    func panel() -> some View {
        background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
    }
}

extension IdentityCardContent {
    static func mobile(_ document: IdentityDocument, saved: Bool) -> IdentityCardContent {
        let source = L10n.text(saved ? .identity_preview_source : .identity_chip)
        let labels = IdentityCardLabels(surname: L10n.text(.ui_surname), givenNames: L10n.text(.ui_given_names),
                                        validUntil: L10n.text(.identity_expiry), issuer: L10n.text(.identity_state),
                                        selected: source, reading: source, signing: source, ready: source)
        return IdentityCardContent(reader: source, surname: document.surname, givenNames: document.givenNames,
                                   validUntil: IdentityCardContent.documentExpiryDate(document.expiryDate),
                                   issuer: document.issuingState, hasIdentity: true, problem: nil,
                                   hueShift: 0, accessibilityLabel: source, labels: labels)
    }
}
