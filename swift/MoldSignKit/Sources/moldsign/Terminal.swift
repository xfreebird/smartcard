import Foundation
#if canImport(Glibc)
import Glibc
#else
import Darwin
#endif
import MoldSignKit

/// Only the CLI may supply line breaks and terminal instructions. Work with scalars so
/// a control followed by a combining mark cannot hide inside a grapheme cluster.
enum Terminal {
    static func field(_ value: String) -> String {
        var result = ""
        for (index, scalar) in value.unicodeScalars.enumerated() {
            guard index < 256 else { result += "…"; break }
            switch scalar.properties.generalCategory {
            case .control, .format, .lineSeparator, .paragraphSeparator:
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            default:
                if scalar == "\\" || scalar == "\"" { result += "\\" }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    static func summary(_ report: Validator.Report, index: Int) -> String {
        var display = report
        // Only a short identifier may precede the verdict. In particular a supplied
        // name must not be able to insert its own ": VALID" before the real status.
        if report.name.isEmpty || report.name.utf8.count > 64 || !report.name.unicodeScalars.allSatisfy({
            $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == ".")
        }) {
            display.name = "Signature\(index)"
        }
        display.signer = field(report.signer)
        display.level = field(report.level)
        display.signingTime = field(report.signingTime)
        display.timestampTime = report.timestampTime.map(field)
        display.details = report.details.map(field)
        return display.summary
    }

    /// The browser command's existing macOS fallback. Never echo a PIN on the terminal.
    static func browserPIN() -> String? {
        #if os(macOS)
        let script = #"display dialog "Enter PIN QSCD for signing:" default answer "" with hidden answer buttons {"Cancel", "OK"} default button "OK" with title "MoldSign Mac""#
        let dialog = Process()
        dialog.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        dialog.arguments = ["-e", script, "-e", "text returned of result"]
        let result = Pipe()
        dialog.standardOutput = result
        dialog.standardError = FileHandle.nullDevice
        do { try dialog.run() } catch { return nil }
        let data = result.fileHandleForReading.readDataToEndOfFile()
        dialog.waitUntilExit()
        guard dialog.terminationStatus == 0 else { return nil }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        guard isatty(STDIN_FILENO) == 1, tcgetpgrp(STDIN_FILENO) == getpgrp(),
              let bytes = getpass("PIN QSCD required for signing: ") else { return nil }
        defer { memset(bytes, 0, strlen(bytes)) }
        return String(cString: bytes)
        #else
        return nil
        #endif
    }
}
