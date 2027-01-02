import Foundation
#if canImport(Glibc)
import Glibc
#endif
import MoldSignKit

// `esemnbun` (codename moldsign) — macOS and Linux implementation of spec/cli.md (CLI-02, LNX-*).
setbuf(stdout, nil)
// The core's raw traces contain private data, even in debug builds. Only use
// fixed command names and typed service steps for CLI diagnostics.
MSLog.sink = nil
let commands = ["capabilities", "help", "version", "readers", "cert", "card", "pin", "sign", "xades",
                "verify", "server", "sign-hex", "cms-for-hash", "encrypt", "decrypt",
                "encryption-certs", "remove-file", "probe"]

enum CLIOutput {
    case standard, verbose, silent

    static let flags: [String: Self] = [
        "--debug": .verbose, "--verbose": .verbose, "-v": .verbose,
        "--silent": .silent, "--quiet": .silent, "-q": .silent,
    ]

    func start(_ argument: String?, cardFile: Bool = false) {
        guard self == .verbose else { return }
        let command: String
        switch argument {
        case "-h", "--help": command = "help"
        case "--version": command = "version"
        default:
            if let known = commands.first(where: { $0 == argument }) { command = known }
            else if argument?.lowercased().hasSuffix(".pdf") == true { command = "sign" }
            else { command = "unknown" }
        }
        let offline = ["capabilities", "help", "version", "verify", "remove-file", "unknown"].contains(command)
            || (["encrypt", "decrypt"].contains(command) && !cardFile)
        FileHandle.standardError.write(Data("debug: command=\(command) transport=\(offline ? "offline" : "card-reader")\n".utf8))
    }

    func step(_ value: SigningService.Step) {
        if self == .verbose {
            FileHandle.standardError.write(Data("debug: step=\(value.rawValue.lowercased())\n".utf8))
        }
    }

    func finish(_ status: Int32) -> Never {
        if self == .verbose {
            FileHandle.standardError.write(Data("debug: exit=\(status)\n".utf8))
        }
        exit(status)
    }
}

/// Use the validator's own reference interpretation instead of a separate filesystem parser.
/// Supported XML syntax remains defined by the existing vendor-oriented validator.
func verifyDetached(_ xml: Data, directory: URL) -> [Validator.Report] {
    let initial = Validator.validateXAdES(xml, referencedFiles: [:])
    let names = Set(initial.flatMap(\.missingDetachedReferences))
    guard !names.isEmpty else { return initial }
    var files: [String: Data] = [:]
    for name in names { files[name] = try? DetachedDocumentAccess.read(name, beneath: directory) }
    return Validator.validateXAdES(xml, referencedFiles: files)
}

// MARK: - Read-only machine-readable capability discovery

// This gate runs before option parsing, card discovery or PIN/environment access. JSON is
// available for capabilities and offline verification; no other command may use this flag.
let rawArguments = CommandLine.arguments.dropFirst()
let modes = rawArguments.compactMap { CLIOutput.flags[$0] }
let outputMode: CLIOutput = modes.count == 1 ? modes[0] : .standard
let discoveryArguments = rawArguments.filter { CLIOutput.flags[$0] == nil }
let discoveryCommand = discoveryArguments.first { $0 != "--json" }
let json = discoveryArguments.contains("--json")

func jsonResult(_ body: [String: Any], exitCode: Int32) -> Never {
    var envelope = body
    envelope["schemaVersion"] = 1
    do {
        let encoded = try JSONSerialization.data(withJSONObject: envelope, options: [.sortedKeys])
        FileHandle.standardOutput.write(encoded)
        FileHandle.standardOutput.write(Data([10]))
    } catch {
        FileHandle.standardError.write(Data("error: JSON output could not be encoded.\n".utf8))
        outputMode.finish(1)
    }
    outputMode.finish(exitCode)
}
func commandFailure(_ code: String, _ message: String) -> Never {
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    guard json else { outputMode.finish(1) }
    jsonResult(["ok": false, "error": ["code": code, "retryable": false, "message": message]], exitCode: 1)
}

guard modes.count <= 1 else {
    commandFailure("INVALID_ARGUMENT", "Choose only one output mode, --verbose or --silent.")
}
if discoveryCommand == "capabilities" || json { outputMode.start(discoveryCommand) }
if discoveryCommand == "verify", json {
    let words = discoveryArguments.filter { $0 != "--json" }
    guard (2...3).contains(words.count), words.first == "verify",
          words.dropFirst().allSatisfy({ !$0.hasPrefix("-") }),
          discoveryArguments.filter({ $0 == "--json" }).count == 1 else {
        commandFailure("INVALID_ARGUMENT", "Use esemnbun verify --json <file.pdf|signature.xml> [documents_directory].")
    }
    let input = URL(fileURLWithPath: words[1])
    guard ["pdf", "xml"].contains(input.pathExtension.lowercased()) else {
        commandFailure("UNSUPPORTED", "Structured verification accepts PDF and XML files.")
    }
    // The command only reads an explicit regular file; a pipe/device cannot hang automation.
    let data: Data
    do { data = try DetachedDocumentAccess.read(input.lastPathComponent, beneath: input.deletingLastPathComponent()) }
    catch { commandFailure("INPUT_UNREADABLE", "The input document could not be read as a regular file.") }
    let reports: [Validator.Report]
    if input.pathExtension.lowercased() == "pdf" {
        guard words.count == 2 else { commandFailure("INVALID_ARGUMENT", "A documents directory is only used with XML signatures.") }
        reports = Validator.validatePDF(data)
    } else {
        let directory = URL(fileURLWithPath: words.count == 3 ? words[2] : FileManager.default.currentDirectoryPath,
                            isDirectory: true)
        reports = verifyDetached(data, directory: directory)
    }
    let incomplete = reports.contains { !$0.missingDetachedReferences.isEmpty }
    let invalid = reports.contains { !$0.signatureValid || (!$0.contentIntact && $0.missingDetachedReferences.isEmpty) }
    let status = invalid ? "invalid" : incomplete ? "incomplete" : reports.isEmpty ? "no_recognized_signature" :
        reports.allSatisfy(\.trustConfirmed) ? "valid" : "unconfirmed"
    let signatures: [[String: Any]] = reports.enumerated().map { index, report in
        var fields: [String: Any] = [
            "index": index + 1, "kind": report.kind, "level": report.level,
            "contentIntact": report.contentIntact, "signatureValid": report.signatureValid,
            "chainTrusted": report.chainTrusted, "coversPriorRevision": report.coversPriorRevision,
            "missingDocumentCount": report.missingDetachedReferences.count,
        ]
        if report.usesLegacySHA1 { fields["usesLegacySHA1"] = true }
        return fields
    }
    jsonResult(["ok": true, "data": ["status": status, "mode": "offline", "revocationChecked": false,
                                     "signatureCount": reports.count, "signatures": signatures]],
               exitCode: status == "valid" || status == "unconfirmed" ? 0 : 2)
}
if discoveryCommand == "capabilities" || json {
    let words = discoveryArguments.filter { $0 != "--json" }
    guard words == ["capabilities"], discoveryArguments.filter({ $0 == "--json" }).count <= 1 else {
        if let command = discoveryCommand, command != "capabilities", !command.hasPrefix("-") {
            commandFailure("UNSUPPORTED", "JSON output is currently supported only for capabilities and verify.")
        }
        commandFailure("INVALID_ARGUMENT", "Use esemnbun capabilities [--json] [--verbose | --silent].")
    }
    #if os(Linux)
    let platform = "linux"
    #else
    let platform = "macos"
    #endif
    if json {
        jsonResult(["ok": true, "data": [
            "product": "eSemnBun", "interface": "cli", "platform": platform,
            "commands": commands, "signingMethods": ["card-reader"], "structuredOutputCommands": ["capabilities", "verify"],
            "cardDetails": ["requiresPIN": false, "photoExport": true],
            "documentSigning": ["available": true, "formats": ["PAdES-T", "XAdES-BES", "XAdES-T", "XAdES-C"]],
            "verification": ["available": true, "formats": ["PDF", "XAdES"], "requiresCard": false, "json": true],
            "mcpServerAvailable": false, "desktopApprovalBrokerAvailable": false,
        ]], exitCode: 0)
    } else {
        print("eSemnBun CLI capabilities (schema 1, \(platform))")
        print("Commands: \(commands.joined(separator: ", "))")
        print("Structured output: capabilities --json, verify --json")
        print("Document signing: PAdES-T, XAdES-BES, XAdES-T, XAdES-C")
        print("Verification: PDF, XAdES; offline, no card required; text and JSON output")
        print("Card access: PC/SC reader only")
    }
    outputMode.finish(0)
}

