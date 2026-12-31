import SwiftUI

extension CardRecord {
    var summary: L10n.Key {
        if hasPreview { return hasPIN ? .card_pin_and_photo : .card_photo_no_pin }
        return hasPIN ? .card_saved_no_photo : .card_registered
    }

    var reference: String { L10n.text(.card_reference, String(id.suffix(8)).uppercased()) }
}

#if os(iOS)
/// Use the same full-width destructive row in both card detail lists.
struct MobileCardRemovalLabel: View {
    let title: L10n.Key

    var body: some View {
        Text(L10n.text(title))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .center)
            .contentShape(Rectangle())
    }
}

private struct CardViewer: Identifiable {
    let source: MobileIdentitySource
    let id = UUID()
}

/// Keep the accessory at the trailing edge while the holder's details wrap.
private struct SavedCardHeading<Accessory: View>: View {
    let name: String
    let reference: String?
    var summary: String? = nil
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.text.rectangle")
                .font(.title2).foregroundStyle(Theme.brand).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.headline)
                if let reference { Text(reference).font(.caption).foregroundStyle(.secondary) }
                if let summary { Text(summary).font(.subheadline).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            accessory()
                .fixedSize(horizontal: false, vertical: true)
        }.padding(.vertical, 4)
    }
}

private struct DefaultCardBadge: View {
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark").font(.caption2.bold())
            if !typeSize.isAccessibilitySize {
                Text(L10n.text(.signing_default_badge))
            }
        }
        .font(.caption.weight(.semibold))
        .fixedSize()
        .foregroundStyle(Theme.brand)
        .padding(.horizontal, 7).padding(.vertical, 5)
        .background(Theme.brand.opacity(0.10), in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.text(.signing_default_card))
    }
}

/// ID cards only: USB tokens and their saved PINs have a page of their own.
/// Showing the list neither unlocks personal data nor changes the selected card.
struct SavedCardPINsView: View {
    @Environment(AppModel.self) private var model
    @Environment(MobileIdentityPreview.self) private var preview
    @Environment(\.horizontalSizeClass) private var windowSize
    @State private var viewer: CardViewer?

    var body: some View {
        let cards = model.registeredCards
        let certificates = model.knownSigningCertificates + model.cards.filter { !$0.isToken }.compactMap(\.certificate)
        List {
            if !cards.isEmpty {
                Section {
                    ForEach(cards) { card in
                        let holder = certificates.first { $0.sha1Hex == card.id }?.holder ?? preview.holder(for: card)
                        let isDefault = model.defaultSigningCertificate.map {
                            $0.sha1Hex == card.id && (model.demoMode || $0.der == card.certificateDER)
                        } ?? false
                        let ambiguous = holder != nil && (card.certificateDER == nil || certificates.contains {
                            $0.holder == holder && $0.sha1Hex != card.id
                        })
                        NavigationLink {
                            RegisteredMobileCardView(id: card.id)
                        } label: {
                            SavedCardHeading(name: holder ?? card.reference,
                                             reference: ambiguous ? card.reference : nil,
                                             summary: L10n.text(model.demoMode
                                                 ? (card.hasPIN ? .card_pin_and_photo : .card_photo_no_pin)
                                                 : card.summary)) {
                                if isDefault { DefaultCardBadge() }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
                        .accessibilityIdentifier("savedCard.identity.\(card.id)")
                    }
                }
            } else {
                Label(L10n.text(.card_saved_empty), systemImage: "person.text.rectangle")
                    .foregroundStyle(.secondary)
            }
            if !model.demoMode && (windowSize != .regular || cards.isEmpty) {
                Section {
                    Button(action: readCard) {
                        Label(L10n.text(.identity_read), systemImage: model.nfcAvailable ? "wave.3.right" : "creditcard")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 40)
                            .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("savedCard.read")
                } footer: {
                    Text(L10n.text(model.nfcAvailable ? .card_read_method : .guided_reader_wait))
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
            }
        }
        .listStyle(.insetGrouped)
        .onAppear { model.restoreSavedCards() }
        .navigationTitle(L10n.text(.card_saved_identities_title))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !model.demoMode {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: readCard) { Label(L10n.text(.card_add), systemImage: "plus") }
                        .accessibilityIdentifier("savedCard.add")
                        .disabled(!model.canChangeSigningMethod)
                }
            }
        }
        .tint(Theme.brand)
        .disabled(!model.canChangeSigningMethod)
        .sheet(item: $viewer) { MobileSettingsSheet(destination: .identity, identitySource: $0.source) }
    }

    private func readCard() { viewer = CardViewer(source: .read(expected: nil)) }
}

