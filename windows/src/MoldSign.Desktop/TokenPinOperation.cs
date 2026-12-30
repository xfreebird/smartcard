using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>
/// One change of a native token's user PIN from the app (TOK-18). A PIN saved for the token is deleted before the typed
/// one is sent, so neither a crash nor an unanswered change can leave an old PIN that spends an attempt later.
/// </summary>
public static class TokenPinOperation
{
    private sealed class SavedPinNotDeletedException() : IOException("The saved token PIN could not be deleted.");

    public static bool IsNativeUser(CertificateSummary? certificate) =>
        certificate is { UsesInstalledClient: false, UsesSignaturePin: false } && certificate.IsEPass2003 != certificate.IsIDPrime;

    public static bool IsAvailable(SigningService service, CertificateSummary certificate)
    {
        ArgumentNullException.ThrowIfNull(service);
        return IsNativeUser(certificate) &&
            (certificate.IsIDPrime ? service.SafeNetPinChangeCapability() : service.EPassPinChangeCapability()).IsAvailable;
    }

    /// <summary>The family's own rule for all three fields; null when they can be sent.</summary>
    public static TokenPinInputIssue? Validate(SigningService service, CertificateSummary certificate, string current, string replacement, string repeated)
    {
        ArgumentNullException.ThrowIfNull(service);
        ArgumentNullException.ThrowIfNull(certificate);
        return certificate.IsIDPrime ? service.ValidateSafeNetPinChange(current, replacement, repeated)
            : service.ValidateEPassPinChange(current, replacement, repeated);
    }

    /// <summary>The public counter. No PIN is sent, and a token that does not answer only means that nothing is shown.</summary>
    public static TokenPinRetries? Status(SigningService service, CertificateSummary certificate, string reader)
    {
        ArgumentNullException.ThrowIfNull(service);
        ArgumentNullException.ThrowIfNull(certificate);
        try
        {
            return certificate.IsIDPrime ? service.SafeNetUserPinStatus(reader, certificate.Der) : service.EPassUserPinLimit(reader, certificate.Der);
        }
        catch (Exception error) when (error is not OutOfMemoryException) { return null; }
    }

    /// <summary>
    /// Runs the change once, on a worker thread. <paramref name="certificates"/> are all choices of this insertion: they
    /// share the user PIN, so their saved PINs go too.
    /// </summary>
    public static TokenPinChangeSummary Run(SigningService service, TokenPinStore store, CertificateSummary certificate,
        IEnumerable<CertificateSummary> certificates, string reader, string current, string replacement, string repeated,
        Action<TokenPinChangeStep>? progress = null)
    {
        ArgumentNullException.ThrowIfNull(service);
        ArgumentNullException.ThrowIfNull(store);
        ArgumentNullException.ThrowIfNull(certificate);
        ArgumentNullException.ThrowIfNull(certificates);
        if (!IsNativeUser(certificate)) return new(TokenPinEnd.Stopped);
        bool passedLastCheck = false, deleted = false;

        void Forget(IEnumerable<TokenPinIdentity> identities)
        {
            foreach (var identity in identities.Distinct())
            {
                var had = store.HasPin(identity);
                if (!store.Forget(identity)) throw new SavedPinNotDeletedException();
                deleted |= had;
            }
        }

        void Step(TokenPinChangeStep step)
        {
            // A closing view must never interrupt a change in progress.
            try { progress?.Invoke(step); }
            catch (Exception error) when (error is not OutOfMemoryException) { }
            // The drivers report this step after their last identity check and before the PIN: throwing here sends nothing.
            if (step != TokenPinChangeStep.Changing) return;
            var affected = certificates.Append(certificate).Where(found => IsNativeUser(found) && found.IsIDPrime == certificate.IsIDPrime);
            // The installed SafeNet client asks for the same physical PIN.
            Forget(affected.SelectMany(found => new[] { TokenPinIdentity.FromCertificate(found),
                found.IsIDPrime ? TokenPinIdentity.FromCertificate(found, usesMpassSac: true) : null }).OfType<TokenPinIdentity>());
            if (!service.NativeTokensEnabled) throw new CardException(CardErrorKind.UnsupportedToken, "USB token support is disabled.");
            passedLastCheck = true;
        }

        try
        {
            var insertion = Guid.NewGuid().ToString("N");
            var outcome = certificate.IsIDPrime
                ? service.ChangeSafeNetUserPIN(current, replacement, repeated, reader, certificate.Der, insertion, holderConsent: true, Step)
                : service.ChangeEPassUserPIN(current, replacement, repeated, reader, certificate.Der, insertion, holderConsent: true, Step);
            if (outcome.Result.VaultImpact == TokenPinVaultImpact.InvalidateAffected)
            {
                // Already deleted above. This covers a certificate the wallet had not listed.
                try { Forget(outcome.AffectedAccounts.Select(TokenPinIdentity.Parse).OfType<TokenPinIdentity>()); }
                catch (SavedPinNotDeletedException) { }
            }
            return TokenPinChangeSummary.From(outcome.Result, deleted);
        }
        catch (SavedPinNotDeletedException) { return new(TokenPinEnd.SavedPinNotDeleted, SavedDeleted: deleted); }
        catch (Exception error) when (error is not OutOfMemoryException)
        {
            return TokenPinChangeSummary.From(error, passedLastCheck, deleted);
        }
    }
}

/// <summary>One line of the saved USB tokens: a certificate with a saved PIN, a connected one, or both.</summary>
public sealed record SavedTokenRow(TokenPinIdentity Identity, CertificateSummary? Certificate, bool HasPin, WalletCard? Card)
{
    public bool IsConnected => Card is not null;
    public bool UsesUserPin => Identity is { IsProvider: false, Role: "user" };

    /// <summary>Connected first, then by holder. Installed clients keep their own rows, for deletion only.</summary>
    public static IReadOnlyList<SavedTokenRow> List(IEnumerable<SavedTokenPin> saved, IEnumerable<WalletCard> cards)
    {
        ArgumentNullException.ThrowIfNull(saved);
        ArgumentNullException.ThrowIfNull(cards);
        var connected = cards.Where(card => card.Problem is null)
            .SelectMany(card => (card.Certificates.Count > 0 ? card.Certificates : card.Certificate is { } one ? [one] : []).Select(certificate => (card, certificate)))
            .Select(found => (Identity: TokenPinIdentity.FromCertificate(found.certificate), found.certificate, found.card))
            .Where(found => found.Identity is { IsProvider: false }).ToArray();
        var rows = saved.Select(pin =>
        {
            var live = connected.FirstOrDefault(found => found.Identity == pin.Identity);
            return new SavedTokenRow(pin.Identity, live.certificate ?? pin.Certificate, true, live.card);
        }).ToList();
        rows.AddRange(connected.Where(found => rows.All(row => row.Identity != found.Identity))
            .Select(found => new SavedTokenRow(found.Identity!, found.certificate, false, found.card)));
        return [.. rows.OrderByDescending(row => row.IsConnected).ThenBy(row => row.Certificate?.CommonName ?? "\uFFFF", StringComparer.CurrentCulture)
            .ThenBy(row => row.Identity.Account, StringComparer.Ordinal)];
    }
}
