import SwiftUI
import MoldSignKit

/// Details and the custom image have independent consent and deletion controls.
struct RomanianImagesSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let item: SignItem?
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
    private var images: RomanianCEIImages? { model.romanianImages }
    @State private var initial: PDFStampPlacement?
    @State private var failed = false
    /// The card, asked through a reader, keeps these for the contactless channel: it is not asked again here.
    @State private var contactlessOnly = false

    var body: some View {
        Group {
            if let initial, let item, let images {
                PDFStampEditor(url: item.url, initial: initial, holder: images.holder, save: { placement in
                    guard model.cardCountry == .romania, model.canChangeSigningMethod,
                          let index = model.signItems.firstIndex(where: { $0.id == item.id }) else { return }
                    model.signItems[index].stamp = placement
                }, country: .romania)
            } else {
                NavigationStack {
                    Form {
                        if let images {
                            Section {
                                Text(images.holder).font(.headline)
                                if let document = images.document, let portrait = IDCardFace.thumbnail(document.portrait) {
                                    Image(decorative: portrait, scale: 1).resizable().scaledToFit()
                                        .frame(maxWidth: .infinity, maxHeight: 172)
                                        .accessibilityLabel(L10n.text(.ro_portrait))
                                    copyAction(.details, images)
                                } else if images.document != nil {
                                    Text(L10n.text(.identity_photo_unavailable))
                                }
                            }
                            Section(L10n.text(.ro_handwriting)) {
                                if let bytes = images.handwriting, let image = IDCardFace.thumbnail(bytes) {
                                    Image(decorative: image, scale: 1).resizable().scaledToFit()
                                        .frame(maxWidth: .infinity, maxHeight: 100)
                                        .accessibilityLabel(L10n.text(.ro_handwriting))
                                    copyAction(.signature, images)
                                    if let item {
                                        Button(L10n.text(.ro_use_handwriting)) {
                                            do { initial = try images.signaturePlacement() }
                                            catch { failed = true }
                                        }.accessibilityIdentifier("roImages.place")
                                        Text(item.url.lastPathComponent).foregroundStyle(.secondary)
                                    }
                                } else if images.document != nil { Text(L10n.text(.ro_no_handwriting)) }
                            }
                            Text(L10n.text(.ro_private)).font(.footnote).foregroundStyle(.secondary)
                            if model.canReadRomanianImages && (images.document == nil || images.handwriting == nil) {
                                Button(L10n.text(.ro_read_images)) {
                                    model.lockRomanianImages()
                                    can = model.accessNumbers.number(for: images.certificate.der) ?? ""
                                }
                            }
                            Button(L10n.text(.ro_lock)) { model.lockRomanianImages(); dismiss() }
                        } else if reading || unlocking {
                            ProgressView(L10n.text(.ui_reading_the_card))
                        } else {
                            if let card = model.romanianCard, model.hasRomanianCopy(.details, card.der) || model.hasRomanianCopy(.signature, card.der) {
                                Section(card.holder) {
                                    if model.hasRomanianCopy(.signature, card.der) {
                                        Label(L10n.text(.ro_custom), systemImage: "signature")
                                    }
                                    Button {
                                        selected = card.der
                                        unlocking = true
                                        failed = false
                                    } label: { Label(L10n.text(.ro_unlock), systemImage: "lock.open") }
                                    if model.hasRomanianCopy(.details, card.der) { deleteAction(.details, card.der) }
                                    if model.hasRomanianCopy(.signature, card.der) { deleteAction(.signature, card.der) }
                                }
                            }
                            if !contactlessOnly {
                                Text(L10n.text(.ro_images_hint)).foregroundStyle(.secondary)
                                #if os(iOS)
                                RomanianCANEntry(can: $can, scannedNumber: registering ? scannedNumber : nil)
                                #else
                                Section {
                                    TextField(L10n.text(.ro_can), text: $can)
                                    Text(L10n.text(.ro_can_hint)).foregroundStyle(.secondary)
                                }
                                #endif
                                Button(L10n.text(.ro_read_images)) { reading = true; failed = false }
                                    .disabled(!RomanianCEIProfile.acceptsCAN(can) || !(registering ? model.canRegisterCEI : model.canReadRomanianImages))
                                    .accessibilityIdentifier("roImages.read")
                            } else {
                                // The number was not refused: the card does not answer for these in a reader.
                                Label(L10n.text(.ro_images_nfc_only), systemImage: "wave.3.right")
                                    .foregroundStyle(.secondary)
                                    .accessibilityIdentifier("roImages.nfcOnly")
                            }
                        }
                        if failed { Text(L10n.text(.ro_saved_error)).foregroundStyle(.red) }
                    }
                    #if os(macOS)
                    .formStyle(.grouped)
                    #endif
                    .navigationTitle(L10n.text(.ro_images_title))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(L10n.text(images == nil ? .ui_cancel : .ro_done)) { dismiss() } }
                    }
                }
                #if os(macOS)
                .frame(width: 480, height: 650)
                #endif
            }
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
        .onDisappear { can = ""; initial = nil }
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

    @ViewBuilder private func copyAction(_ part: RomanianCEIImages.Part, _ images: RomanianCEIImages) -> some View {
        if model.hasRomanianCopy(part, images.certificate.der) {
            Label(L10n.text(part == .signature ? .ro_ink_saved : .ro_photo_saved), systemImage: "checkmark.circle")
                .foregroundStyle(.secondary)
            deleteAction(part, images.certificate.der)
        } else {
            Button {
                do { try model.saveRomanianCopy(part); failed = false }
                catch { failed = true }
            } label: {
                Label(L10n.text(part == .signature ? .ro_save_ink : .ro_save_photo),
                      systemImage: part == .signature ? "signature" : "lock")
            }
            .accessibilityIdentifier("roImages.save." + part.rawValue)
        }
    }

    private func deleteAction(_ part: RomanianCEIImages.Part, _ der: Data) -> some View {
        Button(L10n.text(part == .signature ? .ro_delete_ink : .ro_delete_photo), role: .destructive) {
            selected = der
            removing = part
        }
    }
}
