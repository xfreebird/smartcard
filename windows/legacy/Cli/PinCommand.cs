using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>The CLI's injectable boundary to the shared eID-only PIN service, never a protocol implementation.</summary>
internal interface ICliPinService
{
    CardPinStatus Status(string reader);
    CardPinStatus? Change(string current, string replacement, string reader);
}

internal sealed class CliPinService : ICliPinService
{
    private readonly LegacySigningService _service;
    private readonly Func<LegacyPinVault>? _vault;
    internal CliPinService(CliHost host)
    {
        // The shared PIN service reads and binds the live public certificate on
        // this one exclusive handle before authenticating. No discovery connection,
        // USB provider, saved PIN or process recognition flag is involved.
        _service = host.ServiceFactory?.Invoke() ?? new LegacySigningService(reader => host.Cards.Connect(reader),
            host.Trust ?? new TrustServices(), ChainCertificates.MdqSign, ChainCertificates.MdTrustCa)
        { PinConnect = host.Cards.ConnectIdentity };
        // Only FromConsole opts into real storage. Offline hosts use a synthetic store or none.
        _vault = host.PinVaultFactory;
    }

    public CardPinStatus Status(string reader) => _service.PinStatus(reader);

    public CardPinStatus? Change(string current, string replacement, string reader)
    {
        if (_vault == null || _service.PinVault != null) return _service.ChangePin(current, replacement, reader);
        // Opened for a change only, never for status. The shared flow revokes the desktop's saved PIN and
        // ten-minute trust just before VERIFY and stops there if it cannot. This vault cannot release or
        // store a PIN, and neither the current nor the new one is ever staged in it.
        using var vault = _vault();
        _service.PinVault = vault;
        try { return _service.ChangePin(current, replacement, reader); }
        finally { _service.PinVault = null; }
    }
}

internal static class PinCommand
{
    internal static int Run(CliHost host, CliOptions options)
    {
        string? current = null, replacement = null;
        try
        {
            if (options.Arguments[0] == "change")
            {
                (current, replacement) = Input(host, options);
                // Validate before reader enumeration, certificate reading or any
                // service operation. The shared service checks the same rules again.
                CardPinRules.ValidateChange(current, replacement);
            }
            var reader = CliApp.ResolveReader(host.Cards.ListReaders(withoutConnecting: true), options.Reader, exact: true);
            var service = host.PinServiceFactory?.Invoke() ?? new CliPinService(host);
            if (options.Arguments[0] == "status")
            {
                ShowStatus(host, service.Status(reader), includePuk: true);
                return ExitCodes.Success;
            }
            var status = service.Change(current!, replacement!, reader);
            host.Out.WriteLine("PIN changed.");
            if (status != null) ShowStatus(host, status, includePuk: false);
            return ExitCodes.Success;
        }
        catch (SavedPinRemovalException)
        {
            host.Error.WriteLine("error: Could not revoke the desktop PIN. No PIN command was sent.");
            return ExitCodes.UsageOrUnexpected;
        }
        finally { current = replacement = null; }
    }

    private static (string Current, string Replacement) Input(CliHost host, CliOptions options)
    {
        if (options.PinStdin)
        {
            if (!host.IsInputRedirected()) throw new UsageException("Pipe the current PIN and new PIN on two lines with --pin-stdin.");
            return (PinSource.ReadLine(host.In, 128) ?? "", PinSource.ReadLine(host.In, 128) ?? "");
        }
        string Prompt(string text)
        {
            if (options.Mode == CliMode.Silent || host.IsInputRedirected())
                throw new UsageException("Pipe --pin-stdin or supply both MSIGN_PIN and MSIGN_NEW_PIN.");
            return host.PromptHidden(text) ?? throw new CardException(CardErrorKind.Cancelled,
                "PIN change cancelled. Nothing was sent to the card.");
        }
        var current = host.GetEnvironmentVariable(PinSource.EnvironmentVariable);
        if (string.IsNullOrEmpty(current)) current = Prompt("Current PIN: ");
        var replacement = host.GetEnvironmentVariable(PinSource.NewPinEnvironmentVariable);
        if (string.IsNullOrEmpty(replacement))
        {
            replacement = Prompt("New PIN (8 digits): ");
            if (Prompt("Repeat the new PIN: ") != replacement)
                throw new UsageException("The new PIN was not repeated identically. Nothing was sent to the card.");
        }
        return (current!, replacement!);
    }

    private static void ShowStatus(CliHost host, CardPinStatus status, bool includePuk)
    {
        host.Out.WriteLine($"PIN: {status.TriesLeft} of {status.MaxTries} attempts left{(status.IsBlocked ? " (blocked)" : "")}");
        if (includePuk && status is { PukTriesLeft: { } left, PukMaxTries: { } maximum })
            host.Out.WriteLine($"PUK: {left} of {maximum} attempts left");
    }

    internal static void DescribeFailure(CliHost host, PinChangeException error)
    {
        var role = error.At is { } at ? Name(at) : "card";
        var message = error.Failure switch
        {
            PinChangeFailure.NewPinFormat => "The new PIN must be exactly 8 ASCII digits. Nothing was sent to the card.",
            PinChangeFailure.CurrentPinLength => "Only an 8-character printable ASCII current PIN can be changed here. Nothing was sent to the card.",
            PinChangeFailure.NewPinSameAsCurrent => "The new PIN is the same as the current PIN. Nothing was sent to the card.",
            PinChangeFailure.WrongPin when error.Changed.Count != 0 => "The current PIN was refused after a partial change. No automatic retry.",
            PinChangeFailure.WrongPin => error.RemainingAttempts is { } left
                ? $"Wrong current PIN, {left} attempt(s) remaining. Nothing was changed. No automatic retry."
                : "Wrong current PIN. Nothing was changed. No automatic retry.",
            PinChangeFailure.Blocked => $"The {role} PIN is blocked. The change stopped. No automatic retry.",
            PinChangeFailure.DifferentPin => $"The {role} PIN does not match the current PIN. The change stopped. No automatic retry.",
            PinChangeFailure.OutcomeUnknown => $"The outcome of the {role} PIN change is unknown. No command was retried.",
            PinChangeFailure.Refused => $"The card refused the {role} PIN change. No command was retried.",
            _ => $"The change stopped before the {role} PIN was changed. No command was retried."
        };
        host.Error.WriteLine("error: " + message);
        if (error.Changed.Count > 0)
            host.Error.WriteLine("Already changed on the card: " + string.Join(", ", error.Changed.Select(Name)) +
                " PIN. Run the same change again, with the same current and new PIN, to finish it.");
        if (error.MainPinMayHaveChanged)
            host.Error.WriteLine("The PIN for signing may already be the new one.");
    }

    private static string Name(CardPinReference reference) => reference switch
    {
        CardPinReference.Signature => "signature", CardPinReference.Encryption => "encryption",
        CardPinReference.Main => "main", _ => "unknown"
    };
}
