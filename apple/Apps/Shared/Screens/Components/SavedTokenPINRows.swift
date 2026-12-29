import SwiftUI
import MoldSignKit

/// Token metadata stays apart from saved identity cards and their NFC/default choices.
struct SavedTokenPINRows: View {
    @Environment(AppModel.self) private var model
    @State private var removal: SavedCardRemoval?

    var body: some View {
        ForEach(model.savedTokenEntries) { entry in
            let account = entry.id
            if entry.certificate.tokenPIN != nil {
                SavedTokenPINRow(entry: entry, enabled: model.canChangeSigningMethod) {
                    removal = .pin(account)
                }
            }
        }
        .modifier(SavedCardRemovalAlert(removal: $removal))
    }
}

private struct SavedTokenPINRow: View {
    let entry: SavedTokenIdentityStore.Entry
    let enabled: Bool
    let remove: () -> Void

    private var certificate: SigningService.CertificateSummary { entry.certificate }
    private var family: String {
        entry.family == .ePass2003 ? "ePass2003" : entry.family == .cryptoMateClient ? "CryptoMate64" : "SafeNet eToken"
    }
    private var scope: L10n.Key {
        switch entry.family {
        case .ePass2003, .idPrime: .token_pin_scope_native
        case .sacMPass: .token_safenet_mpass_pin_context
        case .safeNetClient, .cryptoMateClient: .token_pin_scope_client
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                TokenDeviceArtwork(family: entry.family)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: family).font(.caption.weight(.semibold))
                    Text(verbatim: certificate.holder).font(.headline).lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 5) {
                if let kind = certificate.tokenPIN {
                    Text(L10n.text(entry.family == .sacMPass ? .token_mpass_sac_pin_label : kind.label))
                        .font(.subheadline).foregroundStyle(Color.primary)
                }
                Text(L10n.text(scope)).font(.caption).foregroundStyle(Color.primary)
                    .fixedSize(horizontal: false, vertical: true)
                let digest = certificate.sha256Hex.uppercased()
                Text(verbatim: "SHA-256 \(digest.prefix(8))…\(digest.suffix(8))")
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                HStack(spacing: 8) {
                    Label(L10n.text(.card_pin_saved), systemImage: "lock.fill")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Theme.brandSoft, in: Capsule())
                    if !entry.verified {
                        Text(L10n.text(.token_pin_not_checked)).font(.caption)
                            .accessibilityHint(L10n.text(.token_pin_unverified))
                    }
                }
                .foregroundStyle(Color.primary)
            }
            .accessibilityElement(children: .combine)
            Button(role: .destructive, action: remove) {
                Label(L10n.text(.card_pin_remove), systemImage: "trash")
                    .font(.callout)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #else
                    .frame(minHeight: 32)
                    #endif
            }
            .buttonStyle(.borderless)
            .disabled(!enabled)
            .accessibilityIdentifier("savedTokenPIN.delete.\(entry.id)")
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("savedTokenPIN.identity.\(entry.id)")
    }
}
