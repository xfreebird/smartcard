import Foundation

struct AppSettings: Codable, Equatable {
    /// MoldSign Server replica on 127.0.0.1:18480 / localhost.cts.md:18443 (LNX-11).
    var mcp = MCPSettings()
    var browserStampsEnabled = false
    var bridgeEnabled = true
    var legacyDesktopClientEnabled = false
    /// Keep running (bridge on) after the window is closed (LNX-12).
    var runInBackground = true
    var showOnCardInsertion = false
    var launchAtLogin = false
    /// A plain start shows the main window. Off: it starts in the background, where the app can run and be
    /// opened again without one (`LaunchWindowPolicy`).
    var showWindowAtLaunch = true
    /// Stable native USB support is independent of optional installed token clients.
    var nativeTokensEnabled = true
    var experimentalTokensEnabled = true
    var nativeTokenDefaultsVersion = 1
    /// Separate opt-ins for each installed desktop token client.
    var safeNetClientEnabled = false
    var cryptoMateClientEnabled = false
    /// The driver-free MPass sign-in with a SafeNet token. On unless switched off. The key is new: the old
    /// `safeNetMPassEnabled` meant the installed client and was stored as false.
    var safeNetMPassEnabled = true
    /// First-run onboarding (docs/10 §4.7): shown until any dismissal completes it.
    var onboardingCompleted = false
    var theme = "system"
    var language = "system"
    var romanianIDEnabled = false
    var cardCountry = "MD"
    var usesRomanianCEI: Bool { romanianIDEnabled && cardCountry == "RO" }
    /// Sign page: the card is on a paired phone, not in a reader (PS-12). Bluetooth is used only while this is on.
    var signWithPhone = false
    /// Browser page: launcher addresses open in the default browser, not in the app's own (LNX-17).
    var browserExternal = false
    /// The last reason, picture and app line chosen for PDF signatures and their stamp (`StampLook`).
    /// `signatureReason` is `PDFSignatureReason.storedValue`; `stampPicture` is "coat-of-arms", "none", "svg" or "raster".
    var signatureReason = "standard"
    var stampPicture = "coat-of-arms"
    var stampShowsAppName = true
    /// Preferences › Diagnostics: the log a person turns on to send to the developer (spec/diagnostics.md §1).
    var diagnosticLogEnabled = false

    private enum CodingKeys: String, CodingKey {
        case romanianIDEnabled, cardCountry
        case safeNetClientEnabled, cryptoMateClientEnabled, nativeTokenDefaultsVersion, nativeTokensEnabled
        case safeNetMPassEnabled = "safeNetNativeMPassEnabled"
        case mcp, browserStampsEnabled, bridgeEnabled, legacyDesktopClientEnabled, runInBackground, showOnCardInsertion, launchAtLogin, showWindowAtLaunch, experimentalTokensEnabled, onboardingCompleted, theme, language, signWithPhone, browserExternal, signatureReason, stampPicture, stampShowsAppName, diagnosticLogEnabled
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        // Legacy spool approval did not grant any folder or network client access.
        mcp = (try? values.decode(MCPSettings.self, forKey: .mcp)) ?? MCPSettings()
        browserStampsEnabled = try values.decodeIfPresent(Bool.self, forKey: .browserStampsEnabled) ?? false
        bridgeEnabled = try values.decodeIfPresent(Bool.self, forKey: .bridgeEnabled) ?? true
        legacyDesktopClientEnabled = try values.decodeIfPresent(Bool.self, forKey: .legacyDesktopClientEnabled) ?? false
        runInBackground = try values.decodeIfPresent(Bool.self, forKey: .runInBackground) ?? true
        showOnCardInsertion = try values.decodeIfPresent(Bool.self, forKey: .showOnCardInsertion) ?? false
        launchAtLogin = try values.decodeIfPresent(Bool.self, forKey: .launchAtLogin) ?? false
        showWindowAtLaunch = try values.decodeIfPresent(Bool.self, forKey: .showWindowAtLaunch) ?? true
        let savedTokens = try values.decodeIfPresent(Bool.self, forKey: .experimentalTokensEnabled)
        nativeTokensEnabled = try values.decodeIfPresent(Bool.self, forKey: .nativeTokensEnabled) ?? savedTokens ?? true
        experimentalTokensEnabled = savedTokens ?? true
        // A missing USB preference must never activate a previously dormant client.
        safeNetClientEnabled = try savedTokens == true && values.decodeIfPresent(Bool.self, forKey: .safeNetClientEnabled) == true
        cryptoMateClientEnabled = try savedTokens == true && values.decodeIfPresent(Bool.self, forKey: .cryptoMateClientEnabled) == true
        safeNetMPassEnabled = try values.decodeIfPresent(Bool.self, forKey: .safeNetMPassEnabled) ?? true
        onboardingCompleted = try values.decodeIfPresent(Bool.self, forKey: .onboardingCompleted) ?? false
        theme = try values.decodeIfPresent(String.self, forKey: .theme) ?? "system"
        language = try values.decodeIfPresent(String.self, forKey: .language) ?? "system"
        romanianIDEnabled = try values.decodeIfPresent(Bool.self, forKey: .romanianIDEnabled) ?? false
        if romanianIDEnabled, try values.decodeIfPresent(String.self, forKey: .cardCountry) == "RO" {
            cardCountry = "RO"
        }
        signWithPhone = try values.decodeIfPresent(Bool.self, forKey: .signWithPhone) ?? false
        browserExternal = try values.decodeIfPresent(Bool.self, forKey: .browserExternal) ?? false
        signatureReason = try values.decodeIfPresent(String.self, forKey: .signatureReason) ?? "standard"
        stampPicture = try values.decodeIfPresent(String.self, forKey: .stampPicture) ?? "coat-of-arms"
        stampShowsAppName = try values.decodeIfPresent(Bool.self, forKey: .stampShowsAppName) ?? true
        diagnosticLogEnabled = try values.decodeIfPresent(Bool.self, forKey: .diagnosticLogEnabled) ?? false
    }
}
