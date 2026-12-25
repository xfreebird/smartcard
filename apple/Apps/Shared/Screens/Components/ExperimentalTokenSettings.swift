import SwiftUI

/// Enables USB token recognition and signing for supported ePass2003 profiles.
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
    }
}
