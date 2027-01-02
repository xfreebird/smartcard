import SwiftUI
import MoldSignKit

/// Details and the custom image have independent consent and deletion controls.
struct RomanianImagesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    var automaticUnlock = false
    var registration = false
    var scannedNumber: String? = nil
    private var registering: Bool { registration && model.romanianCard == nil }
    /// Starts as the number this device keeps for the card, when it keeps one.
    @State private var can = ""
    @State private var reading = false
    @State private var unlocking = false
    @State private var removing: RomanianCEIImages.Part?
    @State private var selected: Data?
    private var images: RomanianCEIImages? {
        guard let images = model.romanianImages, images.certificate.der == model.romanianCard?.der else { return nil }
        return images
    }
    @State private var failed = false
    /// The card, asked through a reader, keeps these for the contactless channel: it is not asked again here.
    @State private var contactlessOnly = false

    @State private var scanBusy = false
    @State private var documentError: L10n.Key?

    private var ready: Bool {
        #if os(macOS)
        if model.cardIsOnPhone { return model.canReadRomanianImages }
        #endif
        return !scanBusy && RomanianCEIProfile.acceptsCAN(can) &&
            (registering ? model.canRegisterCEI : model.canReadRomanianImages)
    }

    var body: some View {
        Group {
            #if os(macOS)
            desktop
            #else
            mobile
            #endif
        }
        .privacySensitive()
        .task {
            if can.isEmpty, let card = model.romanianCard, let kept = model.accessNumbers.number(for: card.der) { can = kept }
            guard automaticUnlock, images == nil, let card = model.romanianCard,
                  model.hasRomanianCopy(.details, card.der) || model.hasRomanianCopy(.signature, card.der) else { return }
            selected = card.der
            unlocking = true
        }
        .task(id: reading) {
            guard reading else { return }
            let input = can
            can = ""
            do {
                #if os(macOS)
                if model.cardIsOnPhone {
                    guard let card = model.livePhoneCard, card.certificate.country == .romania else {
                        throw RomanianCEIError.identityMismatch
                    }
                    // Discard an earlier preview before an explicit reread. The phone must approve it anew.
                    if model.phoneSigner.preview.romanian != nil { model.phoneSigner.preview.clear() }
                    try await model.openPhoneDetails(card, from: .phone)
                    guard model.livePhoneCard == card, let images = model.phoneSigner.preview.romanian else {
                        throw RomanianCEIError.identityMismatch
                    }
                    model.revealRomanianImages(images)
                    reading = false
                    return
                }
                #endif
                let result = try await model.readRomanianImages(can: input, registration: registering)
                guard !Task.isCancelled else { return }
                model.revealRomanianImages(result)
            } catch RomanianCEIError.contactlessOnly {
                if !Task.isCancelled { contactlessOnly = true }
            } catch {
                if !Task.isCancelled { failed = true }
            }
            reading = false
        }
        .onChange(of: phase) { _, value in
            if value == .background { dismiss() }
        }
        .task(id: unlocking) {
            guard unlocking, let selected else { return }
            do { try await model.unlockRomanianCopy(selected) }
            catch { if !Task.isCancelled { failed = true } }
            unlocking = false
        }
        .onDisappear { can = "" }
        .confirmationDialog(L10n.text(removing == .signature ? .ro_delete_ink : .ro_delete_photo),
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            if let removing, let selected {
                Button(L10n.text(removing == .signature ? .ro_delete_ink : .ro_delete_photo), role: .destructive) {
                    do { try model.deleteRomanianCopy(removing, der: selected) }
                    catch { failed = true }
                }
            }
        }
    }

    private var readButton: some View {
        Button { reading = true; failed = false } label: {
            #if os(iOS)
            Text(L10n.text(.ro_read_images)).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 32)
            #else
            Text(L10n.text(.ro_read_images))
            #endif
        }
        .buttonStyle(.borderedProminent)
        .disabled(!ready)
        .accessibilityIdentifier("roImages.read")
    }

    private var contactlessMessage: some View {
        Label(L10n.text(.ro_images_nfc_only), systemImage: "wave.3.right")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("roImages.nfcOnly")
    }

    private func savedStatus(_ der: Data) -> L10n.Key? {
        let photo = model.hasRomanianCopy(.details, der)
        let ink = model.hasRomanianCopy(.signature, der)
        if photo && ink { return .ro_both_saved }
        if photo { return .ro_photo_saved }
        return ink ? .ro_ink_saved : nil
    }

    private func unlock(_ der: Data) -> some View {
        Button {
            selected = der
            unlocking = true
            failed = false
        } label: { Label(L10n.text(.ro_unlock), systemImage: "lock.open") }
    }

    private func manage(_ der: Data) -> some View {
        Menu {
            ForEach(RomanianCEIImages.Part.allCases, id: \.self) { part in
                if model.hasRomanianCopy(part, der) {
                    Button(role: .destructive) {
                        selected = der
                        removing = part
                    } label: {
                        Label(L10n.text(part == .signature ? .ro_delete_ink : .ro_delete_photo), systemImage: "trash")
                    }
                }
            }
        } label: {
            Label(L10n.text(.ro_manage), systemImage: "ellipsis.circle")
        }.accessibilityIdentifier("roImages.manage")
    }

    private func save(_ part: RomanianCEIImages.Part) -> some View {
        Button {
            do { try model.saveRomanianCopy(part); failed = false }
            catch { failed = true }
        } label: {
            Label(L10n.text(part == .signature ? .ro_save_ink : .ro_save_photo),
                  systemImage: part == .signature ? "signature" : "person.text.rectangle")
        }.accessibilityIdentifier("roImages.save." + part.rawValue)
    }

    @ViewBuilder private func actions(_ images: RomanianCEIImages) -> some View {
        let der = images.certificate.der
        if images.handwriting != nil && !model.hasRomanianCopy(.signature, der) { save(.signature) }
        if images.document != nil && !model.hasRomanianCopy(.details, der) { save(.details) }
        if savedStatus(der) != nil { manage(der) }
        if model.canReadRomanianImages && (images.document == nil || images.handwriting == nil) {
            Button {
                model.lockRomanianImages()
                can = model.accessNumbers.number(for: der) ?? ""
            } label: { Label(L10n.text(.ro_read_images), systemImage: "creditcard") }
        }
    }

    @ViewBuilder private func signature(_ images: RomanianCEIImages) -> some View {
        if let bytes = images.handwriting, let image = IDCardFace.thumbnail(bytes) {
            Image(decorative: image, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: 210, maxHeight: 74)
                .padding(6).background(.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel(L10n.text(.ro_handwriting))
        } else if images.document != nil {
            Text(L10n.text(.ro_no_handwriting)).foregroundStyle(.secondary)
        }
    }

    #if os(iOS)
    private var mobile: some View {
        NavigationStack {
            Form {
                if let images {
                    mobileDetails(images)
                } else if reading || unlocking {
                    ProgressView(L10n.text(.ui_reading_the_card))
                } else {
                    if let card = model.romanianCard, let status = savedStatus(card.der) {
                        Section {
                            unlock(card.der)
                            manage(card.der)
                        } header: { Text(L10n.text(status)) }
                    }
                    if contactlessOnly {
                        contactlessMessage
                    } else {
                        VStack(spacing: 12) {
                            if let card = model.romanianCard { Text(card.holder).font(.headline) }
                            Text(L10n.text(.ro_images_hint)).foregroundStyle(.secondary)
                        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
                            .listRowBackground(Color.clear)
                        RomanianCANEntry(can: $can, scannedNumber: registering ? scannedNumber : nil)
                        readButton.listRowBackground(Color.clear)
                    }
                }
                if failed { Text(L10n.text(.ro_saved_error)).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L10n.text(.ro_images_title))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.text(images == nil ? .ui_cancel : .ro_done)) { dismiss() }
                }
            }
        }
    }

    @ViewBuilder private func mobileDetails(_ images: RomanianCEIImages) -> some View {
        let der = images.certificate.der
        Section {
            VStack(spacing: 12) {
                if let document = images.document, let portrait = IDCardFace.thumbnail(document.portrait) {
                    Image(decorative: portrait, scale: 1).resizable().scaledToFit()
                        .frame(height: 126).clipShape(RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel(L10n.text(.ro_portrait))
                }
                Text(images.holder).font(.headline).multilineTextAlignment(.center)
                signature(images)
            }.frame(maxWidth: .infinity).padding(.vertical, 6)
            if let document = images.document {
                DisclosureGroup(L10n.text(.identity_details)) {
                    MobileIdentityFields(document: document, copied: .constant(nil))
                }
            }
        } footer: {
            if let status = savedStatus(der) {
                Label(L10n.text(status), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.secondary).symbolRenderingMode(.multicolor)
            }
        }
        Section {
            actions(images)
        } footer: {
            if images.handwriting != nil && !model.hasRomanianCopy(.signature, der) {
                Text(L10n.text(.ro_private))
            }
        }
    }
    #else
    @Environment(\.redactionReasons) private var redaction

    private var desktop: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Label(L10n.text(images == nil ? .identity_title : .identity_details), systemImage: "person.text.rectangle")
                    .font(.title2.weight(.semibold))
                Spacer()
                if let images, let status = savedStatus(images.certificate.der) {
                    Label(L10n.text(status), systemImage: "checkmark.circle.fill")
                        .font(.callout.weight(.medium)).foregroundStyle(Theme.success)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.successSoft, in: Capsule())
                }
            }
            if let images {
                if images.document != nil {
                    MacIdentityValues(certificateExpiry: images.certificate.notAfter, message: $documentError) {
                        self.images?.document
                    }
                } else {
                    Text(images.holder).font(.headline)
                }
                let visible = IdentityDisplayPrivacy.shared.isActive && redaction.isEmpty
                HStack(spacing: 18) {
                    signature(images)
                        .opacity(visible ? 1 : 0).accessibilityHidden(!visible)
                    if images.handwriting != nil {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(L10n.text(.ro_handwriting)).fontWeight(.semibold)
                            if !model.hasRomanianCopy(.signature, images.certificate.der) {
                                Text(L10n.text(.ro_private)).font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                HStack(spacing: 10) { actions(images) }.controlSize(.regular)
            } else if reading || unlocking {
                ProgressView(L10n.text(.ui_reading_the_card)).frame(maxWidth: .infinity, minHeight: 110)
            } else {
                if let card = model.romanianCard, let status = savedStatus(card.der) {
                    HStack {
                        Label(L10n.text(status), systemImage: "lock")
                        Spacer()
                        manage(card.der).fixedSize()
                        unlock(card.der)
                    }
                }
                if contactlessOnly {
                    contactlessMessage
                } else if let card = model.romanianCard, model.canReadRomanianImages || model.demoMode {
                    if model.cardIsOnPhone {
                        Label(L10n.text(.ro_phone_images), systemImage: "iphone").foregroundStyle(.secondary)
                    } else {
                        DesktopCANEntry(can: $can, busy: $scanBusy, card: IdentityCardContent(certificate: card))
                    }
                }
            }
            if let message = failed ? L10n.Key.ro_saved_error : documentError {
                Label(L10n.text(message), systemImage: "exclamationmark.triangle").foregroundStyle(Theme.danger)
            }
            Divider()
            HStack {
                Spacer()
                if images != nil {
                    Button(L10n.text(.ui_done)) { dismiss() }.keyboardShortcut(.defaultAction)
                } else {
                    Button(L10n.text(.ui_cancel)) { dismiss() }.keyboardShortcut(.cancelAction)
                    if !contactlessOnly && !reading && !unlocking && (model.canReadRomanianImages || model.demoMode) {
                        readButton.keyboardShortcut(.defaultAction)
                    }
                }
            }.controlSize(.large)
        }
        .padding(24).frame(width: images == nil ? 582 : 632, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
    #endif
}