// Use only a previously unlocked copy for the name. Opening Settings must
// never prompt for authentication or put a document field into preferences.
private extension MobileIdentityPreview {
    func holder(for card: CardRecord) -> String? {
        guard let copy = card.documentAccounts.compactMap({ cachedCopy(account: $0) }).first else { return nil }
        let document = copy.document
        return document.fullName ?? "\(document.surname) \(document.givenNames)"
    }
}

struct RegisteredMobileCardView: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(MobileIdentityPreview.self) private var preview
    @Environment(\.dismiss) private var dismiss
    @State private var removal: SavedCardRemoval?
    @State private var viewer: CardViewer?
    @State private var demoSample: MobileDemoCard?
    @State private var pinRequest: MobilePINRequest?
    @State private var changingPINFor: CardSlot?
    @State private var defaultFailed = false

    var body: some View {
        // Unlocking or linking a document can promote it to a certificate-backed
        // card while this page is open. Resolve actions against its current ID.
        let records = model.registeredCards
        let record = records.first { $0.id == id } ?? records.first { $0.documentAccounts.contains(id) }
        List {
            if let card = record {
                let id = card.id
                let certificate = (model.knownSigningCertificates + model.cards.filter { !$0.isToken }.compactMap(\.certificate))
                    .first { $0.sha1Hex == id }
                Section {
                    SavedCardHeading(name: certificate?.holder ?? preview.holder(for: card) ?? L10n.text(.ui_identity_card),
                                     reference: card.reference) {
                        if let certificate, model.demoMode || certificate.der == card.certificateDER,
                           model.knownSigningCertificates.contains(where: { $0.sha1Hex == id && $0.der == certificate.der }) {
                            if model.isDefaultSigningCard(certificate) {
                                DefaultCardBadge()
                                    .accessibilityIdentifier("savedCard.default.\(id)")
                            } else {
                                Button {
                                    defaultFailed = !model.setDefaultSigningCard(certificate)
                                } label: {
                                    Text(L10n.text(.signing_make_default))
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(Theme.brand)
                                        .multilineTextAlignment(.leading)
                                        .frame(minHeight: 44)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("savedCard.makeDefault.\(id)")
                            }
                        }
                    }
                }
                Section {
                    if let sample = MobileDemoCard(certificate, model: model) {
                        Button { demoSample = sample } label: {
                            action(.card_photo_details, icon: "person.text.rectangle", value: .card_short_view)
                        }.accessibilityIdentifier("demo.identity.view")
                    } else if !model.demoMode {
                        if card.documentAccounts.isEmpty {
                            Button { viewer = CardViewer(source: .read(expected: id)) } label: {
                                action(.card_photo_details, icon: "person.text.rectangle", value: .identity_read)
                            }.accessibilityIdentifier("savedCard.read.\(id)")
                        }
                        ForEach(card.documentAccounts, id: \.self) { account in
                            let visible = preview.cachedCopy(account: account) != nil
                            Button { viewer = CardViewer(source: .saved(account)) } label: {
                                action(.card_photo_details, icon: visible ? "person.text.rectangle" : "lock",
                                       value: visible ? .card_short_view : .card_short_unlock,
                                       suffix: card.documentAccounts.count > 1 ? String(account.suffix(6)).uppercased() : nil)
                            }.accessibilityIdentifier("savedPreview.open.\(account)")
                        }
                    }
                    if !card.hasPIN, !model.demoMode, let certificate,
                       model.knownSigningCertificates.contains(where: { $0.der == certificate.der }) {
                        Button { pinRequest = MobilePINRequest(certificate: certificate) } label: {
                            action(.card_saved_pin_on_device, icon: "key", value: .mobile_pin_set)
                        }
                        .disabled(!model.canSaveMobilePIN(for: certificate))
                        .accessibilityIdentifier("savedCard.savePIN.\(id)")
                    } else {
                        LabeledContent {
                            Text(L10n.text(card.hasPIN ? .card_pin_saved : .card_pin_not_saved))
                        } label: { rowTitle(.card_saved_pin_on_device, icon: "key") }
                    }
                    if let slot = model.pinChangeCard, let live = slot.certificate,
                       live.sha1Hex == id, model.demoMode || live.der == card.certificateDER {
                        Button { changingPINFor = slot } label: {
                            Label(L10n.text(.pin_change_title), systemImage: "rectangle.and.pencil.and.ellipsis")
                        }
                        .disabled(!model.canChangeCardPIN(for: slot))
                        .accessibilityIdentifier("savedCard.changePIN.\(id)")
                    }
                    if card.hasPIN {
                        if let certificate, model.demoMode || certificate.der == card.certificateDER {
                            Button { pinRequest = MobilePINRequest(certificate: certificate, replacing: true) } label: {
                                Label(L10n.text(.saved_pin_change), systemImage: "key")
                            }
                            .disabled(!model.canReplaceSavedPIN(for: certificate))
                            .accessibilityIdentifier("savedPIN.change.\(id)")
                        }
                        Button(role: .destructive) { removal = .pin(id) } label: {
                            MobileCardRemovalLabel(title: .card_pin_remove)
                        }
                        .tint(Theme.danger)
                        .accessibilityIdentifier("savedPIN.delete.\(id)")
                    }
                    if let certificate {
                        DisclosureGroup {
                            MobileCertificateFields(cert: certificate)
                        } label: { rowTitle(.ui_signing_certificate, icon: "checkmark.seal") }
                        .accessibilityIdentifier("savedCard.certificate.\(id)")
                    } else if card.documentAccounts == [id], !model.demoMode {
                        Button { viewer = CardViewer(source: .read(expected: id)) } label: {
                            action(.ui_signing_certificate, icon: "checkmark.seal", value: .card_link)
                        }.accessibilityIdentifier("savedPreview.link.\(id)")
                    }
                }
                Section {
                    Button(role: .destructive) { removal = .card(id) } label: {
                        MobileCardRemovalLabel(title: .card_forget)
                    }
                    .tint(Theme.danger)
                    .accessibilityIdentifier("savedCard.forget.\(id)")
                } footer: {
                    Text(L10n.text(.card_signed_stay_mobile))
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                }
            }
        }
        .navigationTitle(L10n.text(.ui_identity_card))
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.brand)
        .disabled(!model.canChangeSigningMethod)
        .alert(L10n.text(.signing_default_failed), isPresented: $defaultFailed) {}
        .modifier(SavedCardRemovalAlert(removal: $removal, didForget: { dismiss() }))
        .sheet(item: $viewer) { MobileSettingsSheet(destination: .identity, identitySource: $0.source) }
        .sheet(item: $demoSample) { MobileDemoCardSheet(sample: $0) }
        .sheet(item: $pinRequest) { MobileSavePINSheet(certificate: $0.certificate, replacing: $0.replacing) }
        .pinChangeDestination($changingPINFor)
    }

    private func rowTitle(_ title: L10n.Key, icon: String, suffix: String? = nil) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(L10n.text(title)).foregroundStyle(Color(uiColor: .label))
                if let suffix { Text(suffix).font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel)) }
            }
            .multilineTextAlignment(.leading)
        } icon: {
            Image(systemName: icon).foregroundStyle(Color(uiColor: .secondaryLabel))
        }
    }

    private func action(_ title: L10n.Key, icon: String, value: L10n.Key, suffix: String? = nil) -> some View {
        HStack {
            rowTitle(title, icon: icon, suffix: suffix)
            Spacer(minLength: 12)
            Text(L10n.text(value)).foregroundStyle(Theme.brand).multilineTextAlignment(.trailing)
        }.contentShape(Rectangle())
    }
}
#endif

