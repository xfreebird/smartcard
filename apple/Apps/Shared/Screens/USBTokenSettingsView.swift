import SwiftUI

/// USB token settings. Saved credentials remain manageable
/// without a connected token, and never join the eID/NFC identity choices.
struct USBTokenSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tokenActions = SavedTokenActions()

    var body: some View {
        Form {
            Section(L10n.text(.token_support_section)) {
                NativeTokenSupportSettings()
            }
            if model.savedTokenRows.isEmpty {
                Section(L10n.text(.token_saved_pins_title)) {
                    HStack(spacing: 12) {
                        TokenDeviceArtwork()
                        Text(L10n.text(.token_saved_pins_empty))
                            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("settings.tokens.saved.empty")
                }
            } else {
                SavedTokenPINSections(title: .token_saved_pins_title, actions: tokenActions)
            }
            Section(L10n.text(.token_device_options)) {
                NewPINWithPUKStub().buttonStyle(.borderless)
                    .foregroundStyle(.secondary).opacity(0.7).multilineTextAlignment(.leading)
                NavigationLink {
                    TokenPINHelpView(showsManagementLink: false)
                } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(L10n.text(.token_pin_change_help_title))
                            Text(L10n.text(.token_pin_change_help_settings_detail))
                                .font(.caption).foregroundStyle(Color.secondary)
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
        .modifier(SavedTokenActionSheets(actions: tokenActions))
    }
}
