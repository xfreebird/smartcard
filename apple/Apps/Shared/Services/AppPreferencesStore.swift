import Foundation

/// A dedicated Debug domain keeps screenshot and startup probes away from the user's preferences.
enum AppPreferencesStore {
    static let defaults: UserDefaults = {
        #if DEBUG
        // A locally packaged review build must stay isolated when relaunched from Finder.
        if let suite = ProcessInfo.processInfo.environment["MSIGN_DEMO_PREFERENCES_SUITE"]
            ?? (Bundle.main.object(forInfoDictionaryKey: "ReviewPreferencesSuite") as? String),
           suite.hasPrefix("md.esemnbun.qa."), let isolated = UserDefaults(suiteName: suite) {
            return isolated
        }
        #endif
        return .standard
    }()
}
