import SwiftUI

extension CardRecord {
    var isStandaloneCopy: Bool { documentAccounts == [id] }

    var summary: L10n.Key {
        if hasPreview { return hasPIN ? .card_pin_and_photo : .card_photo_no_pin }
        return hasPIN ? .card_saved_no_photo : .card_registered
    }

    var reference: String { L10n.text(.card_reference, String(id.suffix(8)).uppercased()) }
}

#if os(iOS)
private struct CardViewer: Identifiable {
    let source: MobileIdentitySource
    let id = UUID()
}

/// The list never reads protected values or changes the selected signing card.
struct SavedCardPINsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var removal: SavedCardRemoval?
    @State private var viewer: CardViewer?

    var body: some View {
        let records = model.registeredCards
        let cards = records.filter { !$0.isStandaloneCopy }
        let copies = records.filter(\.isStandaloneCopy)
        let certificates = model.knownSigningCertificates + model.cards.compactMap(\.certificate)
        List {
            if !cards.isEmpty {
                Section {
                    ForEach(cards) { card in
                        let holder = certificates.first { $0.sha1Hex == card.id }?.holder
                        let ambiguous = holder != nil && certificates.contains {
                            $0.holder == holder && $0.sha1Hex != card.id
                        }
                        NavigationLink {
                            RegisteredMobileCardView(id: card.id)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(holder ?? card.reference).font(.headline)
                                    if ambiguous { Text(card.reference).font(.caption).foregroundStyle(.secondary) }
                                    Text(L10n.text(card.summary)).font(.subheadline).foregroundStyle(.secondary)
                                }.padding(.vertical, 4)
                            } icon: {
                                Image(systemName: "person.text.rectangle").font(.title2).foregroundStyle(Theme.brand)
                            }
                        }
                        .accessibilityIdentifier("savedCard.identity.\(card.id)")
                    }
                }
            } else if copies.isEmpty {
                Label(L10n.text(.card_saved_empty), systemImage: "person.text.rectangle")
                    .foregroundStyle(.secondary)
            }
            if !copies.isEmpty {
                Section {
                    ForEach(copies) { copy in
                        unlinkedCopy(copy.id)
                            .swipeActions(allowsFullSwipe: false) {
                                Button(role: .destructive) { removal = .preview(copy.id) } label: {
                                    Label(L10n.text(.ui_delete), systemImage: "trash")
                                }.accessibilityIdentifier("savedPreview.delete.\(copy.id)")
                            }
                    }
                } header: {
                    Text(L10n.text(.card_earlier)).textCase(nil).font(.subheadline.weight(.semibold))
                } footer: { Text(L10n.text(.card_unlinked_copy_hint)) }
            }
            if !model.demoMode {
                Section {
                    Button(action: readCard) {
                        Label(L10n.text(.identity_read), systemImage: "wave.3.right")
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
        .navigationTitle(L10n.text(.card_saved_identities_title))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            if !model.demoMode {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(action: readCard) { Label(L10n.text(.identity_read), systemImage: "plus") }
                        .accessibilityIdentifier("savedCard.add")
                        .disabled(!model.canChangeSigningMethod)
                }
            }
        }
        .tint(Theme.brand)
        .disabled(!model.canChangeSigningMethod)
        .modifier(SavedCardRemovalAlert(removal: $removal))
        .sheet(item: $viewer) { MobileSettingsSheet(destination: .identity, identitySource: $0.source) }
    }

    private func readCard() { viewer = CardViewer(source: .read(expected: nil)) }

    private func unlinkedCopy(_ account: String) -> some View {
        // A List gives a Label a dedicated icon column. Keep the icon outside
        // the two actions so the title always receives the remaining width.
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            Image(systemName: "lock").foregroundStyle(.secondary).accessibilityHidden(true)
            layout {
                Button { viewer = CardViewer(source: .saved(account)) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L10n.text(.card_saved_copy)).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(String(account.suffix(6)).uppercased()).font(.caption).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("savedPreview.open.\(account)")
                Button { viewer = CardViewer(source: .read(expected: account)) } label: {
                    Text(L10n.text(.card_link)).font(.subheadline.weight(.medium))
                        .multilineTextAlignment(.trailing).frame(minHeight: 44)
                }
                .buttonStyle(.borderless).accessibilityIdentifier("savedPreview.link.\(account)")
            }
        }
    }
}

private struct RegisteredMobileCardView: View {
    let id: String
    @Environment(AppModel.self) private var model
    @Environment(MobileIdentityPreview.self) private var preview
    @Environment(\.dismiss) private var dismiss
    @State private var removal: SavedCardRemoval?
    @State private var viewer: CardViewer?