// MARK: - Global options

var args = [CommandLine.arguments[0]] + discoveryArguments
var pinFromStdin = false
var readerName: String?

if let i = args.firstIndex(of: "--pin-stdin") {
    args.remove(at: i)
    pinFromStdin = true
}
if let i = args.firstIndex(of: "--reader") {
    guard i + 1 < args.count, !args[i + 1].hasPrefix("-"), !args[i + 1].isEmpty else { usage() }
    readerName = args[i + 1]
    args.removeSubrange(i...(i + 1))
}
/// Diagnostic log (spec/diagnostics.md): what this run did, without PINs, names, documents or file names.
if let i = args.firstIndex(of: "--diagnostic-log") {
    guard i + 1 < args.count, !args[i + 1].hasPrefix("--") else {
        FileHandle.standardError.write(Data("error: --diagnostic-log needs a file\n".utf8))
        outputMode.finish(1)
    }
    let file = URL(fileURLWithPath: args[i + 1])
    args.removeSubrange(i...(i + 1))
    #if os(Linux)
    let platformCode = "Linux"
    #else
    let platformCode = "macOS"
    #endif
    let system = ProcessInfo.processInfo.operatingSystemVersion
    guard DiagnosticLog.shared.start(file: file, app: "esemnbun-cli", version: "-",
                                     platform: "\(platformCode)-\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
                                     language: "-") else {
        FileHandle.standardError.write(Data("error: the diagnostic log cannot be written\n".utf8))
        outputMode.finish(1)
    }
}
/// Additional experimental profiles and installed clients retain their explicit opt-in.
let experimentalTokens = ExperimentalTokens.enabled(arguments: &args, environment: ProcessInfo.processInfo.environment)
SigningService.shared.experimentalTokens = experimentalTokens

// An explicit selector is required even when both an eID and a token are present.
// A native selector, reader and exact certificate are required before token login.
let tokenSelectors: [String: TokenFamily] = [
    "--epass2003": .ePass2003, "--safenet": .idPrime, "--safenet-client": .safeNetJava,
    "--cryptomate-client": .cryptoMate64,
]
var usbToken: USBTokenSelection?
if let i = args.firstIndex(where: { tokenSelectors[$0] != nil }) {
    let selector = args.remove(at: i)
    guard let family = tokenSelectors[selector], !args.contains(where: { tokenSelectors[$0] != nil }) else {
        commandFailure("INVALID_ARGUMENT", "Choose exactly one of --epass2003, --safenet, --safenet-client or --cryptomate-client.")
    }
    let optInCount = rawArguments.filter { $0 == ExperimentalTokens.argument }.count
    let usesClient = family == .safeNetJava || family == .cryptoMate64
    guard optInCount <= 1, !usesClient || (experimentalTokens && optInCount == 1),
          let readerName, !readerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, args.count >= 2 else {
        commandFailure("INVALID_ARGUMENT", usesClient
            ? "Use \(selector) with --experimental-tokens and --reader NAME."
            : "Use \(selector) with --reader NAME.")
    }
    switch args[1] {
    case "cert" where !pinFromStdin: break
    case "pin" where family == .idPrime || family == .ePass2003:
        guard args.count >= 3, ["status", "change"].contains(args[2]), args.contains("--signing-certificate") else {
            commandFailure("INVALID_ARGUMENT", "Use \(selector) with pin status or pin change and --signing-certificate SHA256.")
        }
    case "sign", "xades", "sign-hex", "cms-for-hash":
        guard args.contains("--signing-certificate") else {
            commandFailure("INVALID_ARGUMENT", "USB token signing requires --signing-certificate SHA256.")
        }
        let terminal = isatty(STDIN_FILENO) == 1
        guard pinFromStdin ? !terminal : (terminal && outputMode != .silent) else {
            commandFailure("INVALID_ARGUMENT", "Use redirected --pin-stdin or the hidden token PIN prompt. MSIGN_PIN is ignored.")
        }
    default: commandFailure("INVALID_ARGUMENT", "Use \(selector) with cert (no PIN), sign, xades, sign-hex or cms-for-hash.")
    }
    SigningService.shared.safeNetClientEnabled = family == .safeNetJava
    SigningService.shared.cryptoMateClientEnabled = family == .cryptoMate64
    usbToken = USBTokenSelection(reader: readerName, family: family)
}

// MARK: - Helpers

struct USBTokenSelection {
    let reader: String
    let family: TokenFamily

