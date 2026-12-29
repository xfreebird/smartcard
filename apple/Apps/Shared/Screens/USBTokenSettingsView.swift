import SwiftUI

/// USB token settings. Saved credentials remain manageable
/// without a connected token, and never join the eID/NFC identity choices.
struct USBTokenSettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            Section(L10n.text(.token_support_section)) {
                NativeTokenSupportSettings()
            }
            Section(L10n.text(.token_saved_pins_title)) {
                if model.savedTokenEntries.isEmpty {
                    Text(L10n.text(.token_saved_pins_empty))
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.tokens.saved.empty")
                } else {
                    SavedTokenPINRows()
                }
            }
            Section(L10n.text(.token_device_options)) {
                Button {} label: {
                    Label(L10n.text(.token_pin_change_not_implemented), systemImage: "rectangle.and.pencil.and.ellipsis")
                }
                .disabled(true)
                .accessibilityIdentifier("settings.tokens.changePIN.unavailable")
                NavigationLink {
                    TokenPINHelpView(showsManagementLink: false)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.text(.token_pin_change_help_title))
                            Text(L10n.text(.token_pin_change_help_settings_detail))
                                .font(.caption).foregroundStyle(Color.primary)
                        }
                    } icon: { Image(systemName: "questionmark.circle") }
                }
                .accessibilityIdentifier("settings.tokens.pinHelp")
            }
            #if os(macOS)
            Section {
                SafeNetMPassSettings()
            }
            Section(L10n.text(.token_installed_clients_section)) {
                ExperimentalTokenSettings()
            }
            #endif
        }
        .formStyle(.grouped)
        .navigationTitle(L10n.text(.token_native_title))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .accessibilityIdentifier("settings.tokens.page")
    }
}
