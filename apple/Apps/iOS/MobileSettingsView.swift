import SwiftUI
import MoldSignKit

struct MobileSettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var presentedSetting: MobileSettingsDestination?
    @State private var showsDeviceReport = false
    @AppStorage("appLanguage", store: AppPreferencesStore.defaults) private var language = "system"
    @AppStorage("appTheme", store: AppPreferencesStore.defaults) private var theme = "system"
    private var languageChoice: Binding<String> {
        Binding(get: { language }, set: { value in
            if value == "system" { AppPreferencesStore.defaults.removeObject(forKey: "AppleLanguages") }
            language = value
        })
    }

    @ViewBuilder private var defaultMethod: some View {
        if model.nfcAvailable {
            let nfc = model.signingMethod == .nfc
            Menu {
                Picker(L10n.text(.signing_default_method),
                       selection: Binding(get: { model.signingMethod }, set: model.selectSigningMethod)) {
                    Label(L10n.text(.signing_method_nfc), systemImage: "wave.3.right")
                        .tag(AppModel.SigningMethod.nfc)
                        .accessibilityIdentifier("settings.method.nfc")
                    Label(L10n.text(.signing_method_reader), systemImage: "creditcard")
                        .tag(AppModel.SigningMethod.reader)
                        .accessibilityIdentifier("settings.method.reader")
                }.pickerStyle(.inline)
            } label: {
                HStack(spacing: 8) {
                    Label { Text(L10n.text(.signing_default_method)).foregroundStyle(.primary) }
                        icon: { Image(systemName: "signature").foregroundStyle(Theme.brand) }
                    Spacer(minLength: 8)
                    Image(systemName: nfc ? "wave.3.right" : "creditcard")
                        .font(.body.weight(.medium)).foregroundStyle(Theme.brand)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.text(.signing_default_method))
            .accessibilityValue(L10n.text(nfc ? .signing_method_nfc : .signing_method_reader))
            .accessibilityIdentifier("settings.signingMethod")
            .disabled(!model.canChangeSigningMethod)
        } else {
            LabeledContent {
                Image(systemName: "creditcard").foregroundStyle(.secondary)
                    .accessibilityLabel(L10n.text(.signing_method_reader))
            } label: {
                Label(L10n.text(.signing_default_method), systemImage: "signature")
            }
            .accessibilityIdentifier("settings.signingMethod")
        }
    }

    var body: some View {
            Form {
                if !model.isScreenshotCapture { DemoModeSettings() }
                Section {
                    CardCountrySettings()
                    defaultMethod
                    if model.cardCountry == .moldova {
                        NavigationLink { SavedCardPINsView() } label: {
                            Label(L10n.text(.card_saved_identities_title), systemImage: "person.text.rectangle")
                        }.accessibilityIdentifier("card.savedPINs")
                    }
                    NavigationLink { USBTokenSettingsView() } label: { USBTokenSettingsLabel() }
                        .accessibilityIdentifier("settings.tokens")
                    #if DEBUG && targetEnvironment(simulator)
                    if model.identitySample != nil && !model.demoMode {
                        setting(.identity, title: .identity_title, icon: "person.crop.rectangle.stack", id: "settings.identity")
                    }
                    #endif
                    if !model.demoMode && model.cardCountry == .moldova {
                        setting(.computer, title: .computer_title, icon: "laptopcomputer.and.iphone", id: "settings.computer")
                    }
                    if model.cardCountry == .moldova {
                        setting(.help, title: .nfc_how_it_works, icon: "questionmark.circle", id: "settings.help")
                    }
                } header: {
                    Text(L10n.text(.settings_card_reader))
                } footer: {
                    if model.cardCountry == .romania { Text(L10n.text(.ro_signing_scope)) }
                    else if model.nfcAvailable && !model.demoMode { Text(L10n.text(.signing_shared_hint)) }
                }
                if model.cardCountry == .moldova { StampSettings() }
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
                Section(L10n.text(.ui_documents)) { DocumentDiscoverySettings() }
                DiagnosticsSettings(showsReport: $showsDeviceReport)
                Section { setting(.about, title: .about_app_title, icon: "info.circle", id: "settings.about") }
            }
            .navigationTitle(L10n.text(.ui_settings))
            .accessibilityIdentifier("settings.screen")
            .sheet(item: $presentedSetting) { sheet in
                #if DEBUG && targetEnvironment(simulator)
                if sheet == .identity, model.isScreenshotCapture,
                   let sample = MobileDemoCard(model.signingCertificate, model: model) {
                    MobileDemoCardSheet(sample: sample)
                } else {
                    MobileSettingsSheet(destination: sheet)
                }
                #else
                MobileSettingsSheet(destination: sheet)
                #endif
            }
            .deviceReportSheet(isPresented: $showsDeviceReport)
            #if DEBUG && targetEnvironment(simulator)
            .onAppear {
                if model.identitySample != nil && !model.demoMode { presentedSetting = .identity }
                if model.isScreenshotCapture,
                   let raw = ProcessInfo.processInfo.environment["MSIGN_CAPTURE_SHEET"],
                   let sheet = MobileSettingsDestination(rawValue: raw),
                   [.details, .pins, .identity, .cards, .tokens, .help].contains(sheet) {
                    if sheet == .cards || sheet == .details { model.selectSigningMethod(.reader) }
                    presentedSetting = sheet
                }
            }
            #endif
    }

    private func setting(_ destination: MobileSettingsDestination, title: L10n.Key, detail: L10n.Key? = nil,
                         icon: String, id: String) -> some View {
        Button { presentedSetting = destination } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    // A button's tint would otherwise turn hierarchical styles blue.
                    Text(L10n.text(title)).foregroundStyle(Color.primary)
                    if let detail { Text(L10n.text(detail)).font(.caption).foregroundStyle(Color.secondary) }
                }
            }
                icon: { Image(systemName: icon).foregroundStyle(Theme.brand) }
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.accessibilityIdentifier(id)
    }
}

enum MobileSettingsDestination: String, Identifiable {
    case identity, cards, details, pins, tokens, computer, help, about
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
                case .tokens: USBTokenSettingsView()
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
