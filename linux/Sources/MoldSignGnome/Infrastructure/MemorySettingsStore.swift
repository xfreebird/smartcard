/// Isolates interactive demo preferences from the real app.
final class MemorySettingsStore: SettingsStoring {
    private var settings: AppSettings
    init(_ source: AppSettings) {
        settings = source
        settings.bridgeEnabled = false
        settings.agentApprovalEnabled = false
        settings.launchAtLogin = false
        settings.runInBackground = false
        settings.showOnCardInsertion = false
        settings.showWindowAtLaunch = true
        settings.onboardingCompleted = true
        // The preview starts from the standard stamp and writes no log of the real app.
        settings.signatureReason = "standard"
        settings.stampPicture = "coat-of-arms"
        settings.stampShowsAppName = true
        settings.diagnosticLogEnabled = false
    }
    func load() -> AppSettings { settings }
    func save(_ settings: AppSettings) { self.settings = settings }
}
