using System.Globalization;
using System.Security.Cryptography;
using MoldSign.Core.Protection;
using System.Text;
using System.Text.Json;
using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>spec/cli.md exit codes.</summary>
internal static class ExitCodes
{
    public const int Success = 0;
    public const int UsageOrUnexpected = 1;
    public const int VerifyInvalid = 2;
    public const int WrongPin = 3;
    public const int PinBlocked = 4;
    public const int NoReaderOrCard = 5;
    public const int Network = 6;
    /// <summary><c>pin change</c>: the card accepted the current PIN and the change did not go through whole.</summary>
    public const int PinChangeIncomplete = 7;

    public static int For(CardException e) => e.Kind switch
    {
        CardErrorKind.WrongPin => WrongPin,
        CardErrorKind.PinBlocked => PinBlocked,
        CardErrorKind.NoReader or CardErrorKind.NoCard => NoReaderOrCard,
        CardErrorKind.Network => Network,
        _ => UsageOrUnexpected,
    };

    /// <summary>3 and 4 only while nothing was changed on the card.</summary>
    public static int For(PinChangeException e) => e.Failure switch
    {
        PinChangeFailure.NewPinFormat or PinChangeFailure.CurrentPinLength or PinChangeFailure.NewPinSameAsCurrent => UsageOrUnexpected,
        PinChangeFailure.WrongPin => WrongPin,
        PinChangeFailure.Blocked when e.Changed.Count == 0 => PinBlocked,
        _ => PinChangeIncomplete,
    };
}