    /// Never take a token PIN from MSIGN_PIN, which can hold the eID PIN.
    private func prompt(usesSignaturePIN: Bool) throws -> String {
        let label = switch family {
        case .ePass2003: "ePass2003 PIN"
        case .cryptoMate64: "CryptoMate64 user PIN"
        case .safeNetJava: "SafeNet user PIN"
        case .idPrime: usesSignaturePIN ? "SafeNet signature PIN" : "SafeNet user PIN"
        }
        let action = family == .safeNetJava || family == .cryptoMate64 ? "Experimental signing" : "Signing"
        FileHandle.standardError.write(Data("\(action) with \(label). A failed login can cost a PIN attempt.\n".utf8))
        if pinFromStdin {
            guard let line = readLine(strippingNewline: true), !line.isEmpty else { throw NoPINProvided() }
            return line
        }
        guard outputMode != .silent, isatty(STDIN_FILENO) == 1, let raw = getpass("\(label): ") else {
            throw NoPINProvided()
        }
        defer { memset(raw, 0, strlen(raw)) }
        guard raw.pointee != 0 else { throw NoPINProvided() }
        return String(cString: raw)
    }

    func withSignature<T>(_ body: (Data, (Data) throws -> Data) throws -> T) throws -> T {
        guard let signingCertificate else { usage() }
        return try SigningService.shared.withUSBTokenSignature(reader: reader, family: family,
                                                               expectedSHA256: signingCertificate,
                                                               askingPIN: prompt, body)
    }
}

/// eID PIN order (spec/cli.md): --pin-stdin → MSIGN_PIN → prompt without echo. Never hard-code it (F-03, SEC-06).
func cliPIN() -> String { cliPIN(for: .moldova) }

func cliPIN(for country: CardCountry) -> String {
    if pinFromStdin { return readLine(strippingNewline: true) ?? "" }
    if let pin = ProcessInfo.processInfo.environment["MSIGN_PIN"], !pin.isEmpty { return pin }
    guard outputMode != .silent, let raw = getpass(country == .romania ? "Signing PIN (6-12 characters): " : "PIN QSCD: ") else { return "" }
    defer { memset(raw, 0, strlen(raw)) }
    return String(cString: raw)
}

/// PINs for `pin change` (spec/cli.md): with --pin-stdin the current PIN and the new PIN are the first two
/// lines of stdin; otherwise MSIGN_PIN and MSIGN_NEW_PIN; otherwise prompts without echo, the new PIN twice.
func cliPINChange() -> (current: String, new: String) {
    if pinFromStdin { return (readLine(strippingNewline: true) ?? "", readLine(strippingNewline: true) ?? "") }
    func prompt(_ text: String) -> String {
        guard outputMode != .silent else {
            commandFailure("INVALID_ARGUMENT", "Provide --pin-stdin or both MSIGN_PIN and MSIGN_NEW_PIN in silent mode.")
        }
        guard let raw = getpass(text) else { return "" }
        defer { memset(raw, 0, strlen(raw)) }
        return String(cString: raw)
    }
    let environment = ProcessInfo.processInfo.environment
    let current = environment["MSIGN_PIN"].flatMap { $0.isEmpty ? nil : $0 } ?? prompt("Current PIN: ")
    if let new = environment["MSIGN_NEW_PIN"], !new.isEmpty { return (current, new) }
    let new = prompt("New PIN (8 digits): ")
    guard prompt("Repeat the new PIN: ") == new else {
        FileHandle.standardError.write(Data("error: the new PIN was not repeated identically; nothing was sent to the card\n".utf8))
        outputMode.finish(1)
    }
    return (current, new)
}

/// Exit codes for `pin change` (spec/cli.md): 3 and 4 only while nothing was changed, 7 once the card
/// accepted the current PIN and the change did not go through whole.
func failPINChange(_ error: PINChangeError) -> Never {
    func name(_ reference: CardPINReference) -> String {
        switch reference {
        case .signature: return "signature"
        case .encryption: return "encryption"
        case .main: return "main"
        }
    }
    var lines = ["error: \(error.localizedDescription)"]
    if !error.changed.isEmpty {
        lines.append("Already changed on the card: \(error.changed.map(name).joined(separator: ", ")) PIN. "
                     + "Run the same change again, with the same current and new PIN, to finish it.")
    }
    if error.mainPINMayHaveChanged {
        lines.append("The PIN for signing may already be the new one. Try the new PIN first.")
    }
    FileHandle.standardError.write(Data((lines.joined(separator: "\n") + "\n").utf8))
    switch error {
    case .newPINFormat, .currentPINLength, .newPINSameAsCurrent: outputMode.finish(1)
    case .wrongPIN: outputMode.finish(3)
    case .blocked(_, let changed) where changed.isEmpty: outputMode.finish(4)
    default: outputMode.finish(7)
    }
}

func openCard() throws -> CosmoXCard {
    let transport = try PCSCTransport(readerName: readerName)
    try ExperimentalTokens.refuseRecognizedToken(on: transport, enabled: experimentalTokens)
    return CosmoXCard(transport: transport)
}

