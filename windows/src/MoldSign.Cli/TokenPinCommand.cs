using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>
/// spec/cli.md "PIN change", the user PIN of a native USB token. Prompts, texts and exit codes only: the caller
/// supplies the shared service. The Windows 7 CLI compiles this file too. MSIGN_PIN and MSIGN_NEW_PIN are never read.
/// </summary>
internal static class TokenPinCommand
{
    internal static string Label(CliOptions options) => options.SafeNet ? "SafeNet" : "ePass2003";

    internal static UsageException NoCertificate(CliOptions options) =>
        new($"No live {Label(options)} user-PIN certificate matches --signing-certificate.");

    internal static int ShowStatus(CliHost host, CliOptions options, TokenPinRetries retries)
    {
        host.Out.WriteLine(options.SafeNet
            ? retries is { Meaning: TokenPinCounterMeaning.Remaining, Value: { } left }
                ? $"SafeNet user PIN: {left} attempts left{(left == 0 ? " (blocked)" : "")}"
                : "SafeNet user PIN: remaining attempts not disclosed"
            : retries.Maximum is { } maximum
                ? $"ePass2003 user PIN: configured maximum {maximum}; remaining attempts not disclosed"
                : "ePass2003 user PIN: limit not disclosed");
        return ExitCodes.Success;
    }

    internal static int Change(CliHost host, CliOptions options, TokenPinChangeCapability capability,
        Func<string, string, string, TokenPinInputIssue?> validate,
        Func<string, string, string, TokenPinChangeOutcome> change)
    {
        var label = Label(options);
        if (!capability.IsAvailable)
            throw new UsageException($"{label} PIN change is not enabled on this platform ({capability.Reason}). " +
                "Use the issuer-approved manager and remove affected saved PINs.");
        if (!options.PinStdin)
        {
            host.Error.WriteLine("This changes the user PIN for every certificate using it on this token. " +
                "Remove affected saved PINs on every device afterwards.");
            host.Error.Write("Continue? [y/N] ");
            if (!string.Equals(host.In.ReadLine()?.Trim(), "y", StringComparison.OrdinalIgnoreCase))
            {
                host.Error.WriteLine("Cancelled. Nothing was sent to the token.");
                return ExitCodes.UsageOrUnexpected;
            }
        }

        string Read(string prompt) => options.PinStdin
            ? host.In.ReadLine()?.TrimEnd('\r', '\n') ?? ""
            : host.PromptHidden(prompt) ?? throw new CardException(CardErrorKind.Cancelled, "cancelled; nothing was sent to the token");
        var current = Read($"Current {label} user PIN: ");
        var replacement = Read($"New {label} user PIN (8-16 digits): ");
        var confirmation = Read("Repeat the new PIN: ");
        // Checked before a reader is opened for the change: a proposal the token cannot take is never sent.
        if (validate(current, replacement, confirmation) is { } issue) throw Refused(label, issue);
        try { return Finish(host, change(current, replacement, confirmation)); }
        catch (TokenPinChangeStop stop) { return Stopped(host, label, stop); }
    }

    private static UsageException Refused(string label, TokenPinInputIssue issue) =>
        new($"{label} PIN proposal refused: {Id(issue.ToString())}. Nothing was sent to the token.");

    private static int Finish(CliHost host, TokenPinChangeOutcome outcome)
    {
        var result = outcome.Result;
        switch (result.Kind)
        {
            case TokenPinChangeResultKind.Changed or TokenPinChangeResultKind.ChangedPostcheckUnavailable:
                host.Out.WriteLine("PIN changed.");
                if (result.Kind == TokenPinChangeResultKind.ChangedPostcheckUnavailable)
                    host.Out.WriteLine("Note: the token did not answer the public post-change status read.");
                if (outcome.AffectedAccounts.Count > 0)
                    host.Out.WriteLine("Remove saved PINs for this token's user role on every device before signing again.");
                return ExitCodes.Success;
            case TokenPinChangeResultKind.WrongCurrent:
                host.Error.WriteLine($"error: wrong current PIN, {result.Remaining?.ToString() ?? "unknown"} attempts remaining; nothing was changed");
                return ExitCodes.WrongPin;
            case TokenPinChangeResultKind.Blocked:
                host.Error.WriteLine("error: the user PIN is blocked; nothing was changed");
                return ExitCodes.PinBlocked;
            case TokenPinChangeResultKind.ChangeOutcomeUnknown or TokenPinChangeResultKind.AuthenticationUnknown:
                host.Error.WriteLine("error: the change outcome is unknown; the PIN may have changed. Stop and check the token " +
                    "with the issuer before another attempt. Remove affected saved PINs.");
                return ExitCodes.PinChangeIncomplete;
            case TokenPinChangeResultKind.PolicyRefusedUnchanged:
                host.Error.WriteLine("error: the token refused the new PIN policy; nothing was changed");
                return ExitCodes.UsageOrUnexpected;
            default:
                host.Error.WriteLine("error: the change stopped before the PIN was changed");
                return ExitCodes.UsageOrUnexpected;
        }
    }

    private static int Stopped(CliHost host, string label, TokenPinChangeStop stop)
    {
        host.Error.WriteLine("error: " + stop.Kind switch
        {
            TokenPinChangeStopKind.Input => $"{label} PIN proposal refused: {Id(stop.InputIssue?.ToString() ?? "input")}. Nothing was sent to the token.",
            TokenPinChangeStopKind.Preparation => $"{label} PIN change evidence gate: {string.Join(", ", stop.Issues.Select(i => Id(i.ToString())))}. Nothing was sent.",
            TokenPinChangeStopKind.RetryBudgetUnsafe => $"too few remaining attempts ({stop.Remaining?.ToString() ?? "unknown"}); nothing was sent",
            TokenPinChangeStopKind.StatusUnknown => "the token did not disclose a safe remaining count; nothing was sent",
            TokenPinChangeStopKind.ConsentRequired => "holder consent is required; nothing was sent",
            _ => $"The selected {label} token, reader or profile does not support this user-PIN change. Nothing was sent.",
        });
        return ExitCodes.UsageOrUnexpected;
    }

    /// <summary>The camelCase identifier every core prints.</summary>
    private static string Id(string name) => char.ToLowerInvariant(name[0]) + name.Substring(1);
}