/// <summary>The <c>esemnbun</c> command dispatcher (CLI-03; product name eSemnBun, docs/10 §0.2b).</summary>
internal static class CliApp
{
    public const string Usage = """
        esemnbun: eSemnBun CLI for the Moldovan eID (IDEMIA CosmoX ID-A), Windows

        Usage:
          esemnbun capabilities [--json]                    Supported commands and formats; no card/PIN access
          esemnbun version                                 Build information
          esemnbun encrypt INPUT NEW-OUTPUT [--password-stdin | --certificate DER | --card SHA256]
          esemnbun decrypt INPUT NEW-OUTPUT [--password-stdin | --card SHA256]
          esemnbun encryption-certs [--reader NAME] [--card SHA256 --out NEW.cer] [--card-public-key]
          Add --card-public-key to certificate/card encrypt or decrypt for explicit compatibility.
          esemnbun remove-file PATH --confirm-removal        Best-effort overwrite/removal
          esemnbun readers                                   List PC/SC readers and card presence
          esemnbun cert [--out NEW.der]                      Read the signing certificate (no PIN)
          esemnbun card (--can-stdin | --can-prompt) [--photo-out NEW_FILE] [--handwriting-out NEW_FILE]
          esemnbun card [--mrz-stdin] [--photo-out NEW_FILE] Read private chip details without a PIN
                    Hidden prompts or three lines from stdin: document number, birth and expiry (DD MM YYYY).
                    Photo export preserves the original chip format.
          esemnbun pin status                                Attempts left on the PIN and the unblocking code (no PIN)
          esemnbun pin change                                Change the card's PIN; the new PIN is 8 digits
          esemnbun pin status|change --safenet|--epass2003 --reader NAME --signing-certificate SHA256
                    User PIN of a native USB token. Status sends no PIN; ePass2003 shows only its configured maximum.
                    Change: new PIN of 8-16 digits, one attempt. With --pin-stdin, three lines: current, new, new again.
          esemnbun sign-hex <digestinfo_hex>                 Developer: raw card signature over a DigestInfo
          esemnbun probe [--out <file>]                      Read-only report about the device in the reader; no PIN

        Sign and verify:
          esemnbun sign <in.pdf> [<out.pdf>]                 PAdES-T (default output: <name>-semnat.pdf)
                   [--reason standard|approved|endorsed|<text>]
                   [--stamp <pages|all|last>] [--stamp-at x,y[,width]]
                   [--stamp-emblem coat-of-arms|none|<image>]    PNG, JPEG or simple SVG
                   [--stamp-at-page page,x,y[,width]]        Repeat for individual pages selected by --stamp
                   [--stamp-language ro|en|ru] [--stamp-no-app-name]
                   Use pages like 1,3,5-7 and fractional coordinates from the top left.
          esemnbun xades <XAdES-BES|XAdES-T|XAdES-C> <in> <out.xml> [--enveloping] [--digest SHA-1|SHA-256]
                   Add --signing-certificate SHA256 to sign or xades to require the exact certificate shown by cert.
          esemnbun verify [--json] <file.pdf|sig.xml> [<docs_dir>]    Offline validation report
          esemnbun cms-for-hash <sha256_hex>                 Developer: detached CMS for an external digest
          esemnbun <in.pdf> <out.pdf>                        Legacy form of 'sign'

        Options:
          --reader <name>   Reader name (default: first reader with a card). PIN commands require the exact name.
                            Other commands also accept a substring.
          --verbose, --debug, -v   Show command, progress and exit status on stderr without private data
          --silent, --quiet, -q    No prompts or progress. Keep results and errors.
                            Pipe input with --pin-stdin, --mrz-stdin or --password-stdin as needed.
          --pin-stdin       Read the PIN from the first line of stdin ('pin change': current PIN, then the new PIN)
          --experimental-tokens   Opt in to installed token clients
          --epass2003       Select Feitian ePass2003.
          --safenet         Select a supported SafeNet IDPrime token (SHA-256 only).
          --safenet-client  Use the installed SafeNet Authentication Client for supported eToken
                            devices (SHA-256 only).
          --cryptomate-client  Use the installed ACS client for CryptoMate64 v2 (SHA-256 only).
                            Both clients require explicit --experimental-tokens even for cert.
                            Choose one token flag with --reader NAME (exact).
                            List token certificates with cert.
                            Use --signing-certificate SHA256 to display or export one with --out.
                            For sign, xades, sign-hex or cms-for-hash also pass --signing-certificate SHA256
                            from cert. Use the hidden prompt or pipe --pin-stdin. MSIGN_PIN is ignored.
          --diagnostic-log <file> Append what this run did to a file you can send to the developer
                            (no PIN, name, document or file name is written)

        eID PIN: --pin-stdin, else the MSIGN_PIN variable, else a prompt without echo.
             'pin change' also takes the new PIN from MSIGN_NEW_PIN, or asks for it twice.
             The PIN is never accepted as an argument.
        A Romanian identity card (CEI) is recognized automatically. Readers and cert require no PIN.
             Use card --can-prompt or --can-stdin with the six-digit CAN for private chip details.
             PDF and XAdES-BES signing use the signing PIN (6-12 characters) without a timestamp.
             XAdES-T and XAdES-C are unavailable for CEI.
             pin, sign-hex, cms-for-hash, encrypt and decrypt are for the Moldovan card.
        Exit codes: 0 ok, 1 usage/unexpected, 2 verify invalid, 3 wrong PIN, 4 PIN blocked,
                    5 no reader/card, 6 network, 7 PIN change not finished.

        """;

    public static int Run(IReadOnlyList<string> args, CliHost host)
    {
        CliMode mode;
        try { (args, mode) = CliOptions.SplitMode(args); }
        catch (UsageException e)
        {
            if (args.Contains("--json")) WriteJsonError(host, "INVALID_ARGUMENT", e.Message);
            host.Error.WriteLine($"error: {e.Message}");
            return ExitCodes.UsageOrUnexpected;
        }
        var exit = Dispatch(args, mode, host);
        if (mode == CliMode.Verbose) host.Error.WriteLine($"debug: exit={exit}");
        return exit;
    }

