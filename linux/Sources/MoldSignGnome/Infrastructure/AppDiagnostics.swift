import Foundation
import MoldSignKit

/// The diagnostic log's file in the app, and the app's label on a device report (spec/diagnostics.md).
/// The log is off until the person turns it on in Preferences; the file stays on this computer until they
/// save a copy to send. Nothing here takes text: the log's own API has no free-text field.
final class AppDiagnostics {
    let file: URL
    private let log: DiagnosticLog

    init(file: URL = Store.diagnosticLogURL, log: DiagnosticLog = .shared) {
        self.file = file
        self.log = log
    }

    /// The demo's log: a file of its own, and not the log the core writes to.
    static func demo() -> AppDiagnostics {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("esemnbun-demo-\(getpid())")
        return AppDiagnostics(file: folder.appendingPathComponent("esemnbun-diagnostics.jsonl"), log: DiagnosticLog())
    }

    var isRunning: Bool { log.isEnabled }

    var hasContent: Bool {
        ((try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?.intValue ?? 0) > 0
    }

    /// Continues the file with one `log.start` line. `language` is the app's: "ro", "en" or "ru".
    @discardableResult
    func start(language: String) -> Bool {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        let started = log.start(file: file, app: "eSemnBun", version: Self.version, platform: Self.platform,
                                language: String(language.prefix(2)))
        if started { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        return started
    }

    func stop() { log.stop() }

    /// `ui.error`: the error the person was shown, as its code. Never its description: descriptions carry
    /// paths and names (spec/diagnostics.md §1).
    func recordShown(_ error: Error) { log.record("ui.error", error: error) }

    /// Removes the file. With `restart` the log is still on and starts a new file in that language.
    func delete(restart language: String?) {
        log.delete(file: file)
        if let language { start(language: language) }
    }

    /// A copy for the person to send. Never written over the log itself.
    func save(to destination: URL) -> Bool {
        guard destination.standardizedFileURL != file.standardizedFileURL,
              let data = try? Data(contentsOf: file) else { return false }
        return (try? data.write(to: destination, options: .atomic)) != nil
    }

    // MARK: - Labels

    /// The first line of a device report: `app eSemnBun <version> <platform>`.
    static var appLine: String { "app eSemnBun " + DiagnosticLog.clean(version) + " " + DiagnosticLog.clean(platform) }

    static var version: String { UpdateChecker.currentVersion }

    /// `Linux-<kernel>` like the command line, then the distribution and whether the app runs in Flatpak:
    /// `Linux-6.17.4+fedora-44+flatpak`. A code of the log: letters, digits and `._:+-`, at most 64.
    static var platform: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let sandboxed = ProcessInfo.processInfo.environment["FLATPAK_ID"] != nil
        // Inside Flatpak `/etc/os-release` describes the runtime; the computer's own is under `/run/host`.
        var release: String?
        if sandboxed { release = try? String(contentsOfFile: "/run/host/os-release", encoding: .utf8) }
        if release == nil { release = try? String(contentsOfFile: "/etc/os-release", encoding: .utf8) }
        let kernel = "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)"
        return platform(kernel: kernel, osRelease: release, sandboxed: sandboxed)
    }

    static func platform(kernel: String, osRelease: String?, sandboxed: Bool) -> String {
        var fields: [String: String] = [:]
        for line in (osRelease ?? "").split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            let value = String(line[line.index(after: equals)...])
            fields[String(line[..<equals])] = value.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
        }
        var parts = ["Linux-" + code(kernel, limit: 16)]
        let name = code(fields["ID"] ?? "", limit: 20)
        if !name.isEmpty {
            let version = code(fields["VERSION_ID"] ?? "", limit: 10)
            parts.append(version.isEmpty ? name : name + "-" + version)
        }
        if sandboxed { parts.append("flatpak") }
        return parts.joined(separator: "+")
    }

    /// Keeps the characters a code of the log may hold.
    private static func code(_ text: String, limit: Int) -> String {
        var out = ""
        var count = 0
        for scalar in text.unicodeScalars where count < limit {
            let value = scalar.value
            let letter = (value >= 0x41 && value <= 0x5A) || (value >= 0x61 && value <= 0x7A)
            let digit = value >= 0x30 && value <= 0x39
            guard letter || digit || value == 0x2E || value == 0x5F || value == 0x2D else { continue }
            out.unicodeScalars.append(scalar)
            count += 1
        }
        return out
    }
}
