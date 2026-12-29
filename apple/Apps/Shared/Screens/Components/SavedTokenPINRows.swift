import SwiftUI
import MoldSignKit

/// Token metadata stays apart from saved identity cards and their NFC/default choices.
struct SavedTokenPINRows: View {
    @Environment(AppModel.self) private var model
    @State private var removal: SavedCardRemoval?

    var body: some View {
        ForEach(model.savedTokenEntries) { entry in
            let certificate = entry.certificate
            let account = entry.id
            if let kind = certificate.tokenPIN {
                VStack(alignment: .leading, spacing: 8) {
                    Label(certificate.holder, systemImage: "key.fill").font(.headline)
                    Text(entry.family == .sacMPass ? L10n.text(.token_safenet_mpass_pin_context) :
                         certificate.isEPass2003 ? "ePass2003" : certificate.isCryptoMateClient ? "CryptoMate64" : "SafeNet eToken")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(L10n.text(entry.family == .sacMPass ? .token_mpass_sac_pin_label : kind.label)).font(.subheadline)
                    if !entry.verified {
                        Text(L10n.text(.token_pin_unverified)).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(certificate.signingFingerprint).font(.caption.monospaced()).foregroundStyle(.secondary)
                    Button(L10n.text(.card_pin_remove), role: .destructive) { removal = .pin(account) }
                        .accessibilityIdentifier("savedTokenPIN.delete.\(account)")
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 8)
                .accessibilityIdentifier("savedTokenPIN.identity.\(account)")
            }
        }
        .disabled(!model.canChangeSigningMethod)
        .modifier(SavedCardRemovalAlert(removal: $removal))
    }
}