    private static int Dispatch(IReadOnlyList<string> args, CliMode mode, CliHost host)
    {
        // Only pass recognized command names. Never write argv, reader names, file paths or protocol traces.
        void DebugCommand(string command)
        {
            if (mode != CliMode.Verbose) return;
            var offline = command is "capabilities" or "verify" or "version" or "help" or "remove-file" ||
                (command is "encrypt" or "decrypt" && !args.Contains("--card"));
            host.Error.WriteLine($"debug: command={command} transport={(offline ? "offline" : "card-reader")}");
        }

        // Discover capabilities before the normal dispatcher can touch a card or obtain a PIN.
        // Only offline verification and capability discovery accept --json.
        var discoveryCommand = args.FirstOrDefault(arg => arg != "--json");
        if (discoveryCommand == "verify" && args.Contains("--json", StringComparer.Ordinal))
        {
            DebugCommand("verify");
            var words = args.Where(arg => arg != "--json").Skip(1).ToArray();
            if (args.Count(a => a == "--json") != 1) words = [];
            return VerificationCommand.Run(host, words, json: true);
        }
        if (discoveryCommand == "capabilities" || args.Contains("--json", StringComparer.Ordinal))
        {
            if (discoveryCommand == "capabilities") DebugCommand("capabilities");
            return Capabilities(args, discoveryCommand, host);
        }
        if (args.Count > 0 && FileProtectionCommand.Handles(args[0]))
        {
            DebugCommand(args[0]);
            return FileProtectionCommand.Run(args, host, mode);
        }

        CliOptions options;
        try
        {
            options = CliOptions.Parse(args, mode);
            DebugCommand(options.Command);
            if (options.IsUsbToken)
            {
                var needsPin = options.Command != "cert" && !(options.Command == "pin" && options.Arguments[0] == "status");
                if (needsPin && (options.PinStdin != host.IsInputRedirected() ||
                    mode == CliMode.Silent && !options.PinStdin))
                    throw new UsageException("Use the hidden token PIN prompt or pipe --pin-stdin.");
            }
            else if (options.Command is "sign" or "xades" or "sign-hex" or "cms-for-hash")
                PinSource.CheckSilentInput(host, mode, options.PinStdin);
        }
        catch (UsageException e)
        {
            host.Error.WriteLine($"error: {e.Message}");
            host.Error.WriteLine("Usage: esemnbun <command> [options]. Run esemnbun --help for details.");
            return ExitCodes.UsageOrUnexpected;
        }

        if (options.DiagnosticLog is { } logFile)
        {
            var system = Environment.OSVersion.Version;
            if (!DiagnosticLog.Shared.Start(logFile, "esemnbun-cli", "-", $"Windows-{system.Major}.{system.Minor}.{system.Build}", "en"))
            {
                host.Error.WriteLine("error: the diagnostic log file cannot be written");
                return ExitCodes.UsageOrUnexpected;
            }
        }

        try
        {
            return options.Command switch
            {
                "help" => Help(host),
                "readers" => Readers(host),
                "version" => Version(host),
                "card" => IdentityCommand.Run(host, options),
                "sign" or "xades" => SignDocument(host, options),
                "verify" => VerificationCommand.Run(host, options.Arguments, json: false),
                "cms-for-hash" => CmsForHash(host, options),
                "cert" => Cert(host, options),
                "pin" => options.IsUsbToken ? TokenPin(host, options)
                    : options.Arguments[0] == "status" ? PinStatus(host, options) : PinChange(host, options),
                "sign-hex" => SignHex(host, options),
                "probe" => Probe(host, options),
                _ => throw new UsageException($"unknown command '{options.Command}'"),
            };
        }
        catch (CardException e)
        {
            host.Error.WriteLine($"error: {Describe(e)}");
            return ExitCodes.For(e);
        }
        catch (PinChangeException e)
        {
            host.Error.WriteLine($"error: {e.Message}");
            if (e.Changed.Count > 0)
                host.Error.WriteLine($"Already changed on the card: {string.Join(", ", e.Changed.Select(CosmoXCardPinExtensions.Name))} PIN. " +
                    "Run the same change again, with the same current and new PIN, to finish it.");
            if (e.MainPinMayHaveChanged)
                host.Error.WriteLine("The PIN for signing may already be the new one. Try the new PIN first.");
            return ExitCodes.For(e);
        }
        catch (McpException)
        {
            host.Error.WriteLine("error: choose a regular local input file within the size limit.");
            return ExitCodes.UsageOrUnexpected;
        }
        catch (UsageException e)
        {
            host.Error.WriteLine($"error: {e.Message}");
            return ExitCodes.UsageOrUnexpected;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or FormatException or ArgumentException or CryptographicException or OperationCanceledException or NotSupportedException)
        {
            host.Error.WriteLine($"error: {e.Message}");
            return ExitCodes.UsageOrUnexpected;
        }
        finally
        {
            if (options.DiagnosticLog is not null) DiagnosticLog.Shared.Stop();
        }
    }

