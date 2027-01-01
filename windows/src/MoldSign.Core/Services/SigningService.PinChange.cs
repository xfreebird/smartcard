namespace MoldSign.Core;

/// <summary>
/// App-facing facades for the native USB-token user-PIN change adapters (TOK-18). Local reader
/// only; never part of the bridge, MCP, phone link or the unattended service. Each stops
/// categorically on any refusal or loss. Availability is evidence-gated unless the owner override
/// (<see cref="TokenPinChangeAcceptance.OwnerValidating"/>) is set for hardware validation.
/// </summary>
public sealed partial class SigningService
{
    /// <summary>Evidence-gated availability of the native SafeNet md940 user-PIN change on this platform.</summary>
    public TokenPinChangeCapability SafeNetPinChangeCapability()
    {
        var accepted = TokenPinChangeAcceptance.PlatformAccepted;
        if (TokenPinChangeAcceptance.OwnerValidating && accepted)
            return new TokenPinChangeCapability(Array.Empty<TokenPinChangeIssue>(), platformAccepted: true);
        return new TokenPinChangeCapability(TokenPinChangeEvidenceRegistry.Md940UserGateIssues, accepted);
    }

    /// <summary>Local proposal check against the md940 user-role envelope, before a reader is opened.</summary>
    public TokenPinInputIssue? ValidateSafeNetPinChange(string current, string replacement, string confirmation) =>
        TokenPinChangeContract.Validate(current, replacement, confirmation, TokenPinChangeEvidenceRegistry.Md940UserPolicy);

    /// <summary>
    /// Non-consuming public user-PIN status of the native SafeNet IDPrime md940 profile. No PIN is
    /// sent and no attempt is spent. The exact selected user-role certificate must be live.
    /// </summary>
    public TokenPinRetries SafeNetUserPinStatus(string reader, byte[] expectedCertificate) =>
        WithCard(reader, card =>
        {
            if (card.Token is not IDPrimeCard idPrime)
                throw new CardException(CardErrorKind.CardChanged, "Select a SafeNet IDPrime certificate.");
            if (!idPrime.Certificates.Any(der => der.AsSpan().SequenceEqual(expectedCertificate) && !idPrime.UsesSignaturePin(der)))
                throw new CardException(CardErrorKind.CardChanged, "The selected SafeNet user certificate is not live.");
            return idPrime.UserPinStatus();
        }, nativeTokenLocalOnly: true);

    /// <summary>One authenticated holder change of the SafeNet md940 user PIN, behind the full gate.</summary>
    public TokenPinChangeOutcome ChangeSafeNetUserPIN(string current, string replacement, string confirmation, string reader,
        byte[] expectedCertificate, string insertion, bool holderConsent, Action<TokenPinChangeStep>? progress = null)
    {
        // A proposal the token cannot take never opens a reader.
        if (ValidateSafeNetPinChange(current, replacement, confirmation) is { } issue) throw TokenPinChangeStop.Input(issue);
        return RecordPinChange(WithCard(reader, card =>
        {
            if (card.Token is not IDPrimeCard idPrime)
                throw new CardException(CardErrorKind.CardChanged, "Select a SafeNet IDPrime certificate.");
            return idPrime.ChangeUserPIN(current, replacement, confirmation, reader, insertion, expectedCertificate,
                holderConsent, progress: progress, ensureEnabled: EnsureNativeTokens);
        }, nativeTokenLocalOnly: true));
    }

    /// <summary>Evidence-gated availability of the native ePass2003 user-PIN change (COS 40 08 18 and 40 30 18).</summary>
    public TokenPinChangeCapability EPassPinChangeCapability()
    {
        var accepted = TokenPinChangeAcceptance.PlatformAccepted;
        if (TokenPinChangeAcceptance.OwnerValidating && accepted)
            return new TokenPinChangeCapability(Array.Empty<TokenPinChangeIssue>(), platformAccepted: true);
        return new TokenPinChangeCapability(TokenPinChangeEvidenceRegistry.EPass2003UserGateIssues, accepted);
    }

    /// <summary>
    /// Public configured user-PIN maximum of the native ePass2003 profile. The remaining count is
    /// not disclosed by this read; no PIN is sent and no attempt is spent.
    /// </summary>
    public TokenPinRetries EPassUserPinLimit(string reader, byte[] expectedCertificate) =>
        WithCard(reader, card =>
        {
            if (card.Token is not EPass2003Card ePass)
                throw new CardException(CardErrorKind.CardChanged, "Select an ePass2003 certificate.");
            return ePass.ReadUserPinLimit(reader, expectedCertificate, EnsureNativeTokens);
        }, nativeTokenLocalOnly: true);

    /// <summary>Local proposal check against the ePass2003 user-role envelope, before a reader is opened.</summary>
    public TokenPinInputIssue? ValidateEPassPinChange(string current, string replacement, string confirmation) =>
        TokenPinChangeContract.Validate(current, replacement, confirmation, TokenPinChangeEvidenceRegistry.EPass2003UserPolicy);

    /// <summary>One authenticated holder change of the ePass2003 user PIN, behind the full gate.</summary>
    public TokenPinChangeOutcome ChangeEPassUserPIN(string current, string replacement, string confirmation, string reader,
        byte[] expectedCertificate, string insertion, bool holderConsent, Action<TokenPinChangeStep>? progress = null)
    {
        // A proposal the token cannot take never opens a reader.
        if (ValidateEPassPinChange(current, replacement, confirmation) is { } issue) throw TokenPinChangeStop.Input(issue);
        return RecordPinChange(WithCard(reader, card =>
        {
            if (card.Token is not EPass2003Card ePass)
                throw new CardException(CardErrorKind.CardChanged, "Select an ePass2003 certificate.");
            return ePass.ChangeUserPIN(current, replacement, confirmation, reader, insertion, expectedCertificate,
                holderConsent, progress: progress, ensureEnabled: EnsureNativeTokens);
        }, nativeTokenLocalOnly: true));
    }

    private void EnsureNativeTokens()
    {
        if (!NativeTokensEnabled) throw new CardException(CardErrorKind.UnsupportedToken, "USB token support is disabled.");
    }

    /// <summary>The categorical result and the remaining count only: no PIN, account, certificate or reader name.</summary>
    private static TokenPinChangeOutcome RecordPinChange(TokenPinChangeOutcome outcome)
    {
        var log = DiagnosticLog.Shared;
        if (log.IsEnabled)
        {
            var kind = outcome.Result.Kind.ToString();
            log.Record("token.pin.change", ("result", DiagnosticValue.Code(char.ToLowerInvariant(kind[0]) + kind[1..])),
                ("remaining", DiagnosticValue.Int(outcome.Result.Remaining ?? -1)));
        }
        return outcome;
    }
}
