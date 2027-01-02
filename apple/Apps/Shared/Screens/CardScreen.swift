import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

struct CardTroubleshooting: View {
    @Environment(AppModel.self) private var model
    let usesReader: Bool

    var body: some View {
        if usesReader, model.selectedCard?.isToken == true {
            Label(L10n.text(model.signingCertificate?.tokenPIN?.instructions ?? .token_choose_certificate),
                  systemImage: "lock.shield")
        } else {
            if usesReader {
                Label(L10n.text(.ui_if_signing_fails_repeatedly_remove_and_reinsert_the_card), systemImage: "arrow.triangle.2.circlepath")
            }
            #if os(iOS)
            if !usesReader {
                Label(L10n.text(.nfc_one_card), systemImage: "wave.3.right")
            }
            #endif
            Label(L10n.text(.ui_the_pin_is_not_retried_automatically_too_many_incorrect_attempts_block_the_card), systemImage: "lock.shield")
            Label(L10n.text(.ui_the_pin_can_be_unblocked_at_cev), systemImage: "building.columns")
        }
    }
}

/// "Card": the card selector + the selected card's certificate and PIN.
struct CardScreen: View {
    var detailsOnly = false
    @Environment(AppModel.self) private var model
    @State private var changingPINFor: CardSlot?
    #if os(macOS)
    var inSettings = false
    @State private var panelWidth: CGFloat = 408
    @State private var savingPINFor: CardSlot?
    @State private var detailsFor: CardSlot?
    @State private var removal: Removal?
    private struct Removal {
        let card: CardSlot
        let pinOnly: Bool
    }
    @State private var removalFailed = false
    #endif
    #if os(iOS)
    @Environment(\.dismiss) private var dismiss
    @Environment(\.documentSigningWorkspace) private var forDocument
    private var detailCertificate: SigningService.CertificateSummary? {
        forDocument ? model.documentCertificate : model.signingCertificate
    }
    @State private var presentedSetting: MobileSettingsDestination?
    @State private var savingTokenPIN: MobilePINRequest?
    @State private var removal: SavedCardRemoval?
    #endif

    private var entityTitle: String {
        #if os(macOS)
        if inSettings { return L10n.text(.settings_connected) }
        #endif
        if model.signingCertificate?.isEPass2003 == true { return "ePass2003" }
        if model.signingCertificate?.isIDPrime == true { return "SafeNet eToken" }
        return L10n.text(.ui_card)
    }