    /// <summary>
    /// spec/diagnostics.md §2. No authentication and no PIN: only the commands <see cref="DeviceProbe.Allows"/> knows
    /// reach the device.
    /// </summary>
    private static int Probe(CliHost host, CliOptions options)
    {
        string report;
        using (var transport = host.Cards.Connect(options.Reader))
            report = "app esemnbun-cli\nreader " + DiagnosticLog.ReaderCode(transport.ReaderName) + "\n" + DeviceProbe.Run(transport);
        if (options.Out is { } path)
        {
            File.WriteAllText(path, report, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
            host.Out.WriteLine($"Saved: {path}");
        }
        else
        {
            host.Out.Write(report);
        }
        return ExitCodes.Success;
    }

    private static int Capabilities(IReadOnlyList<string> args, string? command, CliHost host)
    {
        var json = args.Contains("--json", StringComparer.Ordinal);
        var words = args.Where(arg => arg != "--json").ToArray();
        var valid = words.SequenceEqual(new[] { "capabilities" }) &&
            args.Count(arg => arg == "--json") <= 1;
        if (!valid)
        {
            var unsupported = command is not null && command != "capabilities" && !command.StartsWith('-');
            var code = unsupported ? "UNSUPPORTED" : "INVALID_ARGUMENT";
            var message = unsupported ? "JSON output is currently supported only for capabilities and verify." :
                "Use esemnbun capabilities [--json] [--quiet].";
            if (json) WriteJsonError(host, code, message);
            // Never echo argument values, paths, environment variables or authentication errors.
            host.Error.WriteLine($"error: {message}");
            return ExitCodes.UsageOrUnexpected;
        }

        string[] commands = ["capabilities", "help", "version", "readers", "cert", "card", "pin", "sign", "xades", "verify", "sign-hex", "cms-for-hash", "encrypt", "decrypt", "encryption-certs", "remove-file", "probe"];
        if (json) WriteJson(host, writer =>
        {
            writer.WriteBoolean("ok", true);
            writer.WriteStartObject("data");
            writer.WriteString("product", "eSemnBun");
            writer.WriteString("interface", "cli");
            // This is the Windows implementation, even when its test assembly runs elsewhere.
            writer.WriteString("platform", "windows");
            WriteArray(writer, "commands", commands);
            WriteArray(writer, "signingMethods", ["card-reader"]);
            WriteArray(writer, "structuredOutputCommands", ["capabilities", "verify"]);
            writer.WriteStartObject("cardDetails");
            writer.WriteBoolean("requiresPIN", false);
            writer.WriteBoolean("photoExport", true);
            writer.WriteEndObject();
            writer.WriteStartObject("documentSigning");
            writer.WriteBoolean("available", true);
            WriteArray(writer, "formats", ["PAdES-T", .. CliOptions.XadesFormats]);
            writer.WriteEndObject();
            writer.WriteStartObject("verification");
            writer.WriteBoolean("available", true);
            WriteArray(writer, "formats", ["PDF", "XAdES"]);
            writer.WriteBoolean("requiresCard", false);
            writer.WriteBoolean("json", true);
            writer.WriteEndObject();
            writer.WriteBoolean("mcpServerAvailable", false);
            writer.WriteBoolean("desktopApprovalBrokerAvailable", false);
            writer.WriteEndObject();
        });
        else
        {
            host.Out.WriteLine("eSemnBun CLI capabilities (schema 1, windows)");
            host.Out.WriteLine($"Commands: {string.Join(", ", commands)}");
            host.Out.WriteLine("Structured output: capabilities --json, verify --json");
            host.Out.WriteLine("Document signing: PAdES-T, XAdES-BES, XAdES-T, XAdES-C with a card reader.");
            host.Out.WriteLine("Verification: PDF and XAdES, offline without a reader.");
        }
        return ExitCodes.Success;
    }

    // Explicit UTF-8 writer avoids reflection-based JSON serialization under NativeAOT.
    internal static void WriteJsonError(CliHost host, string code, string message) => WriteJson(host, writer =>
    {
        writer.WriteBoolean("ok", false);
        writer.WriteStartObject("error");
        writer.WriteString("code", code);
        writer.WriteBoolean("retryable", false);
        writer.WriteString("message", message);
        writer.WriteEndObject();
    });

    internal static void WriteJson(CliHost host, Action<Utf8JsonWriter> body)
    {
        using var buffer = new MemoryStream();
        using (var writer = new Utf8JsonWriter(buffer))
        {
            writer.WriteStartObject();
            writer.WriteNumber("schemaVersion", 1);
            body(writer);
            writer.WriteEndObject();
        }
        host.Out.WriteLine(Encoding.UTF8.GetString(buffer.ToArray()));
    }

    private static void WriteArray(Utf8JsonWriter writer, string name, IEnumerable<string> values)
    {
        writer.WriteStartArray(name);
        foreach (var value in values) writer.WriteStringValue(value);
        writer.WriteEndArray();
    }

    public static string Describe(CardException e) => e.Kind switch
    {
        CardErrorKind.WrongPin => e.RemainingAttempts is { } n
            ? $"wrong PIN, {n} attempt(s) remaining. Not retried automatically."
            : "wrong PIN. Not retried automatically.",
        CardErrorKind.PinBlocked => "PIN blocked. Unblock it at CEV (PUK).",
        CardErrorKind.CardStateStuck => "the card is in a stuck state (6985): remove and re-insert the card; do not retry.",
        CardErrorKind.SmOutOfSync => $"secure messaging out of sync ({e.Message}); re-insert the card and retry once.",
        CardErrorKind.Cancelled => "cancelled",
        _ => e.Message,
    };

    private static int Help(CliHost host)
    {
        host.Out.Write(Usage);
        return ExitCodes.Success;
    }

    private static int Readers(CliHost host)
    {
        var readers = host.Cards.ListReaders();
        if (readers.Count == 0) throw new CardException(CardErrorKind.NoReader, "no smart-card reader found");
        foreach (var reader in readers)
            host.Out.WriteLine($"{reader.Name}: {(reader.CardPresent ? "card present" : "empty")}");
        return ExitCodes.Success;
    }

    private static int Cert(CliHost host, CliOptions options)
    {
        if (options.IsUsbToken && options.Out is { } destination)
        {
            // Reject an unusable export before opening a reader. SaveNew still creates the file exclusively.
            if (Path.Exists(destination)) throw new UsageException("The destination already exists.");
            if (string.IsNullOrWhiteSpace(destination) || !Directory.Exists(Path.GetDirectoryName(Path.GetFullPath(destination))))
                throw new UsageException("Choose a new output file in an existing directory.");
        }
        return ShowCertificates(host, options, Service(host, options).Certificates());
    }

    internal static int ShowCertificates(CliHost host, CliOptions options, IReadOnlyList<CertificateSummary> certificates)
    {
        if (certificates.Any(certificate => !options.MatchesFamily(certificate)))
            throw new CardException(CardErrorKind.CardChanged, "The token does not match the selected family.");
        if (options.SigningCertificate is { } fingerprint)
            certificates = certificates.Where(c => c.Sha256.Equals(fingerprint, StringComparison.OrdinalIgnoreCase)).ToArray();
        if (certificates.Count == 0 || options.SigningCertificate is not null && certificates.Count != 1)
            throw new CardException(CardErrorKind.CardChanged, "The signing certificate is unavailable or ambiguous.");
        if (options.Out is not null && certificates.Count != 1)
            throw new UsageException("Use --signing-certificate SHA256 to export one certificate.");
        for (var index = 0; index < certificates.Count; index++)
        {
            var summary = certificates[index];
            if (index != 0) host.Out.WriteLine();
            if (certificates.Count > 1) host.Out.WriteLine($"Certificate {index + 1} of {certificates.Count}");
            host.Out.WriteLine($"Holder:  {summary.CommonName}");
            host.Out.WriteLine($"Subject: {summary.Subject}");
            host.Out.WriteLine($"Issuer:  {summary.Issuer}");
            host.Out.WriteLine(string.Create(CultureInfo.InvariantCulture,
                $"Valid:   {summary.NotBefore:yyyy-MM-dd} to {summary.NotAfter:yyyy-MM-dd}"));
            host.Out.WriteLine($"Serial:  {summary.SerialNumber}");
            host.Out.WriteLine($"SHA-1:   {summary.Sha1}");
            host.Out.WriteLine($"SHA-256: {summary.Sha256}");
            if (summary.IsIDPrime || summary.UsesInstalledClient)
                host.Out.WriteLine(summary.UsesSignaturePin ? "PIN:     Signature PIN" : "PIN:     User PIN");
        }
        if (options.Out is { } path)
        {
            ProtectedFileIO.SaveNew(path, certificates[0].Der);
            host.Out.WriteLine($"Saved:   {path}");
        }
        return ExitCodes.Success;
    }

    private static int Version(CliHost host)
    {
        host.Out.WriteLine($"eSemnBun CLI {typeof(CliApp).Assembly.GetName().Version}");
        return ExitCodes.Success;
    }

    private static int SignDocument(CliHost host, CliOptions options)
    {
        var pdf = options.Command == "sign";
        var input = options.Arguments[pdf ? 0 : 1];
        var output = pdf ? options.Arguments.ElementAtOrDefault(1) ?? SigningService.DefaultOutputPath(input) : options.Arguments[2];
        if (Path.Exists(output) || !Directory.Exists(Path.GetDirectoryName(Path.GetFullPath(output))))
            throw new UsageException("Choose a new output file in an existing directory.");
        if (!File.Exists(input)) throw new UsageException("Choose an existing input file.");
        ConsentResult Authorize(ConsentRequest request) => PinSource.Obtain(host, options, request);
        if (pdf)
        {
            if (options.IsUsbToken && options.Stamp is null)
            {
                // Match PdfStructure's header window without imposing the visible stamp's page constraints.
                using var file = File.OpenRead(input);
                Span<byte> header = stackalloc byte[1024];
                var count = file.ReadAtLeast(header, header.Length, throwOnEndOfStream: false);
                if (header[..count].IndexOf("%PDF-"u8) < 0) throw new UsageException("Choose a PDF to sign.");
            }
            var stamp = options.Stamp == null ? null : StampCommand.Parse(options, VerificationCommand.ReadFile(input));
            Service(host, options).SignPdf(input, output, Authorize, "CLI", placement: stamp, reason: StampCommand.Reason(options.Reason),
                expectedCertificateSha256: options.IsUsbToken ? options.SigningCertificate : null);
        }
        else
        {
            var format = options.Arguments[0] switch
            {
                "XAdES-BES" => XadesFormat.Bes,
                "XAdES-T" => XadesFormat.T,
                "XAdES-C" => XadesFormat.C,
                _ => throw new UsageException("Unknown XAdES format."),
            };
            var packaging = options.Enveloping ? XadesPackaging.Enveloping : XadesPackaging.Detached;
            Service(host, options).SignXades([input], format, packaging, output, Authorize, "CLI", digestAlgorithm: options.Digest,
                expectedCertificateSha256: options.IsUsbToken ? options.SigningCertificate : null);
        }
        host.Out.WriteLine($"Signed: {output}");
        return ExitCodes.Success;
    }

    // Capture the signing certificate in the same session, so a card change cannot mix two identities.
    private sealed class CmsAuthorization(CliHost host, CliOptions options)
    {
        private byte[]? _certificate;
        public byte[] Certificate => _certificate ?? throw new CryptographicException("No signing certificate was returned.");

        public ConsentResult Authorize(ConsentRequest request)
        {
            _certificate = request.Certificate.Der;
            return PinSource.Obtain(host, options, request);
        }
    }

    private static int CmsForHash(CliHost host, CliOptions options)
    {
        var hash = options.Arguments[0];
        if (hash.Length != 64 || !hash.All(Uri.IsHexDigit)) throw new UsageException("Expected a SHA-256 digest in hex.");
        var authorization = new CmsAuthorization(host, options);
        var cms = Service(host, options).SignCmsForHash(Convert.FromHexString(hash), authorization.Authorize,
            expectedCertificateSha256: options.IsUsbToken ? options.SigningCertificate : null);
        host.Out.WriteLine($"CMS_CERT:{Hex.Encode(authorization.Certificate)}");
        host.Out.WriteLine($"CMS_HEX:{Hex.Encode(cms)}");
        return ExitCodes.Success;
    }

    private static int PinStatus(CliHost host, CliOptions options)
    {
        var status = Service(host, options).PinStatus(options.Reader);
        host.Out.WriteLine($"PIN: {status.TriesLeft} of {status.MaxTries} attempts left{(status.IsBlocked ? " (blocked)" : "")}");
        if (status is { PukTriesLeft: { } left, PukMaxTries: { } maximum })
            host.Out.WriteLine($"PUK: {left} of {maximum} attempts left");
        return ExitCodes.Success;
    }

    /// <summary>
    /// The user PIN of one exactly selected native token. Every step opens its own short session: no card is held
    /// while a person types, and the card driver checks the certificate again before the PIN.
    /// </summary>
    private static int TokenPin(CliHost host, CliOptions options)
    {
        var service = Service(host, options);
        var reader = options.Reader!;
        var matches = service.Certificates(reader).Where(c => options.MatchesFamily(c) && !c.UsesSignaturePin &&
            c.Sha256.Equals(options.SigningCertificate, StringComparison.OrdinalIgnoreCase)).ToArray();
        if (matches.Length != 1) throw TokenPinCommand.NoCertificate(options);
        var der = matches[0].Der;
        if (options.Arguments[0] == "status")
            return TokenPinCommand.ShowStatus(host, options,
                options.SafeNet ? service.SafeNetUserPinStatus(reader, der) : service.EPassUserPinLimit(reader, der));
        var insertion = Guid.NewGuid().ToString();
        return options.SafeNet
            ? TokenPinCommand.Change(host, options, service.SafeNetPinChangeCapability(), service.ValidateSafeNetPinChange,
                (current, replacement, confirmation) => service.ChangeSafeNetUserPIN(current, replacement, confirmation,
                    reader, der, insertion, holderConsent: true))
            : TokenPinCommand.Change(host, options, service.EPassPinChangeCapability(), service.ValidateEPassPinChange,
                (current, replacement, confirmation) => service.ChangeEPassUserPIN(current, replacement, confirmation,
                    reader, der, insertion, holderConsent: true));
    }

    /// <summary>
    /// spec/cli.md "PIN change": with --pin-stdin the current PIN and the new PIN are the first two lines of stdin;
    /// otherwise MSIGN_PIN and MSIGN_NEW_PIN; otherwise prompts without echo, the new PIN twice.
    /// </summary>
    private static int PinChange(CliHost host, CliOptions options)
    {
        string current, replacement;
        if (options.PinStdin)
        {
            PinSource.CheckSilentInput(host, options.Mode, options.PinStdin);
            current = host.In.ReadLine()?.TrimEnd('\r', '\n') ?? "";
            replacement = host.In.ReadLine()?.TrimEnd('\r', '\n') ?? "";
        }
        else
        {
            string Prompt(string text)
            {
                if (options.Mode == CliMode.Silent || host.IsInputRedirected())
                    throw new UsageException(
                        $"no PIN: use --pin-stdin with a pipe or set {PinSource.EnvironmentVariable} and {PinSource.NewPinEnvironmentVariable}");
                return host.PromptHidden(text) ?? throw new CardException(CardErrorKind.Cancelled, "cancelled; nothing was sent to the card");
            }
            var fromEnvironment = host.GetEnvironmentVariable(PinSource.EnvironmentVariable);
            current = !string.IsNullOrEmpty(fromEnvironment) ? fromEnvironment : Prompt("Current PIN: ");
            var newFromEnvironment = host.GetEnvironmentVariable(PinSource.NewPinEnvironmentVariable);
            if (!string.IsNullOrEmpty(newFromEnvironment)) replacement = newFromEnvironment;
            else
            {
                replacement = Prompt("New PIN (8 digits): ");
                if (Prompt("Repeat the new PIN: ") != replacement)
                    throw new UsageException("the new PIN was not repeated identically; nothing was sent to the card");
            }
        }

        // The service checks both PINs before a reader is opened: a PIN the card cannot take is never sent.
        var status = Service(host, options).ChangePin(current, replacement, options.Reader);
        host.Out.WriteLine("PIN changed.");
        if (status is not null) host.Out.WriteLine($"PIN: {status.TriesLeft} of {status.MaxTries} attempts left");
        return ExitCodes.Success;
    }

    private static int SignHex(CliHost host, CliOptions options)
    {
        byte[] digestInfo;
        try
        {
            digestInfo = Hex.Decode(options.Arguments[0]);
        }
        catch (FormatException)
        {
            throw new UsageException("sign-hex needs a hex DigestInfo");
        }
        if (digestInfo.Length is 0 or > 255) throw new UsageException("DigestInfo must be 1-255 bytes");

        if (options.IsUsbToken) TokenRecognizer.ValidateSigningDigestInfo(digestInfo, sha256Only: options.RequiresSha256);
        var (signature, _) = Service(host, options).SignDigestInfo(
            digestInfo, request => PinSource.Obtain(host, options, request), requester: "CLI", format: "RAW",
            expectedCertificateSha256: options.IsUsbToken ? options.SigningCertificate : null);
        host.Out.WriteLine(Hex.Encode(signature));
        return ExitCodes.Success;
    }

    private static SigningService Service(CliHost host, CliOptions options)
    {
        var clients = options.ExperimentalTokens || host.GetEnvironmentVariable("MSIGN_EXPERIMENTAL_TOKENS") == "1";
        ICardTransport Connect()
        {
            var transport = host.Cards.Connect(options.Reader);
            if (!options.IsUsbToken && (TokenRecognizer.SupportsSigning(transport.Atr) ||
                TokenRecognizer.Family(transport.Atr) is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64))
            {
                transport.Dispose();
                throw new UsageException("Select --epass2003, --safenet, --safenet-client or --cryptomate-client explicitly with --reader NAME.");
            }
            return transport;
        }
        var service = new SigningService(Connect, host.Trust)
        {
            NativeTokensEnabled = true,
            ExperimentalTokens = clients,
            RequiredEPass2003Reader = options.EPass2003 ? options.Reader : null,
            RequiredIDPrimeReader = options.SafeNet ? options.Reader : null,
            SafeNetClientEnabled = options.SafeNetClient,
            RequiredSafeNetClientReader = options.SafeNetClient ? options.Reader : null,
            CryptoMateClientEnabled = options.CryptoMateClient,
            RequiredCryptoMateClientReader = options.CryptoMateClient ? options.Reader : null,
        };
        if (options.Mode == CliMode.Verbose)
            service.Progress += (_, step) => host.Error.WriteLine($"debug: step={step.ToString().ToLowerInvariant()}");
        return service;
    }
}
