using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Core;
using MoldSign.Core.Protection;

namespace MoldSign.Cli;

internal static class ExitCodes
{
    public const int Success=0, UsageOrUnexpected=1, VerifyInvalid=2, WrongPin=3, PinBlocked=4, NoReaderOrCard=5, Network=6;
    public const int PinChangeIncomplete = 7;
    public static int For(CardException error) => error.Kind switch
    {
        CardErrorKind.WrongPin=>WrongPin, CardErrorKind.PinBlocked=>PinBlocked,
        CardErrorKind.NoReader or CardErrorKind.NoCard=>NoReaderOrCard, CardErrorKind.Network=>Network,
        _=>UsageOrUnexpected
    };
    public static int For(PinChangeException error) => error.Failure switch
    {
        PinChangeFailure.NewPinFormat or PinChangeFailure.CurrentPinLength or PinChangeFailure.NewPinSameAsCurrent => UsageOrUnexpected,
        PinChangeFailure.WrongPin when error.Changed.Count == 0 => WrongPin,
        PinChangeFailure.Blocked when error.Changed.Count == 0 => PinBlocked,
        _ => PinChangeIncomplete
    };
}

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
          esemnbun pin status [--reader EXACT_NAME]          Read PIN/PUK attempt counters without sending a PIN
          esemnbun pin change [--reader EXACT_NAME]          Change the local eID PIN; no automatic retries
                    --pin-stdin reads current and new PIN on two redirected lines.
                    Otherwise MSIGN_PIN and MSIGN_NEW_PIN, or hidden prompts (new PIN twice).
                    Current PIN: 8 printable ASCII characters. New PIN: 8 ASCII digits.
          esemnbun pin status|change --safenet|--epass2003 --reader NAME --signing-certificate SHA256
                    User PIN of a native USB token. Status sends no PIN; ePass2003 shows only its configured maximum.
                    Change: new PIN of 8-16 digits, one attempt. With --pin-stdin, three lines: current, new, new again.
          esemnbun card [--mrz-stdin] [--photo-out NEW_FILE] Read private chip details without a PIN
                    [--reader EXACT_NAME] [--signing-certificate SHA256]
                    Select the exact reader when several cards are inserted.
                    Hidden prompts or three lines from stdin: document number, birth and expiry (DD MM YYYY).
                    Photo export preserves the original chip format.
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
          --reader <name>   Reader name or substring for eID signing. Use the exact name for card, pin or USB tokens.
          --verbose, --debug, -v   Show command, progress and exit status on stderr without private data
          --silent, --quiet, -q    No prompts or progress. Keep results and errors.
                            Pipe input with --pin-stdin, --mrz-stdin or --password-stdin as needed.
          --pin-stdin       Read the PIN from the first line of stdin; pin change takes the new PIN from line two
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
             pin change also takes the new PIN from MSIGN_NEW_PIN, or asks for it twice.
             The PIN is never accepted as an argument.
        Exit codes: 0 ok, 1 usage/unexpected, 2 verify invalid, 3 wrong PIN, 4 PIN blocked,
                    5 no reader/card, 6 network, 7 PIN change incomplete or outcome unknown.

        """;

    public static int Run(IReadOnlyList<string> args, CliHost host)
    {
        CliDiagnostic? diagnostic = null;
        var mode = CliMode.Normal;
        var exit = ExitCodes.UsageOrUnexpected;
        var jsonRequested = args.Contains("--json");
        var jsonErrorWritten = false;
        int Early(int value)
        {
            if (mode == CliMode.Verbose) host.Error.WriteLine("debug: exit=" + value.ToString(CultureInfo.InvariantCulture));
            return value;
        }
        try
        {
            (args, mode) = CliOptions.SplitMode(args);
            var first = args.FirstOrDefault(arg => arg != "--json");
            if (first == "capabilities")
            {
                if (mode == CliMode.Verbose) host.Error.WriteLine("debug: command=capabilities transport=offline");
                return Early(Capabilities(args, host));
            }
            if (first == "verify" && args.Contains("--json"))
            {
                if (mode == CliMode.Verbose) host.Error.WriteLine("debug: command=verify transport=offline");
                return Early(VerificationCommand.Run(host, args.Count(a => a == "--json") == 1
                    ? args.Where(a => a != "--json").Skip(1).ToArray() : Array.Empty<string>(), true));
            }
            if (args.Contains("--json"))
            {
                WriteJsonError(host, "UNSUPPORTED", "JSON output is supported only for capabilities and verify.");
                jsonErrorWritten = true;
                throw new UsageException("JSON output is supported only for capabilities and verify.");
            }
            if (args.Count > 0 && FileProtectionCommand.Handles(args[0]))
                return Early(FileProtectionCommand.Run(args, host, mode));
            var options = CliOptions.Parse(args, mode);
            ValidateInput(options, host);
            if (options.DiagnosticLog is { } file)
            {
                diagnostic = new CliDiagnostic(file);
                diagnostic.Command(options.Command);
            }
            if (mode == CliMode.Verbose) host.Error.WriteLine("debug: command=" + options.Command);
            LegacySigningService? service = null;
            LegacySigningService Signing()
            {
                if (service != null) return service;
                service = Service(host, options);
                service.Progress = step =>
                {
                    diagnostic?.Step(step);
                    if (mode == CliMode.Verbose) host.Error.WriteLine("debug: step=" + step.ToString().ToLowerInvariant());
                };
                return service;
            }
            exit = options.Command switch
            {
                "help" => Help(host),
                "version" => Version(host),
                "readers" => Readers(host),
                "cert" => Cert(host, options, Signing()),
                "sign" or "xades" => Sign(host, options, Signing()),
                "verify" => VerificationCommand.Run(host, options.Arguments, false),
                "sign-hex" => SignHex(host, options, Signing()),
                "cms-for-hash" => CmsForHash(host, options, Signing()),
                "probe" => Probe(host, options),
                "card" => IdentityCommand.Run(host, options),
                "pin" => options.IsUsbToken ? TokenPin(host, options, Signing()) : PinCommand.Run(host, options),
                _ => throw new UsageException("Unknown command.")
            };
        }
        catch (UsageException error)
        {
            if (jsonRequested && !jsonErrorWritten) WriteJsonError(host, "INVALID_ARGUMENT", error.Message);
            host.Error.WriteLine("error: " + error.Message);
        }
        catch (CardException error) { host.Error.WriteLine("error: " + Describe(error)); exit = ExitCodes.For(error); }
        catch (PinChangeException error) { PinCommand.DescribeFailure(host, error); exit = ExitCodes.For(error); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException or
            CryptographicException or FormatException or NotSupportedException or OperationCanceledException or
            System.Security.SecurityException)
        {
            host.Error.WriteLine("error: The operation could not complete. Check the input, destination and platform requirements.");
        }
        finally
        {
            diagnostic?.Exit(exit);
            diagnostic?.Dispose();
        }
        if (mode == CliMode.Verbose) host.Error.WriteLine("debug: exit=" + exit.ToString(CultureInfo.InvariantCulture));
        return exit;
    }

    private static void ValidateInput(CliOptions options, CliHost host)
    {
        if (options.Command is "cert" or "probe" && options.PinStdin)
            throw new UsageException("This command does not request a PIN.");
        if (options.IsUsbToken)
        {
            var needsPin = options.Command != "cert" && !(options.Command == "pin" && options.Arguments[0] == "status");
            if (needsPin && (options.PinStdin != host.IsInputRedirected() ||
                options.Mode == CliMode.Silent && !options.PinStdin))
                throw new UsageException("Use a hidden token PIN prompt or redirected --pin-stdin.");
        }
        else if (options.Command is "sign" or "xades" or "sign-hex" or "cms-for-hash")
            PinSource.CheckSilentInput(host, options.Mode, options.PinStdin);
    }

    internal static LegacySigningService Service(CliHost host, CliOptions options)
    {
        var service = host.ServiceFactory?.Invoke() ?? new LegacySigningService(reader => host.Cards.Connect(reader),
            host.Trust ?? new TrustServices(), ChainCertificates.MdqSign, ChainCertificates.MdTrustCa);
        service.NativeTokensEnabled = true;
        service.ExperimentalTokens = options.ExperimentalTokens || host.GetEnvironmentVariable("MSIGN_EXPERIMENTAL_TOKENS") == "1";
        service.SafeNetClientEnabled = options.SafeNetClient && options.ExperimentalTokens;
        service.CryptoMateClientEnabled = options.CryptoMateClient && options.ExperimentalTokens;
        return service;
    }

    internal static string Reader(CliHost host, string? requested, bool exact = false)
        => ResolveReader(host.Cards.ListReaders(), requested, exact);

    internal static string ResolveReader(IReadOnlyList<SmartCardReaderInfo> readers, string? requested, bool exact = false)
    {
        if (readers.Count == 0) throw new CardException(CardErrorKind.NoReader, "No reader found.");
        if (requested != null)
        {
            var found = readers.Where(r => string.Equals(r.Name, requested, StringComparison.Ordinal) ||
                !exact && r.Name.IndexOf(requested, StringComparison.OrdinalIgnoreCase) >= 0).ToArray();
            if (found.Length != 1) throw new UsageException("The reader name is unavailable or ambiguous.");
            if (!found[0].CardPresent) throw new CardException(CardErrorKind.NoCard, "No card in reader.");
            return found[0].Name;
        }
        return readers.FirstOrDefault(r => r.CardPresent)?.Name ?? throw new CardException(CardErrorKind.NoCard, "No inserted card found.");
    }

    internal static IReadOnlyList<LegacyCertificate> Certificates(CliHost host, CliOptions options, LegacySigningService service)
    {
        var reader = Reader(host, options.Reader, options.IsUsbToken);
        var certificates = service.Certificates(reader);
        if (certificates.Any(c => !options.MatchesFamily(c)))
            throw new CardException(CardErrorKind.CardChanged, "Choose an explicit token family or the eID.");
        if (options.SigningCertificate is { } fingerprint)
            certificates = certificates.Where(c => c.Sha256.Equals(fingerprint, StringComparison.OrdinalIgnoreCase)).ToArray();
        if (certificates.Count == 0 || options.SigningCertificate != null && certificates.Count != 1)
            throw new CardException(CardErrorKind.CardChanged, "The selected signing certificate is unavailable or ambiguous.");
        return certificates;
    }

    private static LegacyCertificate Selected(CliHost host, CliOptions options, LegacySigningService service)
    {
        var certificates = Certificates(host, options, service);
        if (certificates.Count != 1) throw new UsageException("Select one full --signing-certificate SHA256.");
        return certificates[0];
    }

    private static int TokenPin(CliHost host, CliOptions options, LegacySigningService service)
    {
        var certificates = Certificates(host, options, service);
        if (certificates.Count != 1 || certificates[0].UsesSignaturePin) throw TokenPinCommand.NoCertificate(options);
        var selected = certificates[0];
        if (options.Arguments[0] == "status")
            return TokenPinCommand.ShowStatus(host, options, service.TokenPinStatus(selected));
        return TokenPinCommand.Change(host, options, LegacySigningService.TokenPinCapability(selected),
            (current, replacement, confirmation) => LegacySigningService.ValidateTokenPinChange(selected, current, replacement, confirmation),
            (current, replacement, confirmation) =>
            {
                TokenPinChangeOutcome Change() => service.ChangeTokenPin(current, replacement, confirmation, selected, holderConsent: true);
                try
                {
                    if (host.PinVaultFactory == null || service.PinVault != null) return Change();
                    // Revocation only, as for the eID: this vault can neither release nor store a PIN.
                    using var vault = host.PinVaultFactory();
                    service.PinVault = vault;
                    try { return Change(); }
                    finally { service.PinVault = null; }
                }
                catch (SavedPinRemovalException)
                {
                    throw new UsageException("Could not revoke the desktop PIN. No PIN command was sent.");
                }
            });
    }

    private static int Help(CliHost host) { host.Out.Write(Usage); return 0; }
    private static int Version(CliHost host) { host.Out.WriteLine("eSemnBun CLI " + typeof(CliApp).Assembly.GetName().Version); return 0; }
    private static int Readers(CliHost host)
    {
        var readers = host.Cards.ListReaders();
        if (readers.Count == 0) throw new CardException(CardErrorKind.NoReader, "No reader found.");
        foreach (var reader in readers) host.Out.WriteLine(reader.Name + ": " + (reader.CardPresent ? "card present" : "empty"));
        return 0;
    }

    private static int Cert(CliHost host, CliOptions options, LegacySigningService service)
    {
        if (options.Out != null) CheckOutput(options.Out);
        var certificates = Certificates(host, options, service);
        if (options.Out != null && certificates.Count != 1)
            throw new UsageException("Select one full SHA-256 fingerprint for export.");
        for (var i = 0; i < certificates.Count; i++)
        {
            var certificate = certificates[i];
            var details = certificate.Details;
            if (i != 0) host.Out.WriteLine();
            if (certificates.Count > 1) host.Out.WriteLine($"Certificate {i + 1} of {certificates.Count}");
            host.Out.WriteLine("Holder:  " + details.Holder);
            host.Out.WriteLine("Subject: " + details.Subject);
            host.Out.WriteLine("Issuer:  " + details.Issuer);
            host.Out.WriteLine("Valid:   " + details.NotBefore.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture) +
                " to " + details.NotAfter.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture));
            host.Out.WriteLine("Serial:  " + details.SerialNumber);
            host.Out.WriteLine("SHA-1:   " + details.Sha1);
            host.Out.WriteLine("SHA-256: " + certificate.Sha256);
            if (certificate.Family is TokenFamily.IdPrime or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64)
                host.Out.WriteLine(certificate.UsesSignaturePin ? "PIN:     Signature PIN" : "PIN:     User PIN");
        }
        if (options.Out != null) { ProtectedFileIO.SaveNew(options.Out, certificates[0].CopyDer()); host.Out.WriteLine("Saved: " + options.Out); }
        return 0;
    }

    internal static void CheckOutput(string output)
    {
        var full = Path.GetFullPath(output);
        CliFileRoot.ValidatePart(Path.GetFileName(full));
        if (File.Exists(full) || Directory.Exists(full) || !Directory.Exists(Path.GetDirectoryName(full)))
            throw new UsageException("Choose a new output file in an existing directory.");
    }

    private static int Sign(CliHost host, CliOptions options, LegacySigningService service)
    {
        var pdf = options.Command == "sign";
        var input = options.Arguments[pdf ? 0 : 1];
        var output = pdf ? options.Arguments.ElementAtOrDefault(1) ??
            Path.Combine(Path.GetDirectoryName(input) ?? "", Path.GetFileNameWithoutExtension(input) + "-semnat.pdf") : options.Arguments[2];
        CheckOutput(output);
        var bytes = CliFiles.Read(input);
        try
        {
            if (pdf)
            {
                var structure = new PdfStructure(bytes);
                if (structure.IsEncrypted) throw new UsageException("Encrypted PDFs cannot be signed.");
            }
            using var hash = SHA256.Create();
            var fingerprint = Hex.Encode(hash.ComputeHash(bytes));
            var signing = new LegacySigningOptions(pdf ? LegacySignatureFormat.PadesT : options.Arguments[0] switch
            {
                "XAdES-BES" => LegacySignatureFormat.XadesBes,
                "XAdES-T" => LegacySignatureFormat.XadesT,
                "XAdES-C" => LegacySignatureFormat.XadesC,
                _ => throw new UsageException("Unsupported signature format.")
            }, options.Enveloping ? XadesPackaging.Enveloping : XadesPackaging.Detached,
                options.Stamp == null ? null : StampCommand.Parse(options, bytes), StampCommand.Reason(options.Reason));
            using var folder = new CliFileRoot(Path.GetDirectoryName(Path.GetFullPath(output))!);
            var selected = Selected(host, options, service);
            service.CliSignFile(input, output, selected, current => PinSource.Obtain(host, options, current), signing,
                fingerprint, options.Digest);
            host.Out.WriteLine("Signed: " + output);
            return 0;
        }
        finally { Array.Clear(bytes, 0, bytes.Length); }
    }

    private static int SignHex(CliHost host, CliOptions options, LegacySigningService service)
    {
        var info = Hex.Decode(options.Arguments[0]);
        if (MoldSign.Core.PhoneSigner.PhoneSignerDigestPolicy.Algorithm(info) == null)
            throw new UsageException("sign-hex needs a canonical SHA-256 or SHA-1 DigestInfo.");
        if (options.RequiresSha256 && MoldSign.Core.PhoneSigner.PhoneSignerDigestPolicy.Algorithm(info) != HashAlgorithmName.SHA256)
            throw new UsageException("This token requires a SHA-256 DigestInfo.");
        var selected = Selected(host, options, service);
        var result = service.CliSignDigestInfo(info, selected, current => PinSource.Obtain(host, options, current));
        host.Out.WriteLine(Hex.Encode(result.Signature));
        return 0;
    }

    private static int CmsForHash(CliHost host, CliOptions options, LegacySigningService service)
    {
        var text = options.Arguments[0];
        if (text.Length != 64 || !text.All(Uri.IsHexDigit)) throw new UsageException("Expected a SHA-256 digest in hex.");
        var selected = Selected(host, options, service);
        var result = service.CliCmsForHash(Hex.Decode(text), selected, current => PinSource.Obtain(host, options, current));
        host.Out.WriteLine("CMS_CERT:" + Hex.Encode(result.Certificate));
        host.Out.WriteLine("CMS_HEX:" + Hex.Encode(result.Cms));
        return 0;
    }

    private static int Probe(CliHost host, CliOptions options)
    {
        if (options.Out != null) CheckOutput(options.Out);
        using var card = host.Cards.Connect(Reader(host, options.Reader));
        var report = "app esemnbun-cli\n" + LegacyDeviceProbe.Run(card);
        if (options.Out == null) host.Out.Write(report);
        else { ProtectedFileIO.SaveNew(options.Out, new UTF8Encoding(false).GetBytes(report)); host.Out.WriteLine("Saved: " + options.Out); }
        return 0;
    }

    internal static string Describe(CardException error) => error.Kind switch
    {
        CardErrorKind.WrongPin => error.RemainingAttempts is { } remaining
            ? $"Wrong PIN, {remaining} attempt(s) remaining. No automatic retry."
            : "Wrong PIN. No automatic retry.",
        CardErrorKind.PinBlocked => "PIN blocked. Contact the issuer.",
        CardErrorKind.NoReader => "No smart-card reader is available.",
        CardErrorKind.NoCard => "No card is present.",
        CardErrorKind.Network => "A required timestamp or revocation request failed.",
        CardErrorKind.CardChanged => "The selected card or certificate changed.",
        CardErrorKind.UnsupportedToken => "Unsupported or disabled signing device.",
        CardErrorKind.InvalidPinFormat => "Invalid PIN format. No PIN command was sent.",
        CardErrorKind.SmOutOfSync or CardErrorKind.CardStateStuck => "Card session failed. Stop and reinsert the card before a new explicit request.",
        CardErrorKind.Cancelled => "Cancelled.",
        _ => "The card operation failed. No automatic retry."
    };

    private static int Capabilities(IReadOnlyList<string> args, CliHost host)
    {
        var json = args.Contains("--json");
        if (!args.Where(a => a != "--json").SequenceEqual(new[] { "capabilities" }) || args.Count(a => a == "--json") > 1)
        {
            if (json) WriteJsonError(host, "INVALID_ARGUMENT", "Use capabilities [--json].");
            host.Error.WriteLine("error: Use capabilities [--json].");
            return 1;
        }
        var commands = new[] { "capabilities", "help", "version", "readers", "cert", "card", "pin", "sign", "xades", "verify", "sign-hex", "cms-for-hash", "encrypt", "decrypt", "encryption-certs", "remove-file", "probe" };
        if (json) WriteJson(host, writer =>
        {
            writer.WriteBoolean("ok", true); writer.WriteStartObject("data");
            writer.WriteString("product", "eSemnBun"); writer.WriteString("interface", "cli"); writer.WriteString("platform", "windows");
            WriteArray(writer, "commands", commands); WriteArray(writer, "signingMethods", new[] { "card-reader" });
            WriteArray(writer, "structuredOutputCommands", new[] { "capabilities", "verify" });
            writer.WriteStartObject("cardDetails"); writer.WriteBoolean("requiresPIN", false); writer.WriteBoolean("photoExport", true); writer.WriteEndObject();
            writer.WriteStartObject("documentSigning"); writer.WriteBoolean("available", true);
            WriteArray(writer, "formats", new[] { "PAdES-T", "XAdES-BES", "XAdES-T", "XAdES-C" }); writer.WriteEndObject();
            writer.WriteStartObject("verification"); writer.WriteBoolean("available", true); WriteArray(writer, "formats", new[] { "PDF", "XAdES" });
            writer.WriteBoolean("requiresCard", false); writer.WriteBoolean("json", true); writer.WriteEndObject();
            writer.WriteBoolean("mcpServerAvailable", false); writer.WriteBoolean("desktopApprovalBrokerAvailable", false); writer.WriteEndObject();
        });
        else
        {
            host.Out.WriteLine("eSemnBun CLI capabilities (schema 1, windows)");
            host.Out.WriteLine("Commands: " + string.Join(", ", commands));
            host.Out.WriteLine("Structured output: capabilities --json, verify --json");
            host.Out.WriteLine("Signing: local card reader. Verification: offline PDF and XAdES.");
        }
        return 0;
    }

    internal static void WriteJsonError(CliHost host, string code, string message) => WriteJson(host, writer =>
    {
        writer.WriteBoolean("ok", false); writer.WriteStartObject("error"); writer.WriteString("code", code);
        writer.WriteBoolean("retryable", false); writer.WriteString("message", message); writer.WriteEndObject();
    });

    internal static void WriteJson(CliHost host, Action<Utf8JsonWriter> body)
    {
        using var buffer = new MemoryStream();
        using (var writer = new Utf8JsonWriter(buffer))
        {
            writer.WriteStartObject(); writer.WriteNumber("schemaVersion", 1); body(writer); writer.WriteEndObject();
        }
        host.Out.WriteLine(Encoding.UTF8.GetString(buffer.ToArray()));
    }

    private static void WriteArray(Utf8JsonWriter writer, string name, IEnumerable<string> values)
    {
        writer.WriteStartArray(name); foreach (var value in values) writer.WriteStringValue(value); writer.WriteEndArray();
    }
}
