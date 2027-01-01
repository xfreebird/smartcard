using System.Text;
using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>Process surroundings, injectable for tests.</summary>
internal sealed class CliHost
{
    public required TextReader In { get; init; }
    public required TextWriter Out { get; init; }
    public required TextWriter Error { get; init; }
    public required Func<string, string?> GetEnvironmentVariable { get; init; }
    public required Func<bool> IsInputRedirected { get; init; }
    /// <summary>Shows the prompt and reads a secret WITHOUT echo; null = cancelled.</summary>
    public required Func<string, string?> PromptHidden { get; init; }
    public required ICardAccess Cards { get; init; }
    public TrustServices? Trust { get; init; }

    public static CliHost FromConsole() => new()
    {
        In = Console.In,
        Out = Console.Out,
        Error = Console.Error,
        GetEnvironmentVariable = Environment.GetEnvironmentVariable,
        IsInputRedirected = () => Console.IsInputRedirected,
        PromptHidden = prompt => ReadHidden(prompt, Console.Error, () => Console.ReadKey(intercept: true)), // no echo
        Cards = new WinSCardAccess(),
    };

    /// <summary>Line editor for a secret typed on <paramref name="readKey"/>: Enter ends, Escape (or nothing) cancels.</summary>
    internal static string? ReadHidden(string prompt, TextWriter error, Func<ConsoleKeyInfo> readKey)
    {
        error.Write(prompt);
        var pin = new StringBuilder();
        while (true)
        {
            var key = readKey();
            if (key.Key == ConsoleKey.Enter) break;
            if (key.Key == ConsoleKey.Escape)
            {
                error.WriteLine();
                return null;
            }
            if (key.Key == ConsoleKey.Backspace)
            {
                if (pin.Length > 0) pin.Length--;
                continue;
            }
            if (!char.IsControl(key.KeyChar)) pin.Append(key.KeyChar);
        }
        error.WriteLine();
        return pin.Length == 0 ? null : pin.ToString();
    }
}

/// <summary>spec/cli.md PIN order: --pin-stdin → MSIGN_PIN → interactive prompt without echo. Never from argv.</summary>
internal static class PinSource
{
    public const string EnvironmentVariable = "MSIGN_PIN";
    /// <summary>The new PIN for <c>pin change</c>.</summary>
    public const string NewPinEnvironmentVariable = "MSIGN_NEW_PIN";

    // Fail before connecting when a silent operation could only obtain a PIN interactively.
    public static void CheckSilentInput(CliHost host, CliMode mode, bool pinStdin)
    {
        if (mode == CliMode.Silent && (pinStdin ? !host.IsInputRedirected() :
            string.IsNullOrEmpty(host.GetEnvironmentVariable(EnvironmentVariable))))
            throw new UsageException($"no PIN: use --pin-stdin with a pipe or set {EnvironmentVariable}");
    }

    public static ConsentResult Obtain(CliHost host, CliOptions options, ConsentRequest request)
    {
        if (!options.MatchesFamily(request.Certificate) ||
            (options.SigningCertificate is { } fingerprint &&
             !request.Certificate.Sha256.Equals(fingerprint, StringComparison.OrdinalIgnoreCase)))
            throw new CardException(CardErrorKind.CardChanged, "The card does not match the selected signing certificate.");
        if (options.PinStdin)
        {
            var line = host.In.ReadLine()?.TrimEnd('\r', '\n');
            if (string.IsNullOrEmpty(line)) throw new UsageException("--pin-stdin given but stdin had no PIN line");
            return ConsentResult.WithPin(line);
        }

        if (options.IsUsbToken)
        {
            var prompt = options.EPass2003 ? "ePass2003 PIN: "
                : options.CryptoMateClient ? "ACS CryptoMate64 PIN: "
                : request.Certificate.UsesSignaturePin ? "SafeNet signature PIN: " : "SafeNet user PIN: ";
            var tokenPin = host.PromptHidden(prompt);
            return tokenPin is null ? ConsentResult.Cancelled : ConsentResult.WithPin(tokenPin);
        }
        var fromEnvironment = host.GetEnvironmentVariable(EnvironmentVariable);
        if (!string.IsNullOrEmpty(fromEnvironment)) return ConsentResult.WithPin(fromEnvironment);

        if (options.Mode == CliMode.Silent || host.IsInputRedirected())
            throw new UsageException($"no PIN: stdin is not a terminal; use --pin-stdin or set {EnvironmentVariable}");

        // The card in the reader says which PIN it takes: a Romanian identity card signs with its signing PIN, six
        // digits as issued and as many as twelve characters once its holder changed it.
        var name = request.Certificate.IsRomanianCEI ? "Signing PIN (6-12 characters)" : "PIN QSCD";
        var pin = host.PromptHidden(options.Mode == CliMode.Verbose ? $"{name}: " : $"{name} for {request.Certificate.CommonName}: ");
        return pin is null ? ConsentResult.Cancelled : ConsentResult.WithPin(pin);
    }
}