    var body: some View {
        Group {
            #if os(iOS)
            if detailsOnly {
                Form { expandedDetails }
            } else {
            ScrollView {
                VStack(spacing: 28) {
                    SigningCardChoice(compact: true, inlineReaderCards: true)
                    VStack(spacing: 0) {
                        if model.signingCertificate != nil {
                            Button { presentedSetting = .details } label: {
                                mobileRow(detailCertificate?.isUSBToken == true ? .token_details : .card_details_title,
                                          icon: detailCertificate?.isUSBToken == true ? "key.horizontal" : "person.text.rectangle")
                            }.accessibilityIdentifier("card.details")
                        }
                    }.background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 22)).buttonStyle(.plain)
                }.frame(maxWidth: 560).padding(24).frame(maxWidth: .infinity)
            }.background(Color(uiColor: .systemGroupedBackground))
            }
            #else
            // Keep one sheet host across reader removal and source changes.
            VStack(spacing: 0) {
                if inSettings && model.offersSigningSource {
                    SigningSourcePicker().padding(.top, 12)
                }
                macCard
            }
            #endif
        }
        #if os(iOS)
        .sheet(item: $presentedSetting) { destination in
            let source: MobileIdentitySource = model.signingMethod == .nfc ? .nfc
                : model.selectedCard.map(MobileIdentitySource.reader) ?? .settings
            MobileSettingsSheet(destination: destination, identitySource: source)
        }
        .modifier(SavedCardRemovalAlert(removal: $removal, didForget: {
            if detailsOnly && !showsReaderCard { dismiss() }
        }))
        .sheet(item: $savingTokenPIN) { MobileSavePINSheet(certificate: $0.certificate, replacing: $0.replacing) }
        .onChange(of: detailCertificate?.sha1Hex) { _, _ in removal = nil }
        #endif
        #if os(macOS)
        .navigationTitle(entityTitle)
        .alert(L10n.text(.identity_access_delete_failed), isPresented: $removalFailed) {}
        .alert(L10n.text(removal?.pinOnly == true ? .card_remove_pin_question : .card_forget_question),
               isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { request in
            Button(L10n.text(request.pinOnly ? .card_pin_remove : .card_forget), role: .destructive) {
                guard model.selectedCard == request.card, !model.cardIsOnPhone,
                      model.canChangeSigningMethod, let cert = request.card.certificate else { return }
                removalFailed = !(request.pinOnly ? model.deleteSavedPIN(certID: cert.pinAccount() ?? cert.sha1Hex)
                                    : model.forgetCard(certID: cert.sha1Hex))
            }
            Button(L10n.text(.ui_cancel), role: .cancel) {}
        } message: { request in
            Text(L10n.text(request.pinOnly ? .card_remove_pin_info : .identity_forget_hint))
        }
        .onChange(of: model.selectedCard) { _, selected in
            if removal?.card != selected { removal = nil }
        }
        .sheet(item: $detailsFor) { card in
            IdentityDocumentSheet(card: card)
        }
        .sheet(item: $savingPINFor) { card in
            SaveSigningPINSheet(card: card)
        }
        .sheet(item: $changingPINFor) { card in
            ChangePINView(card: card).environment(model).appPreferences()
        }
        #else
        .navigationTitle(detailsOnly ? L10n.text(detailCertificate?.isUSBToken == true ? .token_details : .card_details_title) : entityTitle)
        .navigationBarTitleDisplayMode(.inline)
        .pinChangeDestination($changingPINFor)
        #endif
        .toolbar {
            if showsReaderCard {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.rereadCards() } label: { Label(L10n.text(model.selectedCard?.isToken == true ? .token_reread : .ui_read_the_card_again), systemImage: "arrow.clockwise") }
                        .disabled(model.cards.isEmpty || !model.canChangeSigningMethod)
                        .help(L10n.text(.ui_read_the_cards_again_after_removing_or_changing_a_card))
                }
            }
        }
    }

    #if os(iOS)
    private func mobileRow(_ title: L10n.Key, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(Theme.brand).frame(width: 26)
            Text(L10n.text(title)).foregroundStyle(.primary)
            Spacer()
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }.padding(18).frame(minHeight: 60).contentShape(Rectangle())
    }
    #endif

    @ViewBuilder
    private func changePINButton(for certificate: SigningService.CertificateSummary) -> some View {
        if let card = model.pinChangeCard, card.certificate == certificate {
            Button { changingPINFor = card } label: {
                Label(L10n.text(.pin_change_title), systemImage: "rectangle.and.pencil.and.ellipsis")
            }
            .disabled(!model.canChangeCardPIN(for: card))
            .accessibilityIdentifier("card.pin.change")
            NewPINWithPUKStub()
        } else if certificate.isUSBToken, let card = model.selectedCard, card.certificate == certificate,
                  case .changePIN(let enabled, let reason)? = model.tokenMenu(for: card).items.first {
            Button { changingPINFor = card } label: {
                Label(L10n.text(.token_change_pin), systemImage: "rectangle.and.pencil.and.ellipsis")
            }
            .disabled(!enabled)
            .accessibilityIdentifier("card.pin.change")
            if let reason { Text(L10n.text(reason)).font(.caption).foregroundStyle(.secondary) }
            NewPINWithPUKStub()
        }
    }

    private var showsReaderCard: Bool {
        #if os(iOS)
        model.signingMethod == .reader
        #else
        !model.cardIsOnPhone
        #endif
    }

    #if os(iOS)
    @ViewBuilder
    private var expandedDetails: some View {
        if !model.demoMode && detailCertificate?.isUSBToken != true &&
            !(showsReaderCard && model.selectedCard?.isToken == true) &&
            !(forDocument && showsReaderCard && model.waitingForHomeCard) {
            Section {
                Button { presentedSetting = .identity } label: {
                    HStack {
                        Label(L10n.text(.identity_title), systemImage: "person.crop.rectangle.stack")
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote.bold()).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .accessibilityIdentifier("certificate.identity")
                .disabled(!model.canChangeSigningMethod)
            }
        }
        if let cert = detailCertificate {
            if let kind = cert.tokenPIN {
                Section {
                    if let account = cert.savedPINCredentialID {
                        let saved = model.hasStoredPIN(certID: account)
                        Label(L10n.text(saved ? .ui_pin_is_saved : .ui_pin_is_not_saved), systemImage: saved ? "key.fill" : "key")
                        if saved && !model.savedTokenPINIsVerified(for: cert) {
                            Text(L10n.text(.token_pin_unverified)).font(.caption).foregroundStyle(.secondary)
                        }
                        if saved {
                            changeSavedPINButton(for: cert)
                            Button(role: .destructive) { removal = .pin(account) } label: {
                                MobileCardRemovalLabel(title: .card_pin_remove)
                            }.accessibilityIdentifier("card.pin.remove")
                        } else {
                            Button { savingTokenPIN = MobilePINRequest(certificate: cert) } label: {
                                Label(L10n.text(.card_pin_save), systemImage: "key")
                            }
                            .disabled(!model.canSaveMobilePIN(for: cert))
                            .accessibilityIdentifier("card.pin.save")
                        }
                    }
                    if showsReaderCard { changePINButton(for: cert) }
                    Text(L10n.text(kind.instructions)).font(.footnote).foregroundStyle(.secondary)
                        .accessibilityIdentifier("card.pin.status")
                }
            } else {
                pinSection(for: cert)
            }
            Section(L10n.text(.ui_signing_certificate)) {
                certificateDetails(cert)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        } else {
            Section { savedPINsLink }
        }
    }
    #endif

    @ViewBuilder
    private func certificateDetails(_ cert: SigningService.CertificateSummary) -> some View {
        #if os(iOS)
        MobileCertificateFields(cert: cert, reader: showsReaderCard ? model.selectedCard?.reader : nil)
        #else
        MacCertificateFields(cert: cert)
        if showsReaderCard, let reader = model.selectedCard?.reader {
            LabeledContent(L10n.text(.ui_reader), value: reader)
        }
        if model.cardIsOnPhone, let phone = model.phoneSigner.phone {
            LabeledContent(L10n.text(.phone_source_phone), value: phone.name)
        }
        #endif
    }

    #if os(macOS)
    private var macCard: some View {
        let faceWidth = CardSelector.Size.large.faceWidth(available: panelWidth)
        return ScrollView {
            VStack(spacing: 16) {
                if model.cardIsOnPhone {
                    PhoneSignerPanel(cardWidth: faceWidth,
                                     placement: inSettings ? .settings : .main)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity)
                } else {
                    // A populated reader carousel already includes four points for the shadow.
                    CardSelector(size: .large, presentDocument: { detailsFor = $0 })
                        .padding(.vertical, model.displayedCards.isEmpty ? 4 : 0)
                    if model.cards.count > 1 {
                        Text(L10n.text(.ui_swipe_horizontally_or_use_the_arrows_to_choose_a_card_right_click_to_read_it_again))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 0) {
                    if let cert = model.signingCertificate {
                        if model.cardIsOnPhone {
                            pinRow(symbol: "iphone", status: .phone_pin_on_phone) {
                                EmptyView()
                            }.accessibilityIdentifier("card.pin.phone")
                        } else if let kind = cert.tokenPIN, !cert.supportsSavedPIN, cert.pinAccount().map({ model.hasStoredPIN(certID: $0) }) != true {
                            pinRow(symbol: "key", status: kind.instructions) {
                                EmptyView()
                            }
                        } else if let card = model.selectedCard, card.certificate?.der == cert.der {
                            readerPIN(card, certificate: cert)
                            VStack(alignment: .leading, spacing: 10) { changePINButton(for: cert) }
                                .buttonStyle(.borderless)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16).padding(.bottom, 14)
                        }
                        Divider().padding(.leading, 54)
                        cardDisclosure(.ui_signing_certificate, symbol: "checkmark.seal") {
                            certificateDetails(cert).labeledContentStyle(CertificateRow())
                        }
                        .accessibilityIdentifier("card.certificate.details")
                        Divider().padding(.leading, 54)
                    }
                    cardDisclosure(!model.cardIsOnPhone && model.selectedCard?.isToken == true ? .token_help_heading : .ui_card_problems, symbol: "questionmark.circle") {
                        CardTroubleshooting(usesReader: !model.cardIsOnPhone).font(.callout)
                    }
                    .accessibilityIdentifier("card.troubleshooting")
                }
                .frame(maxWidth: model.signingCertificate == nil ? faceWidth : .infinity)
                .background(.primary.opacity(model.signingCertificate == nil ? 0 : 0.04),
                            in: RoundedRectangle(cornerRadius: Theme.Radius.card))
                if !model.cardIsOnPhone, let card = model.selectedCard, let certificate = card.certificate,
                   canForget(certificate) {
                    Button(role: .destructive) { removal = Removal(card: card, pinOnly: false) } label: {
                        Label(L10n.text(.card_forget), systemImage: "trash").foregroundStyle(Theme.danger)
                    }
                    .buttonStyle(.borderless)
                    .disabled(!model.canChangeSigningMethod)
                    .accessibilityIdentifier("card.pin.delete")
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .padding(.horizontal, 14)
                }
            }
            .frame(maxWidth: 620)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { panelWidth = $0 }
            .padding(.horizontal, 24).padding(.top, 14).padding(.bottom, 24)
            .frame(maxWidth: .infinity)
        }
    }

    private func canForget(_ certificate: SigningService.CertificateSummary) -> Bool {
        guard !certificate.isUSBToken else { return false }
        let id = certificate.sha1Hex
        return model.knownSigningCertificates.contains { $0.der == certificate.der } ||
            model.hasStoredPIN(certID: id) || model.hasStoredIdentityAccess(certID: id) ||
            model.hasStoredIdentityPreview(certID: id)
    }

    private func readerPIN(_ card: CardSlot, certificate: SigningService.CertificateSummary) -> some View {
        let saved = certificate.pinAccount().map { model.hasStoredPIN(certID: $0) } == true
        return pinRow(symbol: saved ? "key.fill" : "key",
                      status: saved ? (certificate.isUSBToken && !model.savedTokenPINIsVerified(for: certificate)
                                      ? .token_pin_unverified : .card_signing_pin_saved) : .card_signing_pin_empty,
                      title: certificate.tokenPIN?.hint ?? .card_signing_pin) {
            if !model.demoMode {
                if saved {
                    Button { removal = Removal(card: card, pinOnly: true) } label: {
                        Text(L10n.text(.card_pin_remove)).frame(minWidth: 106)
                    }
                    .disabled(!model.canChangeSigningMethod)
                    .accessibilityIdentifier("card.pin.remove")
                } else {
                    Button { savingPINFor = card } label: {
                        Text(L10n.text(.card_pin_save)).frame(minWidth: 106)
                    }
                    .disabled(!model.canSaveSigningPIN(for: card))
                    .accessibilityIdentifier("card.pin.save")
                }
            }
        }
    }

    private func pinRow(symbol: String, status: L10n.Key, title: L10n.Key = .card_signing_pin,
                        @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            cardSymbol(symbol)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(title)).fontWeight(.semibold)
                Text(L10n.text(status)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("card.pin.status")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action().controlSize(.large).fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    private func cardSymbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 17, weight: .medium))
            .foregroundStyle(Theme.brand).frame(width: 24).accessibilityHidden(true)
    }

    /// Keep the native Form alignment when the certificate expands in the reader view.
    struct CertificateRow: LabeledContentStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                configuration.label.fixedSize()
                configuration.content
                    .multilineTextAlignment(.trailing)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func cardDisclosure(_ title: L10n.Key, symbol: String,
                                @ViewBuilder content: @escaping () -> some View) -> some View {
        FullWidthDisclosure(groupedRow: true) {
            HStack(spacing: 14) {
                cardSymbol(symbol)
                Text(L10n.text(title)).fontWeight(.medium)
            }
        } content: {
            VStack(alignment: .leading, spacing: 12) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 54).padding(.bottom, 16).padding(.trailing, 16)
        }
    }
    #else
    private func changeSavedPINButton(for cert: SigningService.CertificateSummary) -> some View {
        Button { savingTokenPIN = MobilePINRequest(certificate: cert, replacing: true) } label: {
            Label(L10n.text(.saved_pin_change), systemImage: "key")
        }
        .disabled(!model.canReplaceSavedPIN(for: cert))
        .accessibilityIdentifier("card.pin.replace")
    }

    private func pinSection(for cert: SigningService.CertificateSummary) -> some View {
        let saved = model.hasStoredPIN(certID: cert.sha1Hex)
        let known = saved || model.knownSigningCertificates.contains { $0.sha1Hex == cert.sha1Hex }
        return Section {
            Label(L10n.text(saved ? .ui_pin_is_saved : .ui_pin_is_not_saved), systemImage: saved ? "key.fill" : "key")
                .accessibilityIdentifier("card.pin.status")
            if saved {
                changeSavedPINButton(for: cert)
                Button(role: .destructive) { removal = .pin(cert.sha1Hex) } label: {
                    MobileCardRemovalLabel(title: .card_pin_remove)
                }
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("card.pin.remove")
            }
            if known {
                Button(role: .destructive) { removal = .card(cert.sha1Hex) } label: {
                    MobileCardRemovalLabel(title: .card_forget)
                }
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("card.pin.delete")
            }
            changePINButton(for: cert)
            if showsReaderCard && model.nfcAvailable {
                Button {
                    model.useReaderCardWithNFC()
                    if detailsOnly { dismiss() }
                } label: {
                    Label(L10n.text(.card_use_with_nfc), systemImage: "wave.3.right")
                }
                .accessibilityIdentifier("card.useWithNFC")
                .disabled(!model.canChangeSigningMethod)
            }
            savedPINsLink
        } header: {
            Text(L10n.text(.ui_pin))
        } footer: {
            Text(L10n.text(.pin_shared_channels))
        }
    }

    private var savedPINsLink: some View {
        Button { presentedSetting = .pins } label: {
            Label(L10n.text(.card_saved_identities_title), systemImage: "rectangle.stack")
        }
        .accessibilityIdentifier("card.savedPINs")
    }
    #endif


}

