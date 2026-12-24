import Foundation
import MoldSignKit

/// The diagnostic log's switch and file in the app (spec/diagnostics.md §1). Off until the person turns it
/// on in Settings; the file stays on the device until they share it.
enum AppDiagnostics {
    static let enabledKey = "diagnosticLogEnabled"

    static var file: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = Bundle.main.bundleIdentifier ?? "md.esemnbun"
        return base.appendingPathComponent(folder).appendingPathComponent("Diagnostics/esemnbun-diagnostics.jsonl")
    }

    /// What the person chose.
    static var isEnabled: Bool { AppPreferencesStore.defaults.bool(forKey: enabledKey) }

    /// What the switch shows: the log was chosen and its file is open. A log that could not be started is off.
    static var isRecording: Bool { isEnabled && DiagnosticLog.shared.isEnabled }

    /// The log was chosen and nothing is written: its file could not be created or opened.
    static var failedToStart: Bool { isEnabled && !DiagnosticLog.shared.isEnabled }

    static var hasContent: Bool {
        ((try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int ?? 0) > 0
    }

    /// Turns the log on or off. False: it was asked on and its file could not be created or opened. The choice
    /// is then not kept, so the switch never says "on" for a log that is not written. Nothing is removed.
    @discardableResult
    static func setEnabled(_ enabled: Bool) -> Bool {
        guard enabled else {
            AppPreferencesStore.defaults.set(false, forKey: enabledKey)
            DiagnosticLog.shared.stop()
            return true
        }
        let started = start()
        AppPreferencesStore.defaults.set(started, forKey: enabledKey)
        return started
    }

    /// At launch: continues the log when it was left on.
    static func startIfWanted() {
        if isEnabled { start() }
    }

    /// Removes the file. A log that is still on starts a new one.
    static func delete() {
        DiagnosticLog.shared.delete(file: file)
        if isEnabled { start() }
    }

    /// The app's label on a device report.
    static var appLine: String { "app eSemnBun " + DiagnosticLog.clean(version) + " " + DiagnosticLog.clean(platform) }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        return (info?["CFBundleShortVersionString"] as? String ?? "0") + "+" + (info?["CFBundleVersion"] as? String ?? "0")
    }

    private static var platform: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        #if os(macOS)
        let name = "macOS"
        #else
        let name = "iOS"
        #endif
        return "\(name)-\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
    }

    @discardableResult
    private static func start() -> Bool {
        let preference = AppPreferencesStore.defaults.string(forKey: "appLanguage") ?? "system"
        let language = preference == "system" ? (Locale.preferredLanguages.first ?? "ro") : preference
        return DiagnosticLog.shared.start(file: file, app: "eSemnBun", version: version, platform: platform,
                                          language: String(language.prefix(2)))
    }
}
