import SwiftUI

struct MobileSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var showingAuthentication = false
    @State private var scanAfterDismissal = false
    @State private var presentedSetting: MobileSettingsDestination?
    @State private var showsDeviceReport = false
    @AppStorage("appLanguage", store: AppPreferencesStore.defaults) private var language = "system"
    @AppStorage("browserStampsEnabled", store: AppPreferencesStore.defaults) private var browserStamps = false
    @AppStorage("appTheme", store: AppPreferencesStore.defaults) private var theme = "system"
    private var languageChoice: Binding<String> {
        Binding(get: { language }, set: { value in
            if value == "system" { AppPreferencesStore.defaults.removeObject(forKey: "AppleLanguages") }
            language = value
        })
    }
    private var showsBrowserAuthentication: Bool {
        #if DEBUG
        // Explicit, hardware-free visual fixture; it never makes NFC available to a signer.
        if model.isScreenshotCapture,
           ProcessInfo.processInfo.environment["MSIGN_DEMO_SCENARIO"] == "browser-authentication" { return true }
        #endif
        return model.nfcAvailable && !model.demoMode
    }
    var body: some View {
            Form {
                DemoModeSettings()
                Section {
                    NavigationLink { SavedCardPINsView() } label: {
                        Label(L10n.text(.card_saved_identities_title), systemImage: "person.text.rectangle")
                    }.accessibilityIdentifier("card.savedPINs")
                    #if DEBUG && targetEnvironment(simulator)
                    if model.identitySample != nil && !model.demoMode {
                        setting(.identity, title: .identity_title, icon: "person.crop.rectangle.stack", id: "settings.identity")
                    }
                    #endif
                }
                Section(L10n.text(.settings_signing)) {
                    setting(.cards, title: .settings_card_reader, icon: "creditcard", id: "settings.card")
                    if !model.demoMode {
                        setting(.computer, title: .computer_title, icon: "laptopcomputer.and.iphone", id: "settings.computer")
                    }
                    setting(.help, title: .nfc_how_it_works, icon: "questionmark.circle", id: "settings.help")
                }
                SignatureReasonSettings()
                ExperimentalTokenSettings()
                DiagnosticsSettings(showsReport: $showsDeviceReport)
                Section(L10n.text(.ui_appearance_and_language)) {
                    Picker(L10n.text(.ui_language), selection: languageChoice) {
                        Text(L10n.text(.ui_system)).tag("system")
                        Text(verbatim: "Română").tag("ro")
                        Text(verbatim: "English").tag("en")
                        Text(verbatim: "Русский").tag("ru")
                    }
                    Picker(L10n.text(.ui_theme), selection: $theme) {
                        Text(L10n.text(.ui_system)).tag("system")
                        Text(L10n.text(.ui_light)).tag("light")
                        Text(L10n.text(.ui_dark)).tag("dark")
                    }
                }
                Section(L10n.text(.ui_browser)) {
                    if showsBrowserAuthentication {
                        Button { showingAuthentication = true } label: {
                            HStack {
                                Text(L10n.text(.browser_authentication_short)).foregroundStyle(Color.primary)
                                Spacer()
                                Text(L10n.text(model.browserNFC.enabled ? .browser_nfc_method : .browser_reader_short))
                                    .fontWeight(.semibold)
                                    .foregroundStyle(Theme.brand)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(Theme.brandSoft, in: Capsule())
                                    .fixedSize()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("settings.browserAuthentication")
                        .disabled(!model.canChangeSigningMethod)
                    }
                    Toggle(L10n.text(.stamp_browser), isOn: $browserStamps)
                    Text(L10n.text(.stamp_batch_hint)).font(.caption)
                }
                Section(L10n.text(.ui_documents)) { DocumentDiscoverySettings() }
                Section { setting(.about, title: .about_app_title, icon: "info.circle", id: "settings.about") }
            }
            .navigationTitle(L10n.text(.ui_settings))
            .accessibilityIdentifier("settings.screen")
            .sheet(isPresented: $showingAuthentication, onDismiss: {
                if scanAfterDismissal {
                    scanAfterDismissal = false
                    Task { await model.browserNFC.identify(); model.rememberBrowserCard() }
                }
            }) {
                BrowserAuthenticationOptions {
                    scanAfterDismissal = true
                    showingAuthentication = false
                }.appPreferences()
            }
            .sheet(item: $presentedSetting) { MobileSettingsSheet(destination: $0) }
            .deviceReportSheet(isPresented: $showsDeviceReport)
            #if DEBUG && targetEnvironment(simulator)
            .onAppear {
                if model.identitySample != nil && !model.demoMode { presentedSetting = .identity }
            }
            #endif
    }

    private func setting(_ destination: MobileSettingsDestination, title: L10n.Key, icon: String, id: String) -> some View {
        Button { presentedSetting = destination } label: {
            Label { Text(L10n.text(title)).foregroundStyle(.primary) }
                icon: { Image(systemName: icon).foregroundStyle(Theme.brand) }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.accessibilityIdentifier(id)
    }
}

enum MobileSettingsDestination: String, Identifiable {
    case identity, cards, details, pins, computer, help, about
    var id: String { rawValue }
}

/// A focused task returns to its caller without adding a new Settings navigation level.
struct MobileSettingsSheet: View {
    let destination: MobileSettingsDestination
    var identitySource: MobileIdentitySource = .settings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch destination {
                case .identity: MobileIdentityView(source: identitySource)
                case .cards: CardScreen()
                case .details: CardScreen(detailsOnly: true)
                case .pins: SavedCardPINsView()
                case .computer: ComputerSigningScreen()
                case .help: SigningHelpPage()
                case .about: AboutContent()
                }
            }
            .toolbar {
                if destination != .identity {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(L10n.text(.ui_done)) { dismiss() }
                            .accessibilityIdentifier("settings.sheet.done")
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .appPreferences()
    }
}