#if os(iOS)
struct MobileCertificateFields: View {
    let cert: SigningService.CertificateSummary
    var reader: String? = nil
    @State private var copiedKey: L10n.Key?

    var body: some View {
        certificateRow(.ui_holder, cert.holder)
        if let organization = cert.organization { certificateRow(.cert_label_organization, organization) }
        certificateRow(.ui_issuer, cert.issuerName)
        if let until = cert.notAfter {
            certificateRow(.ui_valid_until, until.formatted(date: .long, time: .omitted))
        }
        certificateRow(.ui_serial_number, cert.serialDecimal)
        certificateRow(.ui_sha_1, cert.sha1Hex, monospaced: true)
        if let reader {
            certificateRow(.ui_reader, reader)
        }
    }

    private func certificateRow(_ key: L10n.Key, _ value: String, monospaced: Bool = false) -> some View {
        MobileDetailRow(key: key, value: value, copied: $copiedKey, monospaced: monospaced,
                        identifierPrefix: "certificate.copy")
    }
}
#endif

#if os(macOS)
struct MacCertificateFields: View {
    let cert: SigningService.CertificateSummary
    @State private var copied = false

    var body: some View {
        LabeledContent(L10n.text(.ui_holder), value: cert.holder)
        if let organization = cert.organization {
            LabeledContent(L10n.text(.cert_label_organization), value: organization)
        }
        LabeledContent(L10n.text(.ui_issuer), value: cert.issuerName)
        if let until = cert.notAfter {
            LabeledContent(L10n.text(.ui_valid_until), value: until.formatted(date: .long, time: .omitted))
        }
        LabeledContent(L10n.text(.ui_serial_number), value: cert.serialDecimal)
        LabeledContent(L10n.text(.ui_sha_1)) {
            HStack {
                Text(cert.sha1Hex).font(.caption.monospaced()).textSelection(.enabled)
                Button {
                    copy(cert.sha1Hex)
                } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                    .nativeButtonStyle(.borderless)
                    .buttonBorderShape(.circle)
                    .accessibilityLabel(L10n.text(.ui_copy_sha_1))
            }
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
    }
}

/// Keep the original slot throughout the sheet. A new insertion can reuse the same reader name.
struct SaveSigningPINSheet: View {
    let card: CardSlot?
    let certificate: SigningService.CertificateSummary?
    /// Replaces the PIN already saved for the certificate, also while its device is disconnected.
    let replacing: Bool

