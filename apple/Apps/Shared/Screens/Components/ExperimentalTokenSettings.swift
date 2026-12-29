import SwiftUI

/// Stable native support has its own preference, independent of installed software.
struct NativeTokenSupportSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.nativeTokensEnabled) {
            VStack(alignment: .leading, spacing: 5) {
                Text(L10n.text(.token_native_title))
                Text(L10n.text(.token_native_detail)).font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Color.primary)
        }
        .accessibilityIdentifier("settings.nativeTokens")
        .disabled(!model.canChangeSigningMethod)
    }
}

#if os(macOS)
/// Independent, default-off permission for the compatible installed MPass provider.
struct SafeNetMPassSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Toggle(isOn: $model.safeNetMPassEnabled) {
            Text(L10n.text(.token_safenet_mpass_title))
            Text(L10n.text(.token_safenet_mpass_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("settings.safeNetMPass")
        .disabled(!model.nativeTokensEnabled || !model.canChangeSigningMethod)
        Text(L10n.text(.token_safenet_mpass_compatibility)).font(.caption).foregroundStyle(.secondary)
    }
}
#endif

/// Each installed client requires separate consent in addition to USB token support.
struct ExperimentalTokenSettings: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        #if os(macOS)
        Toggle(isOn: $model.experimentalTokens) {
            Text(L10n.text(.token_experimental_title))
            Text(L10n.text(.token_experimental_detail)).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityIdentifier("settings.experimentalTokens")
        .disabled(!model.canChangeSigningMethod)
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $model.safeNetClientEnabled) {
                Text(L10n.text(.token_safenet_client_title))
                Text(L10n.text(.token_safenet_client_detail)).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("settings.safeNetClient")
            .disabled(!model.experimentalTokens || !model.canChangeSigningMethod)
            Link(destination: URL(string: "https://support.globalsign.com/digital-certificates/manage-safeNet-eToken/safenet-drivers")!) {
                Label(L10n.text(.token_download_safenet), systemImage: "arrow.up.right.square")
            }
            .accessibilityIdentifier("settings.download.safeNet")
        }
        .padding(.leading, 16)
        #endif
        #if os(macOS) && !APP_STORE
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $model.cryptoMateClientEnabled) {
                Text(L10n.text(.token_cryptomate_client_title))
                Text(L10n.text(.token_cryptomate_client_detail)).font(.caption).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("settings.cryptoMateClient")
            .disabled(!model.experimentalTokens || !model.canChangeSigningMethod)
            Link(destination: URL(string: "https://www.acs.com.hk/en/products/273/acos5-64-client-kit/")!) {
                Label(L10n.text(.token_download_cryptomate), systemImage: "arrow.up.right.square")
            }
            .accessibilityIdentifier("settings.download.cryptoMate")
        }
        .padding(.leading, 16)
        #endif
    }
}
