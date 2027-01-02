using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>Bad command line; exit code 1.</summary>
internal sealed class UsageException(string message) : Exception(message);

internal enum CliMode { Normal, Silent, Verbose }

/// <summary>Parsed command line (hand-rolled: no reflection, NativeAOT-friendly).</summary>
internal sealed record CliOptions
{
    public static readonly string[] Commands =
        ["readers", "cert", "card", "pin", "sign", "xades", "verify", "version", "sign-hex", "cms-for-hash", "probe", "help"];

    public static readonly string[] XadesFormats = ["XAdES-BES", "XAdES-T", "XAdES-C"];

    public string Command { get; init; } = "help";
    public IReadOnlyList<string> Arguments { get; init; } = [];
    public string? Reader { get; init; }
    public CliMode Mode { get; init; }
    public bool PinStdin { get; init; }
    public string? Out { get; init; }
    public bool Enveloping { get; init; }
    public bool CanStdin { get; init; }
    public bool CanPrompt { get; init; }
    public string? HandwritingOut { get; init; }
    public bool MrzStdin { get; init; }
    public string? PhotoOut { get; init; }
    public string? Digest { get; init; }
    public string? SigningCertificate { get; init; }
    public string? Reason { get; init; }
    public string? Stamp { get; init; }
    public string? StampAt { get; init; }
    public IReadOnlyList<string> StampAtPage { get; init; } = [];
    public string? StampLanguage { get; init; }
    public string? StampEmblem { get; init; }
    public bool StampNoAppName { get; init; }
    /// <summary>Separate opt-in and driver selection: an existing environment variable cannot authorize token signing.</summary>
    public bool ExperimentalTokens { get; init; }
    public TokenFamily? UsbFamily { get; init; }
    public bool IsUsbToken => UsbFamily is not null;
    public bool EPass2003 => UsbFamily == TokenFamily.EPass2003;
    public bool SafeNet => UsbFamily == TokenFamily.IdPrime;
    public bool SafeNetClient => UsbFamily == TokenFamily.SafeNetJava;
    public bool CryptoMateClient => UsbFamily == TokenFamily.CryptoMate64;
    private bool UsesInstalledClient => SafeNetClient || CryptoMateClient;
    public bool RequiresSha256 => SafeNet || UsesInstalledClient;

    internal bool MatchesFamily(CertificateSummary certificate) =>
        certificate.IsEPass2003 == EPass2003 && certificate.IsIDPrime == SafeNet &&
        certificate.IsSafeNetClient == SafeNetClient && certificate.IsCryptoMateClient == CryptoMateClient &&
        (!UsesInstalledClient || !certificate.UsesSignaturePin);

    /// <summary>spec/diagnostics.md §1: append what this run did to this file. No PIN, name, document or file name is written.</summary>
    public string? DiagnosticLog { get; init; }

    // Discovery, JSON and file protection have their own argument grammars. Strip the
    // shared mode once, before dispatch, without treating a filename after -- as a flag.
    internal static (IReadOnlyList<string> Arguments, CliMode Mode) SplitMode(IReadOnlyList<string> args)
    {
        var mode = CliMode.Normal;
        var words = new List<string>(args.Count);
        var positional = false;
        foreach (var arg in args)
        {
            if (arg == "--") positional = true;
            var flag = positional ? CliMode.Normal : arg switch
            {
                "--silent" or "--quiet" or "-q" => CliMode.Silent,
                "--verbose" or "--debug" or "-v" => CliMode.Verbose,
                _ => CliMode.Normal,
            };
            if (flag == CliMode.Normal) words.Add(arg);
            else if (mode != CliMode.Normal) throw new UsageException("Choose only one output mode: --verbose or --silent.");
            else mode = flag;
        }
        return (words, mode);
    }

    public static CliOptions Parse(IReadOnlyList<string> args)
    {
        var (words, mode) = SplitMode(args);
        return Parse(words, mode);
    }