/// SafeNet md940 / ePass2003 user-PIN commands (TOK-18): local reader only, evidence-gated,
/// one dispatch. Token PINs never come from MSIGN_PIN/MSIGN_NEW_PIN, which can hold the eID PIN.
func tokenPINCommand(_ token: USBTokenSelection, action: String) -> Never {
    guard token.family == .idPrime || token.family == .ePass2003, let sha256 = signingCertificate else {
        commandFailure("INVALID_ARGUMENT", "Token PIN commands require --safenet or --epass2003 and --signing-certificate SHA256.")
    }
    let isSafeNet = token.family == .idPrime
    let label = isSafeNet ? "SafeNet" : "ePass2003"
    let service = SigningService.shared
    let certificate: SigningService.CertificateSummary
    do {
        let eligible = try service.usbTokenCertificates(reader: token.reader, family: token.family)
        guard let match = eligible.first(where: { $0.sha256Hex.lowercased() == sha256 && (isSafeNet ? !$0.usesSignaturePIN : true) }) else {
            commandFailure("INVALID_ARGUMENT", "No live \(label) user-PIN certificate matches --signing-certificate.")
        }
        certificate = match
    } catch { fail(error) }
    if action == "status" {
        do {
            if isSafeNet {
                let retries = try service.safeNetUserPINStatus(reader: token.reader, expectedCertificate: certificate.der)
                if retries.meaning == .remaining, let remaining = retries.value {
                    print("SafeNet user PIN: \(remaining) attempts left\(remaining == 0 ? " (blocked)" : "")")
                } else {
                    print("SafeNet user PIN: remaining attempts not disclosed")
                }
            } else {
                let retries = try service.ePassUserPINLimit(reader: token.reader, expectedCertificate: certificate.der)
                if let maximum = retries.maximum {
                    print("ePass2003 user PIN: configured maximum \(maximum); remaining attempts not disclosed")
                } else {
                    print("ePass2003 user PIN: limit not disclosed")
                }
            }
        } catch { fail(error) }
        outputMode.finish(0)
    }
    let capability = isSafeNet ? service.safeNetPINChangeCapability() : service.ePassPINChangeCapability()
    guard capability.isAvailable else {
        commandFailure("UNSUPPORTED", "\(label) PIN change is not enabled on this platform (\(capability.reason)). Use the issuer-approved manager and remove affected saved PINs.")
    }
    if !pinFromStdin {
        guard outputMode != .silent else {
            commandFailure("INVALID_ARGUMENT", "Provide --pin-stdin for token PIN change in silent mode.")
        }
        FileHandle.standardError.write(Data("This changes the user PIN for every certificate using it on this token. Remove affected saved PINs on every device afterwards.\n".utf8))
        guard let answer = readLine(strippingNewline: true)?.lowercased(), answer == "y" else {
            FileHandle.standardError.write(Data("Cancelled. Nothing was sent to the token.\n".utf8))
            outputMode.finish(1)
        }
    }
    let pins = tokenPINChangeInputs(label: label)
    let issue = isSafeNet
        ? service.validateSafeNetPINChange(current: pins.current, new: pins.new, confirmation: pins.confirmation)
        : service.validateEPassPINChange(current: pins.current, new: pins.new, confirmation: pins.confirmation)
    if let issue {
        commandFailure("INVALID_ARGUMENT", "\(label) PIN proposal refused: \(issue.rawValue). Nothing was sent to the token.")
    }
    do {
        let outcome: TokenPINChangeOutcome
        if isSafeNet {
            outcome = try service.changeSafeNetUserPIN(current: pins.current, new: pins.new, confirmation: pins.confirmation,
                                                       reader: token.reader, expectedCertificate: certificate.der,
                                                       insertion: UUID().uuidString, holderConsent: true)
        } else {
            outcome = try service.changeEPassUserPIN(current: pins.current, new: pins.new, confirmation: pins.confirmation,
                                                     reader: token.reader, expectedCertificate: certificate.der,
                                                     insertion: UUID().uuidString, holderConsent: true)
        }
        finishTokenPINChange(outcome)
    } catch let stop as TokenPINChangeStop {
        failTokenPINChangeStop(stop, label: label)
    } catch { fail(error) }
}

/// --pin-stdin: current, new, confirmation as the first three lines. Otherwise hidden prompts.
func tokenPINChangeInputs(label: String) -> (current: String, new: String, confirmation: String) {
    if pinFromStdin {
        return (readLine(strippingNewline: true) ?? "", readLine(strippingNewline: true) ?? "",
                readLine(strippingNewline: true) ?? "")
    }
    func prompt(_ text: String) -> String {
        guard let raw = getpass(text) else { return "" }
        defer { memset(raw, 0, strlen(raw)) }
        return String(cString: raw)
    }
    let current = prompt("Current \(label) user PIN: ")
    let new = prompt("New \(label) user PIN (8-16 digits): ")
    let confirmation = prompt("Repeat the new PIN: ")
    return (current, new, confirmation)
}

func finishTokenPINChange(_ outcome: TokenPINChangeOutcome) -> Never {
    let result = outcome.result
    switch result.kind {
    case .changed, .changedPostcheckUnavailable:
        print("PIN changed.")
        if result.kind == .changedPostcheckUnavailable {
            print("Note: the token did not answer the public post-change status read.")
        }
        if !outcome.affectedAccounts.isEmpty {
            print("Remove saved PINs for this token's user role on every device before signing again.")
        }
        outputMode.finish(0)
    case .wrongCurrent:
        let remaining = result.remaining.map(String.init) ?? "unknown"
        FileHandle.standardError.write(Data("error: wrong current PIN, \(remaining) attempts remaining; nothing was changed\n".utf8))
        outputMode.finish(3)
    case .blocked:
        FileHandle.standardError.write(Data("error: the user PIN is blocked; nothing was changed\n".utf8))
        outputMode.finish(4)
    case .changeOutcomeUnknown, .authenticationUnknown:
        FileHandle.standardError.write(Data("error: the change outcome is unknown; the PIN may have changed. Stop and check the token with the issuer before another attempt. Remove affected saved PINs.\n".utf8))
        outputMode.finish(7)
    case .policyRefusedUnchanged:
        FileHandle.standardError.write(Data("error: the token refused the new PIN policy; nothing was changed\n".utf8))
        outputMode.finish(1)
    case .stoppedBeforeChange, .cancelledBeforeSecret, .notStarted:
        FileHandle.standardError.write(Data("error: the change stopped before the PIN was changed\n".utf8))
        outputMode.finish(1)
    }
}

func failTokenPINChangeStop(_ stop: TokenPINChangeStop, label: String) -> Never {
    switch stop {
    case .input(let issue):
        commandFailure("INVALID_ARGUMENT", "\(label) PIN proposal refused: \(issue.rawValue). Nothing was sent to the token.")
    case .preparation(let issues):
        commandFailure("UNSUPPORTED", "\(label) PIN change evidence gate: \(issues.map(\.rawValue).joined(separator: ", ")). Nothing was sent.")
    case .retryBudgetUnsafe(let remaining):
        FileHandle.standardError.write(Data("error: too few remaining attempts (\(remaining.map(String.init) ?? "unknown")); nothing was sent\n".utf8))
        outputMode.finish(1)
    case .statusUnknown:
        FileHandle.standardError.write(Data("error: the token did not disclose a safe remaining count; nothing was sent\n".utf8))
        outputMode.finish(1)
    case .consentRequired:
        FileHandle.standardError.write(Data("error: holder consent is required; nothing was sent\n".utf8))
        outputMode.finish(1)
    case .cardChanged, .notLocalReader, .unsupportedProfile:
        commandFailure("UNSUPPORTED", "The selected \(label) token, reader or profile does not support this user-PIN change. Nothing was sent.")
    }
}

/// Exit codes from spec/cli.md.
func fail(_ error: Error) -> Never {
    // Avoid interpolating filenames or underlying system/card errors in diagnostics.
    let message: String
    switch error {
    case CardError.signFailed(let reason) where reason.hasPrefix("TSA"):
        message = "Timestamping failed."
    case is TrustServices.NetworkError: message = "Network request failed."
    case is CocoaError, is POSIXError: message = "Could not read or write the file."
    default: message = error.localizedDescription
    }
    FileHandle.standardError.write(Data("error: \(message)\n".utf8))
    switch error {
    case CardError.wrongPIN: outputMode.finish(3)
    case CardError.pinBlocked: outputMode.finish(4)
    case CardError.noReader, CardError.noCard: outputMode.finish(5)
    case is TrustServices.NetworkError: outputMode.finish(6)
    case CardError.signFailed(let message) where message.hasPrefix("TSA"): outputMode.finish(6)
    default: outputMode.finish(1)
    }
}

