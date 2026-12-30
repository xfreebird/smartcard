namespace MoldSign.Core;

/// <summary>
/// The user PIN of a native USB token (TOK-18), over the same card drivers as the modern app. A local reader and an
/// explicit holder request only: never the browser bridge, MCP or the phone link.
/// </summary>
public sealed partial class LegacySigningService
{
    public static bool CanManageTokenPin(LegacyCertificate? selected) =>
        selected is { Family: TokenFamily.EPass2003 or TokenFamily.IdPrime, UsesSignaturePin: false, UsesMpassSacPin: false };

    public static TokenPinChangeCapability TokenPinCapability(LegacyCertificate selected)
    {
        RequireTokenPin(selected);
        var accepted = TokenPinChangeAcceptance.PlatformAccepted;
        if (TokenPinChangeAcceptance.OwnerValidating && accepted)
            return new TokenPinChangeCapability(Array.Empty<TokenPinChangeIssue>(), platformAccepted: true);
        return new TokenPinChangeCapability(selected.Family == TokenFamily.IdPrime
            ? TokenPinChangeEvidenceRegistry.Md940UserGateIssues : TokenPinChangeEvidenceRegistry.EPass2003UserGateIssues, accepted);
    }

    /// <summary>Local proposal check, before a reader is opened.</summary>
    public static TokenPinInputIssue? ValidateTokenPinChange(LegacyCertificate selected, string current, string replacement,
        string confirmation)
    {
        RequireTokenPin(selected);
        return TokenPinChangeContract.Validate(current, replacement, confirmation, selected.Family == TokenFamily.IdPrime
            ? TokenPinChangeEvidenceRegistry.Md940UserPolicy : TokenPinChangeEvidenceRegistry.EPass2003UserPolicy);
    }

    /// <summary>
    /// SafeNet: the remaining attempts. ePass2003: the configured maximum only. No PIN is sent and no attempt is spent.
    /// </summary>
    public TokenPinRetries TokenPinStatus(LegacyCertificate selected, CancellationToken cancellation = default)
    {
        RequireTokenPin(selected);
        return WithReader(selected.Reader, selected, (choices, _, token) =>
        {
            Live(choices, token, selected);
            return token switch
            {
                IDPrimeCard prime => prime.UserPinStatus(),
                EPass2003Card ePass => ePass.ReadUserPinLimit(selected.Reader, selected.CopyDer(), () => RequireEnabled(selected.Family)),
                _ => throw Changed()
            };
        }, cancellation);
    }

    /// <summary>
    /// One holder change with one attempt. Saved PINs of the token's user role are removed just before the current PIN
    /// is sent, which also covers a process exit or an unanswered change; without that removal nothing is sent.
    /// </summary>
    public TokenPinChangeOutcome ChangeTokenPin(string current, string replacement, string confirmation, LegacyCertificate selected,
        bool holderConsent, Action<TokenPinChangeStep>? progress = null, CancellationToken cancellation = default,
        Action? sending = null)
    {
        if (ValidateTokenPinChange(selected, current, replacement, confirmation) is { } issue) throw TokenPinChangeStop.Input(issue);
        return WithReader(selected.Reader, selected, (choices, _, token) =>
        {
            Live(choices, token, selected);
            var vault = PinVault;
            void Enabled()
            {
                cancellation.ThrowIfCancellationRequested();
                RequireEnabled(selected.Family);
            }
            void Step(TokenPinChangeStep step)
            {
                // A view closing or a failed progress callback must never interrupt a change in progress.
                try { progress?.Invoke(step); }
                catch (Exception error) when (error is not OutOfMemoryException) { }
                // The drivers report this step after their last identity check and before the secret.
                if (step != TokenPinChangeStep.Changing) return;
                if (vault is { Available: false }) throw new SavedPinRemovalException();
                foreach (var affected in vault == null ? [] : choices.Where(CanManageTokenPin))
                {
                    vault!.ClearTrust(affected);
                    if (!vault.Forget(affected)) throw new SavedPinRemovalException();
                    // The installed SafeNet client asks for the same physical PIN: its saved copy would spend an attempt.
                    if (affected.Family == TokenFamily.IdPrime && !vault.Forget(affected.ForMpassCredential()))
                        throw new SavedPinRemovalException();
                }
                Enabled();
                sending?.Invoke();
            }

            var der = selected.CopyDer();
            var insertion = Guid.NewGuid().ToString();
            return token switch
            {
                IDPrimeCard prime => prime.ChangeUserPIN(current, replacement, confirmation, selected.Reader, insertion, der,
                    holderConsent, progress: Step, ensureEnabled: Enabled),
                EPass2003Card ePass => ePass.ChangeUserPIN(current, replacement, confirmation, selected.Reader, insertion, der,
                    holderConsent, progress: Step, ensureEnabled: Enabled),
                _ => throw Changed()
            };
        }, cancellation);
    }

    /// <summary><see cref="ChangeTokenPin"/> for the app: every ending becomes one summary without a PIN.</summary>
    public MoldSign.Desktop.TokenPinChangeSummary RunTokenPinChange(string current, string replacement, string confirmation,
        LegacyCertificate selected, Action<TokenPinChangeStep>? progress = null, CancellationToken cancellation = default)
    {
        var mayHaveBeenSent = false;
        var saved = PinVault?.HasRecord(selected) == true;
        bool Deleted() => saved && PinVault?.HasRecord(selected) == false;
        try
        {
            var outcome = ChangeTokenPin(current, replacement, confirmation, selected, holderConsent: true, progress, cancellation,
                () => mayHaveBeenSent = true);
            return MoldSign.Desktop.TokenPinChangeSummary.From(outcome.Result, Deleted());
        }
        catch (SavedPinRemovalException) { return new(MoldSign.Desktop.TokenPinEnd.SavedPinNotDeleted); }
        catch (Exception error) when (error is not OutOfMemoryException)
        {
            return MoldSign.Desktop.TokenPinChangeSummary.From(error, mayHaveBeenSent, Deleted());
        }
    }

    /// <summary>Keeps a PIN the token has just confirmed, after its holder asked for it on the result of a change.</summary>
    public bool SaveConfirmedTokenPin(LegacyCertificate selected, string pin)
    {
        RequireTokenPin(selected);
        ArgumentNullException.ThrowIfNull(pin);
        return PinVault is { } vault && vault.BeginApproval(selected)?.Stage(pin, remember: true) == true &&
            vault.Confirm(selected, pin) && vault.HasSaved(selected);
    }

    private static void RequireTokenPin(LegacyCertificate selected)
    {
        ArgumentNullException.ThrowIfNull(selected);
        if (!CanManageTokenPin(selected)) throw Unsupported();
    }

    private static void Live(IReadOnlyList<LegacyCertificate> choices, IUsbSigningToken? token, LegacyCertificate selected)
    {
        var der = selected.CopyDer();
        if (choices.SingleOrDefault(c => c.MatchesDer(der)) is not { } live || live.Family != selected.Family ||
            live.UsesSignaturePin || !selected.SameDevice(token)) throw Changed();
    }
}