    internal static CliOptions Parse(IReadOnlyList<string> args, CliMode mode)
    {
        var positionals = new List<string>();
        var values = new Dictionary<string, string>();
        var overrides = new List<string>();
        bool canStdin = false, canPrompt = false, mrzStdin = false, noAppName = false;
        TokenFamily? usbFamily = null;
        string? reader = null, output = null, diagnosticLog = null;
        bool pinStdin = false, enveloping = false, help = false, endOfOptions = false, experimentalTokens = false;

        for (var i = 0; i < args.Count; i++)
        {
            var arg = args[i];
            if (endOfOptions || !arg.StartsWith('-') || arg == "-")
            {
                positionals.Add(arg);
                continue;
            }

            var (name, inlineValue) = SplitOption(arg);
            switch (name)
            {
                case "--":
                    endOfOptions = true;
                    break;
                case "--help" or "-h" or "-?":
                    help = true;
                    break;
                case "--pin-stdin" when inlineValue is null && !pinStdin:
                    pinStdin = true;
                    break;
                case "--version" when args.Count == 1:
                    return new CliOptions { Command = "version", Mode = mode };
                case "--can-stdin" when inlineValue is null && !canStdin:
                    canStdin = true;
                    break;
                case "--can-prompt" when inlineValue is null && !canPrompt:
                    canPrompt = true;
                    break;
                case "--mrz-stdin" when inlineValue is null && !mrzStdin:
                    mrzStdin = true;
                    break;
                case "--stamp-no-app-name" when inlineValue is null && !noAppName:
                    noAppName = true;
                    break;
                case "--stamp-at-page":
                    overrides.Add(inlineValue ?? Next(args, ref i, name));
                    break;
                case "--digest" or "--signing-certificate" or "--reason" or "--stamp" or "--stamp-at"
                    or "--stamp-emblem" or "--stamp-language" or "--photo-out" or "--handwriting-out":
                    var value = inlineValue ?? Next(args, ref i, name);
                    if (string.IsNullOrWhiteSpace(value) || !values.TryAdd(name, value))
                        throw new UsageException($"{name} needs a single value");
                    break;
                case "--enveloping":
                    enveloping = true;
                    break;
                case "--experimental-tokens" when inlineValue is null && !experimentalTokens:
                    experimentalTokens = true;
                    break;
                case "--epass2003" or "--safenet" or "--safenet-client" or "--cryptomate-client" when inlineValue is null:
                    if (usbFamily is not null)
                        throw new UsageException("Choose exactly one of --epass2003, --safenet, --safenet-client or --cryptomate-client.");
                    usbFamily = name switch
                    {
                        "--cryptomate-client" => TokenFamily.CryptoMate64,
                        "--safenet-client" => TokenFamily.SafeNetJava,
                        "--safenet" => TokenFamily.IdPrime,
                        _ => TokenFamily.EPass2003,
                    };
                    break;
                case "--reader" when reader is null:
                    reader = inlineValue ?? Next(args, ref i, name);
                    break;
                case "--out":
                    output = inlineValue ?? Next(args, ref i, name);
                    break;
                case "--diagnostic-log":
                    diagnosticLog = inlineValue ?? Next(args, ref i, name);
                    break;
                case "--pin" or "-p":
                    throw new UsageException(
                        "the PIN is never accepted on the command line; use --pin-stdin or the MSIGN_PIN variable");
                default:
                    throw new UsageException($"unknown option '{name}'");
            }
        }

        if (help || positionals.Count == 0)
            return new CliOptions { Command = "help", Mode = mode };

        string command;
        IReadOnlyList<string> rest;
        if (Commands.Contains(positionals[0], StringComparer.Ordinal))
        {
            command = positionals[0];
            rest = positionals.Skip(1).ToArray();
        }
        else if (usbFamily is null && positionals.Count == 2 && positionals[0].EndsWith(".pdf", StringComparison.OrdinalIgnoreCase))
        {
            command = "sign"; // legacy form: esemnbun <in.pdf> <out.pdf>
            rest = positionals;
        }
        else
        {
            throw new UsageException($"unknown command '{positionals[0]}'");
        }

        var options = new CliOptions
        {
            Command = command,
            Arguments = rest,
            Reader = reader,
            Mode = mode,
            PinStdin = pinStdin,
            Out = output,
            Enveloping = enveloping,
            MrzStdin = mrzStdin,
            CanStdin = canStdin,
            CanPrompt = canPrompt,
            HandwritingOut = values.GetValueOrDefault("--handwriting-out"),
            PhotoOut = values.GetValueOrDefault("--photo-out"),
            Digest = values.GetValueOrDefault("--digest")?.ToUpperInvariant(),
            SigningCertificate = values.GetValueOrDefault("--signing-certificate"),
            Reason = values.GetValueOrDefault("--reason"),
            Stamp = values.GetValueOrDefault("--stamp"),
            StampAt = values.GetValueOrDefault("--stamp-at"),
            StampAtPage = overrides,
            StampLanguage = values.GetValueOrDefault("--stamp-language"),
            StampEmblem = values.GetValueOrDefault("--stamp-emblem"),
            StampNoAppName = noAppName,
            ExperimentalTokens = experimentalTokens,
            UsbFamily = usbFamily,
            DiagnosticLog = diagnosticLog,
        };
        options.Validate();
        return options;
    }

