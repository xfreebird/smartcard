using System.Globalization;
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
    public const string NotImplementedMessage = "not implemented yet (WIN-01)";

    public const string Usage = """
        esemnbun: eSemnBun CLI for the Moldovan eID (IDEMIA CosmoX ID-A), Windows

        Usage:
          esemnbun capabilities [--json]                    Supported commands and formats; no card/PIN access
          esemnbun mcp [--root ID=/absolute/directory]       Local stdio MCP; verification and signing
          esemnbun encrypt INPUT NEW-OUTPUT [--password-stdin | --certificate DER | --card SHA256]
          esemnbun decrypt INPUT NEW-OUTPUT [--password-stdin | --card SHA256]
          esemnbun encryption-certs [--reader NAME] [--card SHA256 --out NEW.cer] [--card-public-key]
          Add --card-public-key to certificate/card encrypt or decrypt for explicit compatibility.
          esemnbun remove-file PATH --confirm-removal        Best-effort overwrite/removal
          esemnbun readers                                   List PC/SC readers and card presence
          esemnbun cert [--out <file.der>]                   Read the signing certificate (no PIN)
          esemnbun pin status                                Attempts left on the PIN and the unblocking code (no PIN)
          esemnbun pin change                                Change the card's PIN; the new PIN is 8 digits
          esemnbun sign-hex <digestinfo_hex>                 Developer: raw card signature over a DigestInfo

        Not yet available in the Windows CLI (use the desktop app for document signing and verification):
          esemnbun sign <in.pdf> [<out.pdf>]                 PAdES-T (default output: <name>-semnat.pdf)
          esemnbun xades <XAdES-BES|XAdES-T|XAdES-C> <in> <out.xml> [--enveloping]
          esemnbun verify <file.pdf|sig.xml> [<docs_dir>]    Offline validation report
          esemnbun server [<port>]                           Browser bridge (http 18480, https 18443)
          esemnbun cms-for-hash <sha256_hex>                 Developer: detached CMS for an external digest
          esemnbun <in.pdf> <out.pdf>                        Legacy form of 'sign'

        Options:
          --reader <name>   Reader name or substring (default: first reader with a card)
          --quiet           No protocol traces on stderr
          --pin-stdin       Read the PIN from the first line of stdin ('pin change': current PIN, then the new PIN)
          --experimental-tokens   Recognize USB tokens (also MSIGN_EXPERIMENTAL_TOKENS=1); they cannot sign yet

        PIN: --pin-stdin, else the MSIGN_PIN variable, else a prompt without echo.
             'pin change' also takes the new PIN from MSIGN_NEW_PIN, or asks for it twice.
             The PIN is never accepted as an argument.
        Exit codes: 0 ok, 1 usage/unexpected, 2 verify invalid, 3 wrong PIN, 4 PIN blocked,
                    5 no reader/card, 6 network, 7 PIN change not finished.

        """;

    public static int Run(IReadOnlyList<string> args, CliHost host)
    {
        if (FileProtectionCommand.Handles(args.FirstOrDefault())) return FileProtectionCommand.Run(args, host);
        if (args.Count > 0 && args[0] == "mcp") return McpHost.Run(args.Skip(1).ToArray(), host);

        // Discover capabilities before the normal dispatcher can touch a card or obtain a PIN.
        // Until structured verification ships, other --json commands fail closed here.
        var discoveryCommand = args.FirstOrDefault(arg => arg is not "--quiet" and not "--json");
        if (discoveryCommand == "capabilities" || args.Contains("--json", StringComparer.Ordinal))
            return Capabilities(args, discoveryCommand, host);

        CliOptions options;
        try
        {
            options = CliOptions.Parse(args);
        }
        catch (UsageException e)
        {
            host.Error.WriteLine($"error: {e.Message}");
            host.Error.WriteLine("run 'esemnbun --help' for usage");
            return ExitCodes.UsageOrUnexpected;
        }

        try
        {
            return options.Command switch
            {
                "help" => Help(host),
                "readers" => Readers(host),
                "cert" => Cert(host, options),
                "pin" => options.Arguments[0] == "status" ? PinStatus(host, options) : PinChange(host, options),
                "sign-hex" => SignHex(host, options),
                // TODO(WIN-01): sign (PAdES-T), xades, verify, cms-for-hash once the formats are ported.
                // TODO(WIN-06): server = the BridgeHost protocol without the tray app.
                "sign" or "xades" or "verify" or "server" or "cms-for-hash" => throw new NotImplementedException(),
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
        catch (NotImplementedException)
        {
            host.Error.WriteLine($"error: {NotImplementedMessage}");
            return ExitCodes.UsageOrUnexpected;
        }
        catch (UsageException e)
        {
            host.Error.WriteLine($"error: {e.Message}");
            return ExitCodes.UsageOrUnexpected;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or FormatException)
        {
            host.Error.WriteLine($"error: {e.Message}");
            return ExitCodes.UsageOrUnexpected;
        }
    }

    private static int Capabilities(IReadOnlyList<string> args, string? command, CliHost host)
    {
        var json = args.Contains("--json", StringComparer.Ordinal);
        var words = args.Where(arg => arg is not "--quiet" and not "--json").ToArray();
        var valid = words.SequenceEqual(new[] { "capabilities" }) &&
            args.Count(arg => arg == "--json") <= 1 && args.Count(arg => arg == "--quiet") <= 1;
        if (!valid)
        {
            var unsupported = command is not null && command != "capabilities" && !command.StartsWith('-');
            var code = unsupported ? "UNSUPPORTED" : "INVALID_ARGUMENT";
            var message = unsupported ? "JSON output is currently supported only for capabilities." :
                "Use esemnbun capabilities [--json] [--quiet].";
            if (json) WriteCapabilityJson(host, writer =>
            {
                writer.WriteBoolean("ok", false);
                writer.WriteStartObject("error");
                writer.WriteString("code", code);
                writer.WriteBoolean("retryable", false);
                writer.WriteString("message", message);
                writer.WriteEndObject();
            });
            // Never echo argument values, paths, environment variables or authentication errors.
            host.Error.WriteLine($"error: {message}");
            return ExitCodes.UsageOrUnexpected;
        }

        string[] commands = ["capabilities", "help", "readers", "cert", "pin", "sign-hex", "mcp", "encrypt", "decrypt", "encryption-certs", "remove-file"];
        if (json) WriteCapabilityJson(host, writer =>
        {
            writer.WriteBoolean("ok", true);
            writer.WriteStartObject("data");
            writer.WriteString("product", "eSemnBun");
            writer.WriteString("interface", "cli");
            // This is the Windows implementation, even when its test assembly runs elsewhere.
            writer.WriteString("platform", "windows");
            WriteArray(writer, "commands", commands);
            WriteArray(writer, "structuredOutputCommands", ["capabilities"]);
            writer.WriteStartObject("documentSigning");
            writer.WriteBoolean("available", false);
            WriteArray(writer, "formats", []);
            writer.WriteEndObject();
            writer.WriteStartObject("verification");
            writer.WriteBoolean("available", false);
            WriteArray(writer, "formats", []);
            writer.WriteBoolean("requiresCard", false);
            writer.WriteBoolean("json", false);
            writer.WriteEndObject();
            writer.WriteBoolean("mcpServerAvailable", true);
            writer.WriteBoolean("desktopApprovalBrokerAvailable", false);
            writer.WriteEndObject();
        });
        else
        {
            host.Out.WriteLine("eSemnBun CLI capabilities (schema 1, windows)");
            host.Out.WriteLine($"Commands: {string.Join(", ", commands)}");
            host.Out.WriteLine("Structured output: capabilities --json");
            host.Out.WriteLine("Document signing: unavailable in this CLI; use the desktop app");
            host.Out.WriteLine("Verification: unavailable in this CLI; use the desktop app");
            host.Out.WriteLine("MCP server: mcp; desktop approval broker: opt-in via Settings and --broker-directory");
        }
        return ExitCodes.Success;
    }

    // Explicit UTF-8 writer avoids reflection-based JSON serialization under NativeAOT.
    private static void WriteCapabilityJson(CliHost host, Action<Utf8JsonWriter> body)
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
        var summary = Service(host, options).Certificate();
        host.Out.WriteLine($"Holder:  {summary.CommonName}");
        host.Out.WriteLine($"Subject: {summary.Subject}");
        host.Out.WriteLine($"Issuer:  {summary.Issuer}");
        host.Out.WriteLine(string.Create(CultureInfo.InvariantCulture,
            $"Valid:   {summary.NotBefore:yyyy-MM-dd} to {summary.NotAfter:yyyy-MM-dd}"));
        host.Out.WriteLine($"Serial:  {summary.SerialNumber}");
        host.Out.WriteLine($"SHA-1:   {summary.Sha1}");
        if (options.Out is { } path)
        {
            File.WriteAllBytes(path, summary.Der);
            host.Out.WriteLine($"Saved:   {path}");
        }
        return ExitCodes.Success;
    }

    private static int PinStatus(CliHost host, CliOptions options)
    {
        var status = Service(host, options).PinStatus();
        host.Out.WriteLine($"PIN: {status.TriesLeft} of {status.MaxTries} attempts left{(status.IsBlocked ? " (blocked)" : "")}");
        if (status is { PukTriesLeft: { } left, PukMaxTries: { } maximum })
            host.Out.WriteLine($"PUK: {left} of {maximum} attempts left");
        return ExitCodes.Success;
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
            current = host.In.ReadLine()?.TrimEnd('\r', '\n') ?? "";
            replacement = host.In.ReadLine()?.TrimEnd('\r', '\n') ?? "";
        }
        else
        {
            string Prompt(string text)
            {
                if (host.IsInputRedirected())
                    throw new UsageException(
                        $"no PIN: stdin is not a terminal; use --pin-stdin or set {PinSource.EnvironmentVariable} and {PinSource.NewPinEnvironmentVariable}");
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
        var status = Service(host, options).ChangePin(current, replacement);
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

        var (signature, _) = Service(host, options).SignDigestInfo(
            digestInfo, request => PinSource.Obtain(host, options, request), requester: "CLI", format: "RAW");
        host.Out.WriteLine(Hex.Encode(signature));
        return ExitCodes.Success;
    }

    private static SigningService Service(CliHost host, CliOptions options)
    {
        Action<string>? trace = options.Quiet ? null : line => host.Error.WriteLine($"  {line}");
        return new SigningService(() => host.Cards.Connect(options.Reader), trace: trace)
        {
            ExperimentalTokens = options.ExperimentalTokens || host.GetEnvironmentVariable("MSIGN_EXPERIMENTAL_TOKENS") == "1",
        };
    }
}