/// Confirm what will be deleted before changing any Keychain items. The account
/// is captured when the user taps, independent of later reader selection.
enum SavedCardRemoval {
    case pin(String), card(String)
    #if os(macOS)
    case preview(String), allPINs([String])
    #endif

    var prompt: (title: L10n.Key, message: L10n.Key, action: L10n.Key) {
        switch self {
        case .pin: return (.card_remove_pin_question, .card_remove_pin_info, .card_pin_remove)
        #if os(macOS)
        case .preview: return (.card_delete_details, .card_delete_details_info, .ui_delete)
        case .card: return (.card_forget_question, .identity_forget_hint, .card_forget)
        case .allPINs: return (.ui_delete_all_pins, .card_remove_all_pins_info, .ui_delete_all_pins)
        #else
        case .card: return (.card_forget_question, .card_forget_hint, .card_forget)
        #endif
        }
    }

    @MainActor func apply(to model: AppModel) -> Bool {
        switch self {
        case let .pin(id): return model.deleteSavedPIN(certID: id)
        case let .card(id): return model.forgetCard(certID: id)
        #if os(macOS)
        case let .preview(id): return model.canChangeSigningMethod && model.forgetIdentityPreview(certID: id)
        case let .allPINs(ids): return model.deleteAllSavedPINs(certIDs: ids)
        #endif
        }
    }
}

struct SavedCardRemovalAlert: ViewModifier {
    @Environment(AppModel.self) private var model
    @Binding var removal: SavedCardRemoval?
    var didForget: () -> Void = {}
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .alert(L10n.text(.identity_access_delete_failed), isPresented: $failed) {}
            .alert(L10n.text(removal?.prompt.title ?? .card_forget_question),
                   isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                   presenting: removal) { request in
                Button(L10n.text(request.prompt.action), role: .destructive) {
                    guard request.apply(to: model) else { failed = true; return }
                    if case .card = request { didForget() }
                }
                Button(L10n.text(.ui_cancel), role: .cancel) {}
            } message: { request in Text(L10n.text(request.prompt.message)) }
            .onChange(of: model.demoMode) { _, _ in removal = nil }
    }
}
