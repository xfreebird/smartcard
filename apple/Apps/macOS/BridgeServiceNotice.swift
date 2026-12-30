import SwiftUI

/// On the Browser page: sites find no card or token while the browser connection is down.
/// The Start button turns on the same setting as Settings › Browser and the menu-bar switch.
struct BridgeServiceNotice: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @State private var vendorListening = false

    static func isNeeded(_ model: AppModel) -> Bool {
        AppDistribution.browserBridge && !model.demoNotices.replacesBrowser && model.bridgeState != .running
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title2).foregroundStyle(Theme.warning).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(L10n.text(.browser_service_off_title)).font(.headline)
                Text(L10n.text(explanation)).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 8)
            action.controlSize(.large).fixedSize()
        }
        .padding(14)
        .background(Theme.warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.warning.opacity(0.35)))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("browser.serviceOff")
        #if !APP_STORE
        .task(id: model.bridgeState == .portBusy) {
            vendorListening = model.bridgeState == .portBusy
                ? await Task.detached { !VendorPortConflict.listeners().isEmpty }.value : false
        }
        #endif
    }

    private var explanation: L10n.Key {
        guard model.bridgeState == .portBusy else { return .browser_service_off_body }
        return vendorListening ? .ui_the_ports_are_in_use_by_moldsign_desktop_suite_java_quit_it_to_use_this_application : .vendor_other_conflict
    }

    @ViewBuilder private var action: some View {
        if model.bridgeState == .portBusy, vendorListening {
            // Closing the vendor suite is confirmed in Settings.
            Button(L10n.text(.bridge_name_how_to_fix)) {
                SettingsSelection.shared.tab = .browser
                WindowPresentation.shared.present(.settings) { openSettings() }
            }
            .accessibilityIdentifier("browser.serviceFix")
        } else if model.bridgeState == .stopped {
            Button(L10n.text(.browser_start), action: start)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("browser.startService")
        } else {
            Button(L10n.text(.vendor_retry), action: start)
                .accessibilityIdentifier("browser.retryService")
        }
    }

    private func start() {
        if model.bridgeEnabled {
            model.stopBridge()
            model.startBridge()
        } else {
            model.bridgeEnabled = true
        }
    }
}