    var body: some View {
        let certificate = (model.knownSigningCertificates + model.cards.compactMap(\.certificate))
            .first { $0.sha1Hex == id }
        List {
            if let card = model.registeredCards.first(where: { $0.id == id }) {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(certificate?.holder ?? L10n.text(.ui_identity_card)).font(.headline)
                            Text(card.reference).font(.subheadline).foregroundStyle(.secondary)
                        }.padding(.vertical, 4)
                    } icon: { Image(systemName: "person.text.rectangle").font(.title2).foregroundStyle(Theme.brand) }
                }
                Section {
                    if !model.demoMode {
                        if card.documentAccounts.isEmpty {
                            Button { viewer = CardViewer(source: .read(expected: id)) } label: {
                                action(.card_photo_details, icon: "person.text.rectangle", value: .identity_read)
                            }.accessibilityIdentifier("savedCard.read.\(id)")
                        }
                        ForEach(card.documentAccounts, id: \.self) { account in
                            let visible = preview.copy?.account == account
                            Button { viewer = CardViewer(source: .saved(account)) } label: {
                                action(.card_photo_details, icon: visible ? "person.text.rectangle" : "lock",
                                       value: visible ? .card_short_view : .card_short_unlock,
                                       suffix: card.documentAccounts.count > 1 ? String(account.suffix(6)).uppercased() : nil)
                            }.accessibilityIdentifier("savedPreview.open.\(account)")
                        }
                    }
                    LabeledContent {
                        Text(L10n.text(card.hasPIN ? .card_pin_saved : .card_pin_not_saved))
                    } label: { Label(L10n.text(.card_signing_pin), systemImage: "key") }
                    if card.hasPIN {
                        Button(role: .destructive) { removal = .pin(id) } label: {
                            Label(L10n.text(.card_pin_remove), systemImage: "key.slash")
                        }
                        .tint(Theme.danger)
                        .accessibilityIdentifier("savedPIN.delete.\(id)")
                    }
                    if let certificate {
                        DisclosureGroup {
                            MobileCertificateFields(cert: certificate)
                        } label: { Label(L10n.text(.ui_signing_certificate), systemImage: "checkmark.seal") }
                        .accessibilityIdentifier("savedCard.certificate.\(id)")
                    }
                }
                Section {
                    Button(role: .destructive) { removal = .card(id) } label: {
                        Label(L10n.text(.card_forget), systemImage: "trash")
                    }
                    .tint(Theme.danger)
                    .accessibilityIdentifier("savedCard.forget.\(id)")
                } footer: { Text(L10n.text(.card_signed_stay_mobile)) }
            }
        }
        .navigationTitle(L10n.text(.ui_identity_card))
        .navigationBarTitleDisplayMode(.inline)
        .tint(Theme.brand)
        .disabled(!model.canChangeSigningMethod)
        .modifier(SavedCardRemovalAlert(removal: $removal, didForget: { dismiss() }))
        .sheet(item: $viewer) { MobileSettingsSheet(destination: .identity, identitySource: $0.source) }
    }

    private func action(_ title: L10n.Key, icon: String, value: L10n.Key, suffix: String? = nil) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading) {
                    Text(L10n.text(title)).foregroundStyle(.primary)
                    if let suffix { Text(suffix).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: { Image(systemName: icon) }
            Spacer()
            Text(L10n.text(value)).multilineTextAlignment(.trailing)
        }.contentShape(Rectangle())
    }
}
#endif

/// Confirm what will be deleted before changing any Keychain items. The account
/// is captured when the user taps, independent of later reader selection.
enum SavedCardRemoval {
    case pin(String), card(String), preview(String)
    #if os(macOS)
    case access(String), allPINs([String])
    #endif

    var prompt: (title: L10n.Key, message: L10n.Key, action: L10n.Key) {
        switch self {
        case .pin: return (.card_remove_pin_question, .card_remove_pin_info, .card_pin_remove)
        case .preview: return (.identity_preview_delete, .mobile_identity_delete, .ui_delete)
        #if os(macOS)
        case .card: return (.card_forget_question, .identity_forget_hint, .card_forget)
        case .access: return (.identity_access_forget, .identity_access_summary, .identity_access_forget)
        case .allPINs: return (.ui_delete_all_pins, .card_remove_all_pins_info, .ui_delete_all_pins)
        #else
        case .card: return (.card_forget_question, .card_forget_hint, .card_forget)
        #endif
        }
    }

    @MainActor func apply(to model: AppModel) -> Bool {
        guard model.canChangeSigningMethod else { return false }
        switch self {
        case let .pin(id): return model.deleteSavedPIN(certID: id)
        case let .card(id): return model.forgetCard(certID: id)
        #if os(macOS)
        case let .preview(id): return model.forgetIdentityPreview(certID: id)
        case let .access(id): return model.forgetIdentityAccess(certID: id)
        case let .allPINs(ids):
            var success = true
            for id in ids where !model.deleteSavedPIN(certID: id) { success = false }
            return success
        #else
        case let .preview(id):
            guard model.registeredCards.contains(where: { $0.id == id && $0.isStandaloneCopy }) else { return false }
            return model.forgetCard(certID: id)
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
