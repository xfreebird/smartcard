import SwiftUI

/// Issuer guidance only: no PIN fields, provider calls, application launch or deletion.
struct TokenPINHelpView: View {
    var context: TokenPINHelpContext? = nil
    var showsManagementLink = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let context {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(context.certificate.holder).font(.headline)
                        Text(L10n.text(context.role.label)).font(.subheadline)
                        Text(context.certificate.signingFingerprint)
                            .font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    .accessibilityIdentifier("tokenPINHelp.identity")
                }
                Text(L10n.text(.token_pin_change_help_detail))
                if let context {
                    Text(L10n.text(context.detail))
                } else {
                    Text(L10n.text(.token_pin_change_help_epass))
                    Text(L10n.text(.token_pin_change_help_safenet))
                }
                if context?.warnsAboutLinkedPINs != false {
                    Label(L10n.text(.token_pin_change_help_linked), systemImage: "info.circle")
                    .accessibilityIdentifier("tokenPINHelp.linkedWarning")
                }
                Text(L10n.text(.token_pin_change_help_saved))
                    .accessibilityIdentifier("tokenPINHelp.savedWarning")
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .safeAreaInset(edge: .bottom) {
            if showsManagementLink {
                NavigationLink {
                    USBTokenSettingsView()
                } label: {
                    Label(L10n.text(.token_manage_saved_pins), systemImage: "key.horizontal")
                        .frame(maxWidth: .infinity)
                }
                .nativeButtonStyle(.prominent)
                .accessibilityIdentifier("tokenPINHelp.manageSavedPINs")
                .padding(.horizontal, 24).padding(.vertical, 16)
                .background(.regularMaterial)
            }
        }
        .navigationTitle(L10n.text(.token_pin_change_help_title))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("tokenPINHelp.page")
    }
}

struct TokenPINHelpSheet: View {
    let context: TokenPINHelpContext
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TokenPINHelpView(context: context)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text(.ui_done)) { dismiss() }
                            .accessibilityIdentifier("tokenPINHelp.done")
                    }
                }
        }
        #if os(macOS)
        .frame(width: 560, height: 660)
        #endif
    }
}
