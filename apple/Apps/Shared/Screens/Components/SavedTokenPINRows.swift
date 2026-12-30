import SwiftUI
import MoldSignKit

/// What the person asked for in the saved-token list. The page owns it: a PIN change deletes the saved PIN, which
/// removes the row, and the open form must stay.
@MainActor @Observable final class SavedTokenActions {
    var removal: SavedCardRemoval?
    var changingPIN: CardSlot?
    var replacing: ReplacedPIN?

    struct ReplacedPIN: Identifiable {
        let id: String
        let certificate: SigningService.CertificateSummary
    }
}

/// Attach to the page, not to a row.
struct SavedTokenActionSheets: ViewModifier {
    @Environment(AppModel.self) private var model
    @Bindable var actions: SavedTokenActions

    func body(content: Content) -> some View {
        content
            .modifier(SavedCardRemovalAlert(removal: $actions.removal))
            #if os(iOS)
            .sheet(item: $actions.changingPIN) { card in
                NavigationStack { ChangePINView(card: card) }.environment(model).appPreferences()
            }
            .sheet(item: $actions.replacing) {
                MobileSavePINSheet(certificate: $0.certificate, replacing: true).environment(model)
            }
            #else
            .sheet(item: $actions.changingPIN) { ChangePINView(card: $0).environment(model).appPreferences() }
            .sheet(item: $actions.replacing) {
                SaveSigningPINSheet(replacing: $0.certificate).environment(model).appPreferences()
            }
            #endif
    }
}

/// One section per saved token: who it belongs to, then its actions as ordinary rows. Token metadata stays apart
/// from saved identity cards and their NFC/default choices.
struct SavedTokenPINSections: View {
    @Environment(AppModel.self) private var model
    let title: L10n.Key
    let actions: SavedTokenActions

    var body: some View {
        let rows = model.savedTokenRows
        ForEach(rows) { row in
            Section {
                SavedTokenIdentityRow(row: row)
                SavedTokenActionRows(row: row, actions: actions)
                SavedTokenDetailsRow(row: row)
            } header: {
                if row.id == rows.first?.id { Text(L10n.text(title)) }
            }
        }
    }
}

private struct SavedTokenIdentityRow: View {
    let row: SavedTokenRow
    private var certificate: SigningService.CertificateSummary { row.certificate }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                TokenDeviceArtwork(family: row.family)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: row.family.productName).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(verbatim: certificate.holder).font(.headline).lineLimit(2)
                    if let kind = certificate.tokenPIN {
                        Text(L10n.text(row.family == .sacMPass ? .token_mpass_sac_pin_label : kind.label)).font(.subheadline)
                    }
                    Text(verbatim: certificate.signingExpiry).font(.caption).foregroundStyle(.secondary)
                }
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 8) {
                badge(.token_pin_saved, icon: "lock.fill", tint: Theme.brand)
                if row.connected { badge(.token_connected, icon: "cable.connector", tint: Theme.success) }
                if !row.verified {
                    Text(L10n.text(.token_pin_not_checked)).font(.caption).foregroundStyle(.secondary)
                        .accessibilityHint(L10n.text(.token_pin_unverified))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("savedTokenPIN.identity.\(row.id)")
    }

    private func badge(_ title: L10n.Key, icon: String, tint: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).accessibilityHidden(true)
            Text(L10n.text(title)).lineLimit(1).fixedSize()
        }
            .font(.caption.weight(.semibold)).foregroundStyle(tint)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(tint.opacity(0.12), in: Capsule())
    }
}

private struct SavedTokenActionRows: View {
    @Environment(AppModel.self) private var model
    let row: SavedTokenRow
    let actions: SavedTokenActions

    private var certificate: SigningService.CertificateSummary { row.certificate }

    /// Why the token's own PIN cannot be changed now.
    private var changeHint: L10n.Key? {
        if certificate.usesSignaturePIN { return .token_signature_pin_fixed }
        if !row.connected { return .token_connect_to_change }
        return model.changesPIN(certificate) ? nil : .token_change_unsupported
    }

    var body: some View {
        if row.family == .ePass2003 || row.family == .idPrime {
            action(.token_change_pin, detail: changeHint ?? .token_change_pin_detail, icon: "rectangle.and.pencil.and.ellipsis",
                   enabled: model.canOpenTokenPINChange(row)) { actions.changingPIN = model.openTokenPINChange(row) }
                .accessibilityIdentifier("savedTokenPIN.change.\(row.id)")
            action(.saved_pin_change, detail: .saved_pin_change_detail, icon: "key",
                   enabled: model.canReplaceSavedPIN(for: certificate)) {
                actions.replacing = .init(id: row.id, certificate: certificate)
            }
            .accessibilityIdentifier("savedTokenPIN.replace.\(row.id)")
        }
        action(.token_delete_saved_pin, icon: "trash", tint: Theme.danger, role: .destructive,
               enabled: model.canChangeSigningMethod) { actions.removal = .pin(row.id) }
            .accessibilityIdentifier("savedTokenPIN.delete.\(row.id)")
    }

    private func action(_ title: L10n.Key, detail: L10n.Key? = nil, icon: String, tint: Color = Theme.brand,
                        role: ButtonRole? = nil, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button(role: role, action: run) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.text(title)).foregroundStyle(tint).opacity(enabled ? 1 : 0.45)
                    if let detail {
                        Text(L10n.text(detail)).font(.caption).foregroundStyle(Color.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            } icon: {
                Image(systemName: icon).foregroundStyle(tint).opacity(enabled ? 1 : 0.45)
            }
            .contentShape(Rectangle())
        }
        #if os(macOS)
        .buttonStyle(.plain)
        #endif
        .disabled(!enabled)
    }
}

private struct SavedTokenDetailsRow: View {
    let row: SavedTokenRow

    private var scope: L10n.Key {
        switch row.family {
        case .ePass2003, .idPrime: .token_pin_scope_native
        case .sacMPass: .token_safenet_mpass_pin_context
        case .safeNetClient, .cryptoMateClient: .token_pin_scope_client
        }
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text(scope))
                if let slot = row.slot { Text(verbatim: slot.reader) }
                Text(verbatim: row.certificate.fullFingerprint).monospaced().textSelection(.enabled)
                    .accessibilityIdentifier("savedTokenPIN.fingerprint.\(row.id)")
            }
            .fixedSize(horizontal: false, vertical: true)
            .font(.caption).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            Label { Text(L10n.text(.token_details_disclosure)).foregroundStyle(Color.primary) }
                icon: { Image(systemName: "info.circle").foregroundStyle(Theme.brand) }
                // On the whole group it would replace the identifiers of the rows inside.
                .accessibilityIdentifier("savedTokenPIN.details.\(row.id)")
        }
        .tint(Color.secondary)
    }
}