func usage(_ status: Int32 = 1) -> Never {
    if status != 0 && outputMode != .standard {
        FileHandle.standardError.write(Data("error: invalid arguments. Use esemnbun help for usage.\n".utf8))
        outputMode.finish(status)
    }
    #if os(Linux)
    let serviceUsage = """

      server --unattended [<port> [<https_port>]] [--silent]
                                               sign for authorized clients with systemd credentials
                                               bridge-clients, bridge-pin and bridge-card.der
    """
    #else
    let serviceUsage = ""
    #endif
    print("""
    Usage: esemnbun <command> [options]

    Card reader
      readers                                  list readers and card presence
      cert [--out NEW.der]                     show the signing certificate without a PIN
      pin status                               show attempts left on the PIN and unblocking code
      pin status --safenet|--epass2003 --reader NAME --signing-certificate SHA256
                                               user PIN of a USB token, no PIN sent: SafeNet md940 attempts
                                               left, or the maximum configured on the ePass2003
      pin change                               change the PIN (current PIN, then new 8-digit PIN)
                                               use --pin-stdin with two lines, MSIGN_PIN and
                                               MSIGN_NEW_PIN, or hidden prompts
      pin change --safenet|--epass2003 --reader NAME --signing-certificate SHA256
                                               change that user PIN: 8-16 digits, one attempt.
                                               --pin-stdin: current, new, confirmation (three lines);
                                               otherwise hidden prompts. Never MSIGN_PIN.
      card [--mrz-stdin] [--photo-out NEW_FILE]
      card (--can-prompt | --can-stdin) [--photo-out NEW_FILE] [--handwriting-out NEW_FILE]
                                               Romanian CEI. Provide the six-digit CAN only, never a PIN.
                                               show private chip details without a PIN
                                               prompts are hidden. For --mrz-stdin provide three lines:
                                               document number, birth date and expiry (DD MM YYYY).
                                               Photo export preserves the original chip format.

    Sign and verify
      sign <in.pdf> [<out.pdf>]                PAdES-T signature
           [--reason standard|approved|endorsed|<text>]
           [--stamp <pages|all|last>] [--stamp-at x,y[,width]] [--stamp-emblem coat-of-arms|none|<file>]
           [--stamp-at-page page,x,y[,width]]  repeat for individual pages selected by --stamp
           [--stamp-language ro|en|ru] [--stamp-no-app-name]
                                               pages like 1,3,5-7. Coordinates are fractions of the
                                               page (0 to 1) from its top left. Emblems: SVG, PNG or JPEG.
      xades <XAdES-BES|XAdES-T|XAdES-C> <in> <out.xml> [--enveloping] [--digest SHA-1|SHA-256]
      Add --signing-certificate SHA256 to sign or xades to require the exact certificate shown by cert.
      verify [--json] <file.pdf|sig.xml> [<docs_dir>]   offline validation without a reader

    Files
      encrypt <in> <new-out> [--password-stdin | --certificate <DER> | --card <SHA256>]
      decrypt <in> <new-out> [--password-stdin | --card <SHA256>]
      encryption-certs [--card SHA256 --out NEW.cer] [--card-public-key]
      Add --card-public-key to certificate/card encrypt or decrypt for explicit compatibility.
      remove-file <path> --confirm-removal     best-effort overwrite/removal, not physical erasure

    Utilities
      capabilities [--json]                    supported commands and formats
      server [<port> [<https_port>]]           browser bridge for in-memory documents only
                                               website PIN, MSIGN_PIN or macOS dialog unless --silent
                                               MSIGN_PIN allows automatic signing for approved sites\(serviceUsage)
      sign-hex <digestinfo_hex>                raw card signature
      cms-for-hash <sha256_hex>                detached CMS for a content digest
      probe [--out <file>]                     read-only device report without a PIN
      version                                  show build information

    Options: --reader <name>  --pin-stdin      PIN: MSIGN_PIN or hidden prompt
             --verbose, --debug, -v            show command, progress and exit status on stderr
             --silent, --quiet, -q             no prompts or progress, keep results and errors
                                               redirect private input with --pin-stdin, --password-stdin
                                               or --mrz-stdin as required, or use MSIGN_PIN for signing
             --diagnostic-log <file>           append a diagnostic report without personal data
             --experimental-tokens             enable additional experimental token profiles
             --epass2003 | --safenet           choose Feitian ePass2003 or SafeNet IDPrime
             --safenet-client                  installed SafeNet client for eToken Java only
             --cryptomate-client               installed ACS client for CryptoMate64 only
                                               Use one selector with --reader NAME. Installed clients also
                                               require --experimental-tokens.
                                               cert lists eligible certificates without a PIN. Select one
                                               with --signing-certificate SHA256 to export when several exist.
                                               The selector is required for sign, xades, sign-hex and cms-for-hash.
                                               Use redirected --pin-stdin or the hidden prompt. MSIGN_PIN is ignored.
                                               sign-hex requires SHA-256 DigestInfo. ePass2003 also accepts SHA-1.
                                               SafeNet and CryptoMate64 require SHA-256 for XAdES. Check the PIN type with cert.
    """)
    outputMode.finish(status)
}

/// A PIN prompt answered with nothing.
struct NoPINProvided: LocalizedError {
    var errorDescription: String? { "no PIN provided" }
}

