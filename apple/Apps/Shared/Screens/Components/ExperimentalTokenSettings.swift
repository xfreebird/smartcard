import SwiftUI

/// Each installed client requires separate consent in addition to USB token support.
struct ExperimentalTokenSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.experimentalTokens) {
            Text(L10n.text(.token_experimental_title))
            Text(L10n.text(.token_experimental_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("settings.experimentalTokens")
        .disabled(!model.canChangeSigningMethod)
        #if os(macOS)
        Toggle(isOn: $model.safeNetClientEnabled) {
            Text(L10n.text(.token_safenet_client_title))
            Text(L10n.text(.token_safenet_client_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("settings.safeNetClient")
        .disabled(!model.experimentalTokens || !model.canChangeSigningMethod)
        #endif
        #if os(macOS) && !APP_STORE
        Toggle(isOn: $model.cryptoMateClientEnabled) {
            Text(L10n.text(.token_cryptomate_client_title))
            Text(L10n.text(.token_cryptomate_client_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("settings.cryptoMateClient")
        .disabled(!model.experimentalTokens || !model.canChangeSigningMethod)
        #endif
    }
}
