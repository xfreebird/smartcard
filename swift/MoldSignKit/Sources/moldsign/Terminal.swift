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

    // Only a foreground process with an attached controlling terminal may ask
    // for bridge approval. A pipe, environment variable or website is never input.
    static var interactive: Bool {
        isatty(STDIN_FILENO) == 1 && tcgetpgrp(STDIN_FILENO) == getpgrp()
    }

    static func authorize(_ request: BridgeRequest) -> BridgeDecision {
        guard interactive, !request.pinIncluded, request.operation == .signData,
              let origin = request.origin, !origin.isEmpty, origin.utf8.count <= 256,
              let size = request.contentBytes, let hash = request.contentSHA256 else { return .deny }

        let name = request.documentName ?? "unnamed data"
        let format = request.format ?? "unknown"
        let card = request.certificateSHA1 ?? "first available card"
        let prompt = """

        Browser signature request
        Claimed origin    "\(field(origin))"
        Document          "\(field(name))" (\(size) bytes)
        Data SHA-256      \(field(hash))
        Requested format  "\(field(format))"
        Certificate       \(field(card))
        Check the document hash before signing. Type SIGN to approve once or press Enter to deny (input hidden):
        """
        guard hidden(prompt + " ") == "SIGN", interactive,
              let pin = hidden("PIN QSCD (hidden, Enter cancels): "), !pin.isEmpty else { return .deny }
        return .allow(pin: pin, certificateSHA1: request.certificateSHA1)
    }

    private static func hidden(_ prompt: String) -> String? {
        guard let bytes = getpass(prompt) else { return nil }
        defer { memset(bytes, 0, strlen(bytes)) }
        return String(cString: bytes)
    }
}
