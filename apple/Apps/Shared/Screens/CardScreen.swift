import SwiftUI
import UniformTypeIdentifiers
import MoldSignKit

/// "Card": the card selector + the selected card's certificate and PIN.
struct CardScreen: View {
    var detailsOnly = false
    @Environment(AppModel.self) private var model
    #if os(macOS)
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
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var presentedSetting: MobileSettingsDestination?
    @State private var removal: SavedCardRemoval?
    #endif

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
                                mobileRow(.card_details_title, icon: "person.text.rectangle")
                            }.accessibilityIdentifier("card.details")
                        }
                    }.background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 22)).buttonStyle(.plain)
                }.frame(maxWidth: 560).padding(24).frame(maxWidth: .infinity)
            }.background(Color(uiColor: .systemGroupedBackground))
            }
            #else
            // Keep one sheet host when the user takes the card out to show it to the camera.
            VStack(spacing: 0) {
                if !model.cardIsOnPhone, let card = model.selectedCard, let cert = card.certificate,
                   model.signingCertificate?.der == cert.der {
                    readerCard(card, certificate: cert)
                } else {
                    cardForm
                }
            }
            #endif
        }
        #if os(iOS)
        .safeAreaInset(edge: .top, spacing: 0) { if model.showsDemoNotice { DemoModeBanner() } }
        .sheet(item: $presentedSetting) { destination in
            let source: MobileIdentitySource = model.signingMethod == .nfc ? .nfc
                : model.selectedCard.map(MobileIdentitySource.reader) ?? .settings
            MobileSettingsSheet(destination: destination, identitySource: source)
        }
        .modifier(SavedCardRemovalAlert(removal: $removal, didForget: {
            if detailsOnly && !showsReaderCard { dismiss() }
        }))
        .onChange(of: model.signingCertificate?.sha1Hex) { _, _ in removal = nil }
        #endif
        #if os(macOS)
        .navigationTitle(L10n.text(.ui_card))
        .alert(L10n.text(.identity_access_delete_failed), isPresented: $removalFailed) {}
        .alert(L10n.text(removal?.pinOnly == true ? .card_remove_pin_question : .card_forget_question),
               isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { request in
            Button(L10n.text(request.pinOnly ? .card_pin_remove : .card_forget), role: .destructive) {
                guard model.selectedCard == request.card, !model.cardIsOnPhone,
                      model.canChangeSigningMethod, let cert = request.card.certificate else { return }
                removalFailed = !(request.pinOnly ? model.deleteSavedPIN(certID: cert.sha1Hex)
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
        #else
        .navigationTitle(L10n.text(detailsOnly ? .card_details_title : .settings_card_reader))
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            if showsReaderCard {
                ToolbarItem(placement: .primaryAction) {
                    Button { model.rereadCards() } label: { Label(L10n.text(.ui_read_the_card_again), systemImage: "arrow.clockwise") }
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

    private var cardForm: some View {
        Form {
            cardSection
            detailSections
        }
        .formStyle(.grouped)
    }

    private var cardSection: some View {
        Section {
            cardChoice
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                .listRowBackground(Color.clear)
        } footer: {
            cardSelectionHint
        }
    }

    @ViewBuilder
    private var cardChoice: some View {
        #if os(iOS)
        SigningCardChoice(size: cardSize)
        #else
        if model.cardIsOnPhone {
            PhoneSignerPanel(cardWidth: 288).frame(maxWidth: .infinity)
        } else {
            CardSelector(size: cardSize, presentDocument: { detailsFor = $0 })
        }
        #endif
    }

    @ViewBuilder
    private var cardSelectionHint: some View {
        if model.cards.count > 1 && showsReaderCard {
            #if os(macOS)
            Text(L10n.text(.ui_swipe_horizontally_or_use_the_arrows_to_choose_a_card_right_click_to_read_it_again))
            #else
            Text(L10n.text(.ui_swipe_horizontally_or_use_the_arrows_to_choose_a_card_touch_and_hold_to_read_it_again))
            #endif
        }
    }

    private var showsReaderCard: Bool {
        #if os(iOS)
        model.signingMethod == .reader
        #else
        !model.cardIsOnPhone
        #endif
    }

    @ViewBuilder
    private var detailSections: some View {
        #if os(iOS)
        Section {
            if model.signingCertificate != nil {
                Button { presentedSetting = .details } label: {
                    Label(L10n.text(.card_details_title), systemImage: "person.text.rectangle")
                }.accessibilityIdentifier("card.details")
            }
            savedPINsLink
        }
        Section {
            DisclosureGroup(L10n.text(.card_help_title)) {
                Text(L10n.text(.ui_the_pin_is_not_retried_automatically_after_3_incorrect_attempts_the_card_is_blocked))
                Text(L10n.text(.ui_the_pin_can_be_unblocked_at_cev))
            }
        }
        #else
        expandedDetails
        #endif
    }

    @ViewBuilder
    private var expandedDetails: some View {
        #if os(iOS)
        if !model.demoMode {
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
        #endif
        if let cert = model.signingCertificate {
            if model.cardIsOnPhone {
                Section(L10n.text(.ui_pin)) {
                    Label(L10n.text(.phone_pin_on_phone), systemImage: "iphone").accessibilityIdentifier("card.pin.phone")
                }
            } else {
                #if os(iOS)
                pinSection(for: cert)
                #endif
            }
            #if os(macOS)
            Section {
                SettingsDisclosure(title: .ui_signing_certificate) { certificateDetails(cert) }
                    .accessibilityIdentifier("card.certificate.details")
            }
            #else
            Section(L10n.text(.ui_signing_certificate)) {
                certificateDetails(cert)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
            #endif
        }

        #if os(iOS)
        if model.signingCertificate == nil {
            Section { savedPINsLink }
        }
        Section(L10n.text(.ui_card_problems)) { cardProblems }.font(.callout)
        #else
        Section {
            SettingsDisclosure(title: .ui_card_problems) {
                VStack(alignment: .leading, spacing: 12) { cardProblems }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, 16)
                    .padding(.vertical, 8)
            }
                .accessibilityIdentifier("card.troubleshooting")
        }.font(.callout)
        #endif
    }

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

    @ViewBuilder
    private var cardProblems: some View {
        if !model.cardIsOnPhone {
            Label(L10n.text(.ui_if_signing_fails_repeatedly_remove_and_reinsert_the_card), systemImage: "arrow.triangle.2.circlepath")
        }
        Label(L10n.text(.ui_the_pin_is_not_retried_automatically_after_3_incorrect_attempts_the_card_is_blocked), systemImage: "lock.shield")
        Label(L10n.text(.ui_the_pin_can_be_unblocked_at_cev), systemImage: "building.columns")
    }

    #if os(macOS)
    private func readerCard(_ card: CardSlot, certificate: SigningService.CertificateSummary) -> some View {
        let saved = model.hasStoredPIN(certID: certificate.sha1Hex)
        let access = model.hasStoredIdentityAccess(certID: certificate.sha1Hex)
        let preview = model.hasStoredIdentityPreview(certID: certificate.sha1Hex)
        let canForget = saved || access || preview || model.knownSigningCertificates.contains { $0.sha1Hex == certificate.sha1Hex }
        let hasDocument = model.identityDocument(for: card) != nil
        let documentStatus: L10n.Key
        if hasDocument {
            documentStatus = model.identityFromSavedPreview ? .identity_preview_viewing :
                             (preview ? .identity_preview_ready : (access ? .card_document_ready : .identity_chip))
        } else {
            documentStatus = preview ? .identity_preview_ready : (access ? .card_document_saved : .card_document_start)
        }
        let documentAction = CardDetailsAction(visible: hasDocument, savedCopy: preview, savedAccess: access)
        return ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    cardChoice
                    cardSelectionHint.font(.callout).foregroundStyle(.secondary)
                }
                VStack(spacing: 0) {
                    if !model.demoMode {
                        actionRow(symbol: "person.text.rectangle", title: .identity_title, status: documentStatus) {
                            Button { detailsFor = card } label: {
                                Text(L10n.text(documentAction.title))
                                    .frame(minWidth: 106)
                            }
                            .nativeButtonStyle(.prominent).tint(Theme.brand)
                            .disabled(hasDocument ? model.currentStep != nil : !model.canReadIdentityDocument(for: card))
                            .accessibilityHint(L10n.text(documentAction.hint))
                            .help(L10n.text(documentAction.hint))
                            .accessibilityIdentifier("card.document.open")
                        }
                        Divider().padding(.leading, 54)
                    }
                    actionRow(symbol: saved ? "key.fill" : "key", title: .card_signing_pin,
                              status: saved ? .card_signing_pin_saved : .card_signing_pin_empty) {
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
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.card))

                VStack(spacing: 0) {
                    cardDisclosure(.ui_signing_certificate, symbol: "checkmark.seal") {
                        certificateDetails(certificate)
                            .labeledContentStyle(CertificateRow())
                    }
                    .accessibilityIdentifier("card.certificate.details")
                    Divider().padding(.leading, 54)
                    cardDisclosure(.ui_card_problems, symbol: "questionmark.circle") {
                        cardProblems.font(.callout)
                    }
                    .accessibilityIdentifier("card.troubleshooting")
                }
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: Theme.Radius.card))

                if canForget {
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
            .padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private func actionRow(symbol: String, title: L10n.Key, status: L10n.Key,
                           @ViewBuilder action: () -> some View) -> some View {
        HStack(spacing: 14) {
            cardSymbol(symbol)
            VStack(alignment: .leading, spacing: 4) {
                Text(L10n.text(title)).fontWeight(.semibold)
                Text(L10n.text(status)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(title == .card_signing_pin ? "card.pin.status" : "card.document.status")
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
                .padding(.leading, 50).padding(.bottom, 16).padding(.trailing, 12)
        }
    }
    #else
    private func pinSection(for cert: SigningService.CertificateSummary) -> some View {
        let saved = model.hasStoredPIN(certID: cert.sha1Hex)
        let known = saved || model.knownSigningCertificates.contains { $0.sha1Hex == cert.sha1Hex }
        return Section {
            Label(L10n.text(saved ? .ui_pin_is_saved : .ui_pin_is_not_saved), systemImage: saved ? "key.fill" : "key")
                .accessibilityIdentifier("card.pin.status")
            if saved {
                Button(role: .destructive) { removal = .pin(cert.sha1Hex) } label: {
                    Label(L10n.text(.card_pin_remove), systemImage: "key.slash")
                }
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("card.pin.remove")
            }
            if known {
                Button(role: .destructive) { removal = .card(cert.sha1Hex) } label: {
                    Label(L10n.text(.card_forget), systemImage: "trash")
                }
                .disabled(!model.canChangeSigningMethod)
                .accessibilityIdentifier("card.pin.delete")
            }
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

    private var cardSize: CardSelector.Size {
        #if os(macOS)
        // The complete reader face exposes the same photo and details action as Sign.
        return .large
        #else
        return verticalSizeClass == .compact ? .compact : .phone
        #endif
    }
}

#if os(iOS)
struct MobileCertificateFields: View {
    let cert: SigningService.CertificateSummary
    var reader: String? = nil
    @State private var copiedKey: L10n.Key?

    var body: some View {
        certificateRow(.ui_holder, cert.holder)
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
    let card: CardSlot
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var pin = ""
    @State private var confirmation = ""
    @State private var saveFailed = false
    @State private var closing = false
    @FocusState private var focus: Field?

    private enum Field { case pin, confirmation }

    private var available: Bool {
        model.selectedCard == card && model.canSaveSigningPIN(for: card)
    }

    private var validPIN: Bool {
        (4...8).contains(pin.utf8.count) && pin.utf8.allSatisfy { (48...57).contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Label(L10n.text(.card_pin_save), systemImage: "key")
                    .font(.title2.weight(.semibold))
                if let holder = card.certificate?.holder {
                    Text(L10n.text(.ui_for_value, holder)).foregroundStyle(.secondary)
                }
            }
            Text(L10n.text(.card_pin_save_hint)).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 10) {
                GridRow {
                    Text(L10n.text(.ui_pin)).accessibilityHidden(true)
                    SecureField("", text: $pin)
                        .focused($focus, equals: .pin)
                        .accessibilityLabel(L10n.text(.ui_pin))
                        .accessibilityHint(L10n.text(.card_pin_format))
                        .accessibilityIdentifier("card.pin.input")
                        .onSubmit { if validPIN { focus = .confirmation } }
                        .onChange(of: pin) { _, value in
                            confirmation = ""
                            if !value.isEmpty { saveFailed = false }
                        }
                }
                GridRow {
                    Text(L10n.text(.card_pin_confirm)).accessibilityHidden(true)
                    SecureField("", text: $confirmation)
                        .focused($focus, equals: .confirmation)
                        .accessibilityLabel(L10n.text(.card_pin_confirm))
                        .accessibilityIdentifier("card.pin.confirm")
                        .onSubmit { save() }
                }
            }
            .textFieldStyle(.roundedBorder).controlSize(.large)
            Group {
                if saveFailed {
                    Label(L10n.text(.card_pin_save_failed), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.danger)
                } else if validPIN && !confirmation.isEmpty && confirmation != pin &&
                            (confirmation.count >= pin.count || focus != .confirmation) {
                    Label(L10n.text(.card_pin_mismatch), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Theme.danger)
                } else {
                    Text(L10n.text(.card_pin_format)).foregroundStyle(.secondary)
                }
            }.font(.callout).fixedSize(horizontal: false, vertical: true)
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
        .onAppear { focus = .pin }
        .onChange(of: available, initial: true) { _, ready in if !ready { close() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.sessionDidResignActiveNotification)) { _ in close() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.screensDidSleepNotification)) { _ in close() }
        .onReceive(DistributedNotificationCenter.default().publisher(for: .init("com.apple.screenIsLocked"))) { _ in close() }
        .onDisappear { clear() }
    }

    private func save() {
        guard available else { return close() }
        guard validPIN, pin == confirmation else { return }
        do {
            try model.saveSigningPIN(pin, for: card)
            close()
        } catch {
            clear()
            saveFailed = true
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
