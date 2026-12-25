import SwiftUI

/// Native USB profiles and the optional installed SafeNet client have separate opt-ins.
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
    }
}