    private void Validate()
    {
        var (min, max) = Command switch
        {
            "readers" or "cert" or "card" or "probe" or "help" or "version" => (0, 0),
            "sign" => (1, 2),
            "xades" => (3, 3),
            "verify" => (1, 2),
            "sign-hex" or "cms-for-hash" or "pin" => (1, 1),
            _ => (0, int.MaxValue),
        };
        if (Arguments.Count < min || Arguments.Count > max)
            throw new UsageException($"wrong number of arguments for '{Command}'");
        if (Command == "pin" && Reader is not null && string.IsNullOrWhiteSpace(Reader))
            throw new UsageException("--reader needs the full name of a local card reader");
        if (Command == "pin" && Arguments[0] is not ("status" or "change"))
            throw new UsageException("use 'pin status' or 'pin change'");
        if (Out is not null && Command is not ("cert" or "probe"))
            throw new UsageException("--out only applies to 'cert' and 'probe'");
        if (Enveloping && Command != "xades")
            throw new UsageException("--enveloping only applies to 'xades'");
        if (Command == "xades" && !XadesFormats.Contains(Arguments[0], StringComparer.Ordinal))
            throw new UsageException($"format must be one of {string.Join(", ", XadesFormats)}");
        if ((CanStdin || CanPrompt || HandwritingOut != null) &&
            (Command != "card" || CanStdin == CanPrompt || MrzStdin || PinStdin))
            throw new UsageException("Use card with --can-stdin or --can-prompt and optional --photo-out / --handwriting-out.");
        if (Command != "card" && (PhotoOut != null || MrzStdin) || Command == "card" && PinStdin)
            throw new UsageException("Use card [--mrz-stdin] [--photo-out NEW_FILE]. No PIN is needed.");
        if (IsUsbToken)
        {
            if (Command == "pin")
            {
                if (UsesInstalledClient || string.IsNullOrWhiteSpace(Reader) || SigningCertificate is null)
                    throw new UsageException("Use pin with --safenet or --epass2003, --reader NAME and --signing-certificate SHA256.");
                if (Arguments[0] == "status" && PinStdin)
                    throw new UsageException("'pin status' does not use a PIN.");
            }
            else if (string.IsNullOrWhiteSpace(Reader) || Command is not ("cert" or "sign" or "xades" or "sign-hex" or "cms-for-hash"))
                throw new UsageException("Use --epass2003, --safenet, --safenet-client or --cryptomate-client with --reader NAME for cert or signing.");
            if (UsesInstalledClient && !ExperimentalTokens)
                throw new UsageException("Installed clients require explicit --experimental-tokens.");
            if (Command == "cert" && PinStdin)
                throw new UsageException("Reading a token certificate does not use a PIN.");
            if (Command != "cert" && SigningCertificate is null)
                throw new UsageException("USB token signing requires --signing-certificate SHA256.");
        }
        if (RequiresSha256 && Digest == "SHA-1")
            throw new UsageException("This token requires SHA-256.");
        var acceptsFingerprint = Command is "sign" or "xades" || IsUsbToken && Command is ("cert" or "pin" or "sign-hex" or "cms-for-hash");
        if (SigningCertificate is not null &&
            (!acceptsFingerprint || SigningCertificate.Length != 64 || !SigningCertificate.All(Uri.IsHexDigit)))
            throw new UsageException("Use --signing-certificate with a full SHA-256 fingerprint for signing.");
        if (Digest is not null && (Command != "xades" || Digest is not ("SHA-1" or "SHA-256")))
            throw new UsageException("Use --digest SHA-1 or SHA-256 with xades.");
        if (Stamp == null && (StampAt != null || StampAtPage.Count != 0 || StampLanguage != null || StampEmblem != null || StampNoAppName))
            throw new UsageException("The --stamp-… options need --stamp <pages>.");
        if (Command != "sign" && (Stamp != null || Reason != null))
            throw new UsageException("Use --stamp and --reason with sign.");
    }

    private static (string Name, string? Value) SplitOption(string arg)
    {
        var eq = arg.IndexOf('=');
        return eq > 2 && arg.StartsWith("--", StringComparison.Ordinal) ? (arg[..eq], arg[(eq + 1)..]) : (arg, null);
    }

    private static string Next(IReadOnlyList<string> args, ref int i, string name)
    {
        if (i + 1 >= args.Count || args[i + 1].StartsWith("--", StringComparison.Ordinal)) throw new UsageException($"{name} needs a value");
        return args[++i];
    }
}