/// PAdES flow: connect → authenticate → PIN → sign, through the signing service the apps use. The card
/// authenticates once (this command used to authenticate, ask for the PIN and authenticate again) and the
/// PIN is asked only once the card has answered and the document was prepared.
func signPDF(_ inputPath: String, _ outputPath: String, options: PDFSigningOptions = .init(),
             document: Data? = nil, certificate: String? = nil) -> Never {
    guard !FileManager.default.fileExists(atPath: outputPath) else { fail(FileProtectionError.outputExists) }
    guard let pdfData = document ?? FileManager.default.contents(atPath: inputPath) else {
        FileHandle.standardError.write(Data("error: input PDF not found\n".utf8))
        outputMode.finish(1)
    }
    if outputMode == .standard {
        print("Input:  \(inputPath)")
        print("Output: \(outputPath)")
        print("PDF size: \(pdfData.count) bytes")
    }
    do {
        let askingPIN: () throws -> String = {
            let pin = cliPIN()
            guard !pin.isEmpty else { throw NoPINProvided() }
            return pin
        }
        func signWithReader() throws -> Data {
            if let usbToken {
                if options.stamp == nil, PDFStampDocument.pageSizes(pdfData) == nil {
                    throw CardError.signFailed("The PDF is protected, damaged or unsupported")
                }
                return try usbToken.withSignature { der, sign in
                    try PAdESSigner().signPDF(pdfData, certDER: der, appearance: options.stamp,
                                              reason: options.reason, signBlock: sign)
                }
            }
            return try SigningService.shared.signPDF(pdfData, askingPIN: askingPIN, reader: readerName,
                                                     appearance: options.stamp, expectedCertificateSHA256: certificate,
                                                     reason: options.reason, progress: progress)
        }
        func progress(_ step: SigningService.Step) {
            outputMode.step(step)
            guard outputMode == .standard else { return }
            switch step {
            case .connecting: print("\nConnecting to card reader...")
            case .authenticating: print("Authenticating...")
            case .verifyingPIN: print("Signing PDF...")
            default: break
            }
        }
        let signedPDF = try signWithReader()
        try ProtectedFileIO.saveNew(signedPDF, to: URL(fileURLWithPath: outputPath))
        print("✅ Signed PDF saved to: \(outputPath)")
        if outputMode == .standard { print("Verify at: https://msign.gov.md/#/") }
    } catch {
        fail(error)
    }
    outputMode.finish(0)
}

// MARK: - Commands

outputMode.start(args.dropFirst().first, cardFile: args.contains("--card"))
guard args.count >= 2 else { usage() }
if outputMode == .silent {
    if (pinFromStdin || args.contains("--mrz-stdin") || args.contains("--can-stdin") || args.contains("--password-stdin")),
       isatty(STDIN_FILENO) == 1 {
        FileHandle.standardError.write(Data("error: redirect standard input in silent mode.\n".utf8))
        outputMode.finish(1)
    }
    let needsPIN = ["sign", "sign-hex", "cms-for-hash", "xades"].contains(args[1])
        || args[1].lowercased().hasSuffix(".pdf") || (args[1] == "decrypt" && args.contains("--card"))
    if needsPIN && usbToken == nil && !pinFromStdin && (ProcessInfo.processInfo.environment["MSIGN_PIN"] ?? "").isEmpty {
        FileHandle.standardError.write(Data("error: provide --pin-stdin or MSIGN_PIN in silent mode.\n".utf8))
        outputMode.finish(1)
    }
}
var signingCertificate: String?
if let i = args.firstIndex(of: "--signing-certificate") {
    let acceptsFingerprint = ["sign", "xades"].contains(args[1])
        || (usbToken != nil && ["cert", "pin", "sign-hex", "cms-for-hash"].contains(args[1]))
    guard acceptsFingerprint, i + 1 < args.count, args[i + 1].utf8.count == 64,
          args[i + 1].allSatisfy({ $0.isASCII && $0.isHexDigit }) else { usage() }
    signingCertificate = args[i + 1].lowercased()
    args.removeSubrange(i...(i + 1))
}

do { if try runFileProtectionCLI(args, reader: readerName, mode: outputMode, pin: cliPIN) { outputMode.finish(0) } } catch { fail(error) }

