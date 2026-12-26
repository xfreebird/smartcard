using System.Text;
using MoldSign.Core;

namespace MoldSign.Cli;

internal interface ICardAccess
{
    IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false);
    ICardTransport Connect(string? readerName);
    ICardTransport ConnectIdentity(string? readerName);
}

internal sealed class WinSCardAccess : ICardAccess
{
    public IReadOnlyList<SmartCardReaderInfo> ListReaders(bool withoutConnecting = false)
    {
        if (!CliCompatibility.Windows) throw new CardException(CardErrorKind.NoReader, "PC/SC transport is only available on Windows.");
        if (withoutConnecting)
            return WinSCardTransport.GetReaderStates()
                .Select(state => new SmartCardReaderInfo(state.Name, state.CardPresent)).ToArray();
        return WinSCardTransport.ListReadersWithCardPresence();
    }
    public ICardTransport Connect(string? readerName)
    {
        if (!CliCompatibility.Windows) throw new CardException(CardErrorKind.NoReader, "PC/SC transport is only available on Windows.");
        return WinSCardTransport.Connect(new WinSCardOptions { ReaderName = readerName });
    }
    public ICardTransport ConnectIdentity(string? readerName)
    {
        if (!CliCompatibility.Windows) throw new CardException(CardErrorKind.NoReader, "PC/SC transport is only available on Windows.");
        return WinSCardTransport.Connect(new WinSCardOptions
        {
            // IdentityCommand already resolved one reader. WinSCardTransport
            // requires that exact name to still exist and never changes readers.
            ReaderName = readerName, Exclusive = true
        });
    }
}

/// <summary>Injectable process environment. No desktop profile, phone or saved PIN is loaded.</summary>
internal sealed class CliHost
{
    public required TextReader In { get; init; }
    public required TextWriter Out { get; init; }
    public required TextWriter Error { get; init; }
    public required Func<string, string?> GetEnvironmentVariable { get; init; }
    public required Func<bool> IsInputRedirected { get; init; }
    public required Func<string, string?> PromptHidden { get; init; }
    public required ICardAccess Cards { get; init; }
    public TrustServices? Trust { get; init; }
    internal Func<LegacySigningService>? ServiceFactory { get; init; }
    internal Func<ICliPinService>? PinServiceFactory { get; init; }
    // The storage "pin change" revokes before VERIFY. Offline hosts inject a synthetic folder, or nothing at all.
    internal Func<LegacyPinVault>? PinVaultFactory { get; init; }

    public static CliHost FromConsole() => new()
    {
        In = Console.In, Out = Console.Out, Error = Console.Error,
        GetEnvironmentVariable = Environment.GetEnvironmentVariable,
        IsInputRedirected = () => Console.IsInputRedirected,
        PromptHidden = prompt => ReadHidden(prompt, Console.Error, () => Console.ReadKey(true)),
        Cards = new WinSCardAccess(),
        PinVaultFactory = CliCompatibility.Windows ? LegacyPinVault.RevocationOnly : null
    };

    internal static string? ReadHidden(string prompt, TextWriter error, Func<ConsoleKeyInfo> readKey)
    {
        error.Write(prompt);
        var text = new StringBuilder();
        while (true)
        {
            var key = readKey();
            if (key.Key == ConsoleKey.Enter) break;
            if (key.Key == ConsoleKey.Escape) { error.WriteLine(); return null; }
            if (key.Key == ConsoleKey.Backspace) { if (text.Length > 0) text.Length--; continue; }
            if (!char.IsControl(key.KeyChar) && text.Length < 4096) text.Append(key.KeyChar);
        }
        error.WriteLine();
        return text.Length == 0 ? null : text.ToString();
    }
}

internal static class PinSource
{
    internal const string EnvironmentVariable = "MSIGN_PIN";
    internal const string NewPinEnvironmentVariable = "MSIGN_NEW_PIN";

    public static void CheckSilentInput(CliHost host, CliMode mode, bool pinStdin)
    {
        if (pinStdin && mode == CliMode.Silent && !host.IsInputRedirected())
            throw new UsageException("Silent PIN input must be redirected.");
        if (mode == CliMode.Silent && !pinStdin && string.IsNullOrEmpty(host.GetEnvironmentVariable(EnvironmentVariable)))
            throw new UsageException("No PIN supplied. Pipe --pin-stdin or set MSIGN_PIN for an eID.");
    }

    public static string? Obtain(CliHost host, CliOptions options, LegacyCertificate current)
    {
        if (!options.MatchesFamily(current) || options.SigningCertificate is { } fingerprint &&
            !current.Sha256.Equals(fingerprint, StringComparison.OrdinalIgnoreCase))
            throw new CardException(CardErrorKind.CardChanged, "Signing identity changed.");
        string? pin;
        if (options.PinStdin)
        {
            if (!host.IsInputRedirected()) throw new UsageException("Pipe the PIN with --pin-stdin.");
            pin = ReadLine(host.In, 128);
            if (string.IsNullOrEmpty(pin)) throw new UsageException("No PIN line was supplied.");
        }
        else if (options.IsUsbToken)
        {
            if (options.Mode == CliMode.Silent || host.IsInputRedirected())
                throw new UsageException("Use redirected --pin-stdin for a token.");
            pin = host.PromptHidden(current.UsesSignaturePin ? "Signature PIN: " :
                current.Family is TokenFamily.SafeNetJava ? "SafeNet token password: " : "Token PIN: ");
        }
        else
        {
            pin = host.GetEnvironmentVariable(EnvironmentVariable);
            if (string.IsNullOrEmpty(pin))
            {
                if (options.Mode == CliMode.Silent || host.IsInputRedirected())
                    throw new UsageException("No PIN supplied. Use --pin-stdin or MSIGN_PIN.");
                pin = host.PromptHidden("PIN QSCD: ");
            }
        }
        if (pin != null && !current.IsValidPin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid PIN format. No PIN command was sent.");
        return pin;
    }

    internal static string? ReadLine(TextReader source, int limit)
    {
        var buffer = new StringBuilder();
        while (true)
        {
            var c = source.Read();
            if (c < 0 || c == '\n') break;
            if (c == '\r')
            {
                if (source.Peek() == '\n') source.Read();
                break;
            }
            if (buffer.Length == limit) throw new UsageException("Secret input exceeds its size limit.");
            buffer.Append((char)c);
        }
        return buffer.Length == 0 ? null : buffer.ToString();
    }
}
