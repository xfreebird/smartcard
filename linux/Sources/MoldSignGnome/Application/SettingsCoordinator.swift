import Foundation

protocol SettingsStoring {
    func load() -> AppSettings
    func save(_ settings: AppSettings)
}

/// Owns preference invariants and persistence; callers only apply their platform side effects.
final class SettingsCoordinator {
    private let store: any SettingsStoring
    private(set) var settings: AppSettings

    init(store: any SettingsStoring) {
        self.store = store
        self.settings = store.load()
    }

    func update(_ change: (inout AppSettings) -> Void) {
        change(&settings)
        store.save(settings)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        update { $0.launchAtLogin = enabled; if enabled { $0.runInBackground = true } }
    }

    func setShowOnCardInsertion(_ enabled: Bool) {
        update { $0.showOnCardInsertion = enabled; if enabled { $0.runInBackground = true } }
    }

    /// A start without the window needs the app to run in the background, like the two choices above.
    func setShowWindowAtLaunch(_ shown: Bool) {
        update { $0.showWindowAtLaunch = shown; if !shown { $0.runInBackground = true } }
    }

    /// First-run onboarding (docs/10 §4.7): any dismissal completes it; the choices apply live in the dialog.
    func completeOnboarding() {
        update { $0.onboardingCompleted = true }
    }
}