    init(card: CardSlot) { (self.card, certificate, replacing) = (card, card.certificate, false) }
    init(replacing certificate: SigningService.CertificateSummary) {
        (card, self.certificate, replacing) = (nil, certificate, true)
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var saveFailed = false
    @State private var writeFailed = false
    @State private var closing = false
    @State private var saveAuthority: AppModel.PINSaveAuthority?
    @FocusState private var focus: PINSaveField?

    private var available: Bool {
        canStore && (saveAuthority.map { model.pinSaveAuthorityIsCurrent($0, for: certificate) } ?? true)
    }

    private var canStore: Bool {
        if replacing, let certificate {
            return writeFailed ? model.canWriteSavedPIN(for: certificate) : model.canReplaceSavedPIN(for: certificate)
        }
        guard let card else { return false }
        return model.selectedCard == card && model.canSaveSigningPIN(for: card)
    }

    private var validPIN: Bool {
        certificate?.acceptsSigningPIN(pin) == true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L10n.text(replacing ? .saved_pin_change : .card_pin_save)).font(.title2.weight(.semibold))
            if let certificate {
                PINIdentityHeader(holder: certificate.holder, identity: certificate.isUSBToken ? certificate.pinPromptIdentity : nil,
                                  family: certificate.tokenPIN?.family)
            }
            Text(L10n.text(certificate?.isUSBToken == true ? .token_pin_save_hint : .card_pin_save_hint))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            PINSaveFields(kind: certificate?.tokenPIN, country: certificate?.country ?? .moldova, pin: $pin, confirmation: $confirmation,
                          saveFailed: $saveFailed, validPIN: validPIN, focus: $focus, save: save)
            Divider()
            HStack {
                Spacer()
                Button(L10n.text(.ui_cancel), role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                Button(L10n.text(.card_pin_save)) { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!validPIN || pin != confirmation || !available)
                    .accessibilityIdentifier("card.pin.submit")
            }
        }
        .padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true)
        .privacySensitive()
        .onAppear {
            if saveAuthority == nil { saveAuthority = model.pinSaveAuthority(for: certificate) }
            focus = .pin
        }
        .onChange(of: available, initial: true) { _, ready in if !ready { close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in close() }
        .onDisappear { clear() }
    }

    private func save() {
        guard available, let saveAuthority else { return close() }
        guard validPIN, pin == confirmation else { return }
        do {
            if replacing, let certificate { try model.replaceSavedPIN(pin, for: certificate, authority: saveAuthority) }
            else if let card { try model.saveSigningPIN(pin, for: card, authority: saveAuthority) }
            close()
        } catch {
            saveFailed = true
            writeFailed = true
            clear()
            focus = .pin
        }
    }

    private func clear() {
        focus = nil
        pin = ""
        confirmation = ""
    }

    private func close() {
        guard !closing else { return }
        closing = true
        clear()
        dismiss()
    }
}
#endif