switch args[1] {
case "readers":
    guard args.count == 2 else { usage() }
    let names = PCSCTransport.readerNames()
    if names.isEmpty {
        FileHandle.standardError.write(Data("error: no card reader found\n".utf8))
        outputMode.finish(5)
    }
    for name in names {
        let state: String
        if let t = try? PCSCTransport(readerName: name) {
            state = ExperimentalTokens.cardState(atr: t.atr, enabled: experimentalTokens)
            t.disconnect()
        } else { state = "no card" }
        print("\(name) — \(state)")
    }
    outputMode.finish(0)

case "probe":
    guard args.count == 2 || (args.count == 4 && args[2] == "--out" && !args[3].hasPrefix("-")) else { usage() }
    // No authentication and no PIN: only the commands `DeviceProbe.allows` knows reach the device.
    do {
        let transport = try PCSCTransport(readerName: readerName)
        defer { transport.disconnect() }
        let report = "app esemnbun-cli\nreader \(DiagnosticLog.readerCode(transport.readerName))\n"
            + DeviceProbe.run(transport: transport)
        if let i = args.firstIndex(of: "--out"), i + 1 < args.count {
            try Data(report.utf8).write(to: URL(fileURLWithPath: args[i + 1]))
            print("Saved: \(args[i + 1])")
        } else {
            print(report, terminator: "")
        }
    } catch {
        fail(error)
    }
    outputMode.finish(0)

case "card":
    do {
        try IdentityCLI.run(arguments: Array(args.dropFirst(2)), reader: readerName, pinFromStdin: pinFromStdin, mode: outputMode)
    } catch { fail(error) }
    outputMode.finish(0)

case "cert":
    guard args.count == 2 || (args.count == 4 && args[2] == "--out" && !args[3].hasPrefix("-")) else { usage() }
    do {
        let destination = args.count == 4 ? args[3] : nil
        let certificates: [SigningService.CertificateSummary]
        if let usbToken {
            if let destination, FileManager.default.fileExists(atPath: destination) { throw FileProtectionError.outputExists }
            let eligible = try SigningService.shared.usbTokenCertificates(reader: usbToken.reader, family: usbToken.family)
            guard !eligible.isEmpty else {
                commandFailure("NO_CERTIFICATE", "The token has no eligible signing certificate.")
            }
            if let signingCertificate {
                certificates = eligible.filter { $0.sha256Hex.lowercased() == signingCertificate }
                guard certificates.count == 1 else {
                    commandFailure("INVALID_ARGUMENT", "The fingerprint must match exactly one USB token certificate.")
                }
            } else {
                certificates = eligible
            }
        } else {
            let identity = try SigningService.shared.readCertificate(reader: readerName)
            guard !identity.isUSBToken else { throw CardError.cardChanged }
            certificates = [identity]
        }
        if destination != nil, certificates.count != 1 {
            commandFailure("INVALID_ARGUMENT", "Multiple certificates found. Use --signing-certificate SHA256 with --out.")
        }
        for (index, s) in certificates.enumerated() {
            if index > 0 { print() }
            if certificates.count > 1 { print("Certificate \(index + 1) of \(certificates.count)") }
            if s.country == .romania { print("Card:     Romanian CEI") }
            print("Holder:   \(s.holder)")
            print("Subject:  \(s.subjectDN)")
            print("Issuer:   \(s.issuer)")
            print("Serial:   \(s.serialDecimal)")
            if let notAfter = s.notAfter { print("Valid to: \(ISO8601DateFormatter().string(from: notAfter))") }
            print("SHA-1:    \(s.sha1Hex)")
            print("SHA-256:  \(s.sha256Hex)")
            if s.isIDPrime || s.isSafeNetClient || s.isCryptoMateClient { print(s.usesSignaturePIN ? "PIN:     Signature PIN" : "PIN:     User PIN") }
        }
        if let destination, let der = certificates.first?.der {
            try ProtectedFileIO.saveNew(der, to: URL(fileURLWithPath: destination))
            print("Saved:    \(destination)")
        }
    } catch {
        fail(error)
    }
    outputMode.finish(0)

case "pin":
    guard args.count == 3, ["status", "change"].contains(args[2]) else { usage() }
    if let readerName, readerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { usage() }
    if let usbToken {
        tokenPINCommand(usbToken, action: args[2])
    }
    if args[2] == "status" {
        do {
            let card = try openCard()
            defer { card.disconnect() }
            try card.authenticate()
            let status = try card.readPINStatus()
            print("PIN: \(status.triesLeft) of \(status.maxTries) attempts left\(status.isBlocked ? " (blocked)" : "")")
            if let left = status.pukTriesLeft, let maximum = status.pukMaxTries {
                print("PUK: \(left) of \(maximum) attempts left")
            }
        } catch {
            fail(error)
        }
        outputMode.finish(0)
    }
    let pins = cliPINChange()
    do {
        // Checked before a reader is opened: a PIN the card cannot take is never sent.
        try CardPINRules.validateChange(current: pins.current, new: pins.new)
        let card = try openCard()
        defer { card.disconnect() }
        try card.authenticate()
        let status = try card.changePIN(current: pins.current, new: pins.new, expectedCertificateDER: nil)
        print("PIN changed.")
        if let status { print("PIN: \(status.triesLeft) of \(status.maxTries) attempts left") }
    } catch let error as PINChangeError {
        failPINChange(error)
    } catch {
        fail(error)
    }
    outputMode.finish(0)

case "sign":
    guard args.count >= 3, !args[2].hasPrefix("--") else { usage() }
    // The reason and the stamp are checked against the document before the card is touched.
    var options = PDFSigningOptions()
    let document: Data
    do {
        document = try Data(contentsOf: URL(fileURLWithPath: args[2]))
        options = try PDFSigningOptions(arguments: &args, document: document) { path in
            let url = URL(fileURLWithPath: path)
            guard try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            let file = try FileHandle(forReadingFrom: url)
            defer { try? file.close() }
            return try file.read(upToCount: 4 * 1024 * 1024 + 1) ?? Data()
        }
    } catch {
        fail(error)
    }
    guard args.count <= 4, !args.dropFirst(3).contains(where: { $0.hasPrefix("--") }) else { usage() }
    let output = args.count >= 4 ? args[3] : SigningService.outputURL(for: URL(fileURLWithPath: args[2])).path
    signPDF(args[2], output, options: options, document: document, certificate: signingCertificate)

// sign-hex <digestinfo_hex> — signs a raw DigestInfo, outputs signature hex
case "sign-hex":
    guard args.count == 3, !args[2].isEmpty, args[2].utf8.count.isMultiple(of: 2),
          args[2].allSatisfy({ $0.isASCII && $0.isHexDigit }) else { usage() }
    let digestInfo = Data(hex: args[2])
    do {
        if let usbToken {
            let digest = PhoneSignerDigestPolicy.algorithm(of: digestInfo)
            guard digest == .sha256 || (usbToken.family == .ePass2003 && digest == .sha1) else {
                commandFailure("INVALID_ARGUMENT", "Use a complete SHA-256 DigestInfo. Only ePass2003 also accepts SHA-1.")
            }
            let signature = try usbToken.withSignature { _, sign in try sign(digestInfo) }
            print(signature.hexString)
            outputMode.finish(0)
        }
        let card = try openCard()
        defer { card.disconnect() }
        try card.authenticate()
        try card.selectMF()
        try card.selectGenericADF()
        let pin = cliPIN()
        guard !pin.isEmpty else { throw NoPINProvided() }
        try card.verifyPIN(pin)
        let sig = try card.sign(digestInfo: digestInfo)
        print(sig.hexString)
    } catch {
        fail(error)
    }
    outputMode.finish(0)

// cms-for-hash <content_sha256_hex> — builds full detached CMS for an externally
// computed PDF content digest, outputs CMS hex (used by the Python PDF template builder)
case "cms-for-hash":
    guard args.count == 3, !args[2].isEmpty, args[2].utf8.count.isMultiple(of: 2),
          args[2].allSatisfy({ $0.isASCII && $0.isHexDigit }) else { usage() }
    let contentDigest = Data(hex: args[2])
    guard contentDigest.count == 32 else {
        FileHandle.standardError.write(Data("error: expected 64-char SHA-256 hex\n".utf8))
        outputMode.finish(1)
    }
    do {
        let signer = PAdESSigner()
        let cms: Data
        if let usbToken {
            cms = try usbToken.withSignature { cert, sign in
                let result = try signer.buildDetachedCMS(contentDigest: contentDigest, certDER: cert, signBlock: sign)
                print("CMS_CERT:\(cert.hexString)")
                return result
            }
        } else {
            let card = try openCard()
            defer { card.disconnect() }
            try card.authenticate()
            try card.selectMF()
            try card.selectGenericADF()
            let pin = cliPIN()
            guard !pin.isEmpty else { throw NoPINProvided() }
            try card.verifyPIN(pin)
            let cert = try card.readCertificate()
            print("CMS_CERT:\(cert.hexString)")
            cms = try signer.buildDetachedCMS(contentDigest: contentDigest, certDER: cert, signBlock: card.sign(digestInfo:))
        }
        print("CMS_HEX:\(cms.hexString)")
    } catch {
        fail(error)
    }
    outputMode.finish(0)

// xades <XAdES-BES|XAdES-T|XAdES-C> <input-file> <output-signature.xml> [--enveloping]
case "xades":
    guard args.count >= 5 else { usage() }
    let format: XAdESSigner.Format
    switch args[2] {
    case "XAdES-BES": format = .bes
    case "XAdES-T": format = .t
    case "XAdES-C": format = .c
    default:
        FileHandle.standardError.write(Data("error: format must be XAdES-BES, XAdES-T or XAdES-C\n".utf8))
        outputMode.finish(1)
    }
    let inPath = args[3]
    let outPath = args[4]
    var flags = Array(args.dropFirst(5))
    var type: XAdESSigner.SigType = .detached
    if let i = flags.firstIndex(of: "--enveloping") { flags.remove(at: i); type = .enveloping }
    guard !inPath.hasPrefix("-"), !outPath.hasPrefix("-"),
          flags.isEmpty || (flags.count == 2 && flags[0] == "--digest" && ["SHA-1", "SHA-256"].contains(flags[1].uppercased()))
          else { usage() }
    let digest = XAdESSigner.DigestAlgorithm(requested: flags.last)
    if let usbToken, usbToken.family != .ePass2003 && digest != .sha256 {
        commandFailure("INVALID_ARGUMENT", "\(usbToken.family.displayName) requires SHA-256.")
    }
    guard !FileManager.default.fileExists(atPath: outPath) else { fail(FileProtectionError.outputExists) }
    guard FileManager.default.fileExists(atPath: inPath) else {
        FileHandle.standardError.write(Data("error: input file not found\n".utf8))
        outputMode.finish(1)
    }
    do {
        let input = URL(fileURLWithPath: inPath)
        if usbToken != nil {
            guard try input.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true,
                  FileManager.default.isReadableFile(atPath: inPath) else { throw CocoaError(.fileReadUnknown) }
        }
        func buildXAdES(_ cert: Data, _ sign: (Data) throws -> Data) throws -> Data {
            outputMode.step(.signing)
            if outputMode == .standard { print("Signing (\(args[2]))...") }
            return try XAdESSigner().sign(files: [input], format: format, type: type, digest: digest,
                                         certDER: cert, chainDER: [ChainCerts.mdQSign],
                                         signBlock: { try sign(digest.digestInfo(of: $0)) },
                                         tsaBlock: { try PAdESSigner.fetchTimestampToken(data: $0) },
                                         ocspDerBlock: { try XAdESSigner.fetchOCSPResponse(issuerDER: $0, certDER: $1) })
        }
        outputMode.step(.connecting)
        if outputMode == .standard { print("Connecting to card reader...") }
        let sig: Data
        if let usbToken {
            sig = try usbToken.withSignature(buildXAdES)
        } else {
            let service = SigningService.shared
            let identity = try service.readCertificate(reader: readerName)
            guard !identity.isUSBToken, signingCertificate == nil || identity.sha256Hex.lowercased() == signingCertificate else {
                throw CardError.cardChanged
            }
            if identity.country == .romania && (format != .bes || !flags.isEmpty) {
                commandFailure("INVALID_ARGUMENT", "CEI requires XAdES-BES with automatic SHA-384. Omit --digest.")
            }
            let pin = cliPIN(for: identity.country)
            guard !pin.isEmpty else { throw NoPINProvided() }
            sig = try service.signXAdES(files: [input], format: format, type: type, digest: digest, pin: pin,
                                        reader: readerName, expectedCertificate: identity, progress: { outputMode.step($0) })
        }
        try ProtectedFileIO.saveNew(sig, to: URL(fileURLWithPath: outPath))
        print("✅ XAdES signature saved to: \(outPath)")
    } catch {
        fail(error)
    }
    outputMode.finish(0)

// verify <file.pdf|sig.xml> [docs_dir] — offline signature validation report
case "verify":
    guard (3...4).contains(args.count), !args.dropFirst(2).contains(where: { $0.hasPrefix("-") }),
          args.count == 3 || !args[2].lowercased().hasSuffix(".pdf") else { usage() }
    let path = args[2]
    guard let data = FileManager.default.contents(atPath: path) else {
        FileHandle.standardError.write(Data("error: file not found\n".utf8))
        outputMode.finish(1)
    }
    var reports: [Validator.Report] = []
    if path.lowercased().hasSuffix(".pdf") {
        reports = Validator.validatePDF(data)
    } else {
        // XAdES detached: resolve file:/ references relative to a docs dir (arg 3 or cwd)
        let docsDir = args.count >= 4 ? args[3] : FileManager.default.currentDirectoryPath
        reports = verifyDetached(data, directory: URL(fileURLWithPath: docsDir, isDirectory: true))
    }
    if reports.isEmpty {
        print("No signatures found.")
        outputMode.finish(2)
    }
    var anyInvalid = false
    for (index, r) in reports.enumerated() {
        print(Terminal.summary(r, index: index + 1))
        if !(r.contentIntact && r.signatureValid) { anyInvalid = true }
    }
    outputMode.finish(anyInvalid ? 2 : 0)

// server [--unattended] [port [https_port]] — MoldSign Server protocol replica on 127.0.0.1
case "server":
    var arguments = args.dropFirst(2)
    let unattended = arguments.first == "--unattended"
    if unattended {
        arguments = arguments.dropFirst()
        #if os(Linux)
        guard !pinFromStdin else {
            commandFailure("INVALID_ARGUMENT", "The unattended bridge uses systemd credentials. Omit --pin-stdin.")
        }
        #else
        commandFailure("UNSUPPORTED", "Unattended bridge service is available only on Linux.")
        #endif
    }
    let ports = arguments.compactMap { UInt16($0) }
    guard arguments.count <= 2, ports.count == arguments.count, !ports.contains(0) else { usage() }
    let server = MoldSignServer(httpPort: ports.first ?? MoldSignServer.defaultHTTPPort,
                                httpsPort: ports.dropFirst().first ?? MoldSignServer.defaultHTTPSPort,
                                allowsFileSystemRoutes: false)
    if unattended {
        #if os(Linux)
        do {
            try BridgeCredentials.configure(server)
        } catch is BridgeCredentials.InvalidContents {
            commandFailure("INVALID_ARGUMENT", "Invalid bridge credential contents. Correct the credentials and restart the service.")
        } catch {
            commandFailure("INVALID_ARGUMENT", "Missing or unsafe bridge credentials. Check the systemd credentials and permissions, then restart the service.")
        }
        #endif
    } else {
        let configuredPIN = ProcessInfo.processInfo.environment["MSIGN_PIN"]
        let silent = outputMode == .silent
        server.authorize = { request in
            guard !request.isUSBToken else { return .deny }
            return .browserCLI(for: request, configuredPIN: configuredPIN, silent: silent, prompt: Terminal.browserPIN)
        }
    }
    if outputMode == .standard {
        print(unattended ? "Starting the unattended bridge for authorized clients."
                         : "Starting the browser bridge. Press Ctrl+C to stop.")
    }
    do {
        try server.run()
    } catch {
        fail(error)
    }

case "-h", "--help", "help":
    usage(0)

case "--version", "version":
    print("esemnbun (MoldSignKit) · crypto: \(BuildInfo.cryptoBackend) · smart cards: \(BuildInfo.smartCardStack)")
    outputMode.finish(0)

default:
    // Legacy form: esemnbun <input.pdf> <output.pdf>
    guard args.count == 3, !args[1].hasPrefix("-"), args[1].lowercased().hasSuffix(".pdf"),
          !args[2].hasPrefix("-") else { usage() }
    signPDF(args[1], args[2])
}
