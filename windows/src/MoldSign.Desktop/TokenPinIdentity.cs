using System.Runtime.CompilerServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>A token credential is bound to the complete certificate, credential source and PIN role.</summary>
public sealed record TokenPinIdentity(string Family, string Role, string CertificateSha256)
{
    public string Account => $"token-v1:{Family}:{Role}:{CertificateSha256}";
    public string Product => Family switch { "epass2003" => "ePass2003", "cryptomate-client" => "CryptoMate64", _ => "SafeNet eToken" };
    public string RoleKey => Family == "sac-mpass" ? "Token_MpassSacPinLabel"
        : IsProvider ? "Token_ProviderPinRole" : Role == "signature" ? "Token_SignaturePin" : "Token_UserPin";
    public bool IsProvider => Family is "sac-mpass" or "safenet-client" or "cryptomate-client";

    public static TokenPinIdentity? FromCertificate(CertificateSummary certificate, bool usesMpassSac = false)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        if (usesMpassSac)
            return certificate is { IsIDPrime: true, IsEPass2003: false, UsesInstalledClient: false, UsesSignaturePin: false, Der.Length: > 0 }
                ? new("sac-mpass", "user", certificate.Sha256.ToLowerInvariant()) : null;
        if (certificate.UsesInstalledClient)
            return !certificate.IsIDPrime && !certificate.IsEPass2003 && !certificate.UsesSignaturePin &&
                certificate.IsSafeNetClient != certificate.IsCryptoMateClient && certificate.Der.Length > 0
                ? new(certificate.IsSafeNetClient ? "safenet-client" : "cryptomate-client", "user", certificate.Sha256.ToLowerInvariant()) : null;
        if (certificate.IsEPass2003 == certificate.IsIDPrime ||
            certificate.IsEPass2003 && certificate.UsesSignaturePin || certificate.Der.Length == 0) return null;
        return new(certificate.IsEPass2003 ? "epass2003" : "idprime",
            certificate.UsesSignaturePin ? "signature" : "user", certificate.Sha256.ToLowerInvariant());
    }

    public static TokenPinIdentity? Parse(string account)
    {
        var parts = account.Split(':');
        return parts is ["token-v1", "epass2003" or "idprime" or "sac-mpass" or "safenet-client" or "cryptomate-client", "user" or "signature", var digest] &&
            !(parts[1] != "idprime" && parts[2] == "signature") && digest.Length == 64 &&
            digest.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f')
            ? new(parts[1], parts[2], digest) : null;
    }
}

/// <summary>Public token metadata for managing saved PINs. Never feeds the eID or phone card selector.</summary>
public sealed record SavedTokenPin(TokenPinIdentity Identity, CertificateSummary? Certificate);

internal sealed record TokenPinSnapshot(string Epoch, string AccountRevision);

public sealed class TokenPinStore(string folder, IPinVault pins)
{
    private sealed record Metadata(string Account, byte[] Certificate);

    public IReadOnlyList<SavedTokenPin> List() => pins.SavedCards()
        .Select(TokenPinIdentity.Parse).OfType<TokenPinIdentity>()
        .Select(identity => new SavedTokenPin(identity, Read(identity))).ToArray();

    /// <summary>Whether a PIN is kept for the account. Unknown counts as kept, so that it is deleted.</summary>
    public bool HasPin(TokenPinIdentity identity)
    {
        ArgumentNullException.ThrowIfNull(identity);
        try { return pins.Contains(identity.Account); }
        catch (Exception error) when (error is not OutOfMemoryException) { return true; }
    }

    public bool Remember(CertificateSummary certificate, TokenPinIdentity? credential = null)
    {
        var identity = credential ?? TokenPinIdentity.FromCertificate(certificate);
        if (identity is null || TokenPinIdentity.FromCertificate(certificate, identity.Family == "sac-mpass") != identity ||
            SavedCards.CertificateId(certificate.Der) is null) return false;
        var path = PathFor(identity);
        var temporary = path + "." + Guid.NewGuid().ToString("N");
        try
        {
            Directory.CreateDirectory(folder);
            File.WriteAllText(temporary, JsonSerializer.Serialize(new Metadata(identity.Account, certificate.Der)));
            File.Move(temporary, path, overwrite: true);
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
        finally { try { File.Delete(temporary); } catch (IOException) { } }
    }

    public bool Forget(TokenPinIdentity identity)
    {
        try
        {
            using var epoch = OpenEpoch();
            using var revision = OpenRevision(identity);
            RotateRevision(revision);
            pins.Delete(identity.Account);
            if (pins.Contains(identity.Account)) return false;
            File.Delete(PathFor(identity));
            File.Delete(PathFor(identity) + ".invalid");
            return true;
        }
        catch (Exception) { return false; }
    }

    /// <summary>Revoke pending remembers before the explicit all-PIN deletion. No PIN is opened.</summary>
    public bool RevokePending()
    {
        try
        {
            using var epoch = OpenEpoch();
            RotateRevision(epoch);
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>Rotate the global authority and delete credentials before another prompt can start.</summary>
    public bool ForgetAll()
    {
        try
        {
            using var epoch = OpenEpoch();
            RotateRevision(epoch);
            pins.DeleteAll();
            if (pins.SavedCards().Count != 0) return false;
            foreach (var path in Directory.EnumerateFiles(folder, "*.json")) File.Delete(path);
            return true;
        }
        catch (Exception) { return false; }
    }

    internal TokenPinSnapshot? Capture(TokenPinIdentity identity)
    {
        try
        {
            using var epoch = OpenEpoch();
            if (epoch.Length == 0) RotateRevision(epoch);
            using var revision = OpenRevision(identity);
            if (revision.Length == 0) RotateRevision(revision);
            return ReadRevision(epoch) is { } all && ReadRevision(revision) is { } account
                ? new(all, account) : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return null; }
    }

    internal bool IsCurrent(TokenPinIdentity identity, TokenPinSnapshot? snapshot) => ConfirmSave(identity, snapshot, () => { });

    internal bool ConfirmSave(TokenPinIdentity identity, TokenPinSnapshot? expected, Action save)
    {
        if (expected is null) return false;
        try
        {
            using var epoch = OpenEpoch();
            if (ReadRevision(epoch) != expected.Epoch) return false;
            using var revision = OpenRevision(identity);
            if (ReadRevision(revision) != expected.AccountRevision) return false;
            save();
            return true;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    private FileStream OpenEpoch()
    {
        Directory.CreateDirectory(folder);
        return new FileStream(Path.Combine(folder, "credential-authority.epoch"), FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    private FileStream OpenRevision(TokenPinIdentity identity)
    {
        Directory.CreateDirectory(folder);
        return new FileStream(PathFor(identity) + ".rev", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    private static string? ReadRevision(FileStream revision)
    {
        if (revision.Length != 32) return null;
        revision.Position = 0;
        var bytes = new byte[32];
        revision.ReadExactly(bytes);
        return bytes.All(value => value is >= (byte)'0' and <= (byte)'9' or >= (byte)'a' and <= (byte)'f')
            ? Encoding.ASCII.GetString(bytes) : null;
    }

    private static void RotateRevision(FileStream revision)
    {
        revision.Position = 0;
        revision.Write(Encoding.ASCII.GetBytes(Guid.NewGuid().ToString("N")));
        revision.SetLength(32);
        revision.Flush(flushToDisk: true);
    }

    public bool CanLoad(TokenPinIdentity identity)
    {
        try { File.GetAttributes(PathFor(identity) + ".invalid"); return false; }
        catch (FileNotFoundException) { return true; }
        catch (DirectoryNotFoundException) { return true; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
    }

    internal void Invalidate(TokenPinIdentity identity)
    {
        using var epoch = OpenEpoch();
        using var revision = OpenRevision(identity);
        RotateRevision(revision);
        WriteInvalid(identity);
    }

    private void WriteInvalid(TokenPinIdentity identity)
    {
        Directory.CreateDirectory(folder);
        File.WriteAllText(PathFor(identity) + ".invalid", "PIN outcome requires manual confirmation.");
    }

    internal void Confirm(TokenPinIdentity identity) => File.Delete(PathFor(identity) + ".invalid");

    internal void DiscardPendingSave(TokenPinIdentity identity)
    {
        WriteInvalid(identity); // The caller already owns the epoch and account revision locks.
        File.Delete(PathFor(identity));
    }

    private CertificateSummary? Read(TokenPinIdentity identity)
    {
        try
        {
            using var stream = File.OpenRead(PathFor(identity));
            if (stream.Length is 0 or > 32 * 1024) return null;
            var metadata = JsonSerializer.Deserialize<Metadata>(stream);
            if (metadata?.Account != identity.Account || metadata.Certificate is not { Length: > 0 and <= 16 * 1024 } der ||
                SavedCards.CertificateId(der) is null) return null;
            var certificate = CertificateSummary.FromDer(der) with
            {
                IsEPass2003 = identity.Family == "epass2003", IsIDPrime = identity.Family == "idprime",
                IsSafeNetClient = identity.Family == "safenet-client", IsCryptoMateClient = identity.Family == "cryptomate-client",
                UsesSignaturePin = identity.Role == "signature",
            };
            if (identity.Family == "sac-mpass") certificate = certificate with { IsIDPrime = true };
            return TokenPinIdentity.FromCertificate(certificate, identity.Family == "sac-mpass") == identity ? certificate : null;
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or JsonException or CryptographicException) { return null; }
    }

    private string PathFor(TokenPinIdentity identity) => Path.Combine(folder,
        Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(identity.Account))) + ".json");
}

/// <summary>One immutable request authority, captured before PIN or Windows Hello UI is opened.</summary>
public sealed class TokenPinApproval
{
    private readonly TokenPinSession _owner;
    internal CertificateSummary Selected { get; }
    internal TokenPinIdentity Identity { get; }
    internal TokenPinSnapshot? Snapshot { get; }
    internal CancellationToken Cancellation { get; }
    private CancellationToken OperationCancellation { get; }
    private CancellationToken ShutdownCancellation { get; }
    internal bool IsCancelled => Cancellation.IsCancellationRequested || OperationCancellation.IsCancellationRequested ||
        ShutdownCancellation.IsCancellationRequested;
    internal TokenPinApproval(TokenPinSession owner, CertificateSummary selected, TokenPinIdentity identity,
        TokenPinSnapshot? snapshot, CancellationToken cancellation, CancellationToken operationCancellation,
        CancellationToken shutdownCancellation)
    {
        _owner = owner; Selected = selected; Identity = identity; Snapshot = snapshot; Cancellation = cancellation;
        OperationCancellation = operationCancellation; ShutdownCancellation = shutdownCancellation;
    }
    public bool IsCurrent => _owner.IsCurrent(this);
    public ConsentResult Approve(string pin, bool remember) => _owner.Approve(this, pin, remember);
    public Task<ConsentResult> ReuseSavedAsync(string reason, Func<CancellationToken, Task<bool>> review) =>
        _owner.ReuseSavedAsync(this, reason, review);
}

/// <summary>A staged save only becomes a credential after a signature verifies for that exact selection.</summary>
public sealed class TokenPinSession(IPinVault pins, TokenPinStore metadata)
{
    private readonly HashSet<string> _invalidated = [];

    public bool CanLoad(CertificateSummary certificate, bool usesMpassSac = false)
    {
        if (TokenPinIdentity.FromCertificate(certificate, usesMpassSac) is not { } identity) return false;
        lock (_invalidated) return !_invalidated.Contains(identity.Account) && metadata.CanLoad(identity);
    }

    public bool HasSaved(CertificateSummary certificate, bool usesMpassSac = false) => TokenPinIdentity.FromCertificate(certificate, usesMpassSac) is { } identity &&
        CanLoad(certificate, usesMpassSac) && pins.Contains(identity.Account);

    public TokenPinApproval BeginApproval(CertificateSummary certificate, CancellationToken cancellation = default,
        CancellationToken operationCancellation = default, CancellationToken shutdownCancellation = default, bool usesMpassSac = false)
    {
        var identity = TokenPinIdentity.FromCertificate(certificate, usesMpassSac)
            ?? throw new ArgumentException("Only supported token credentials can be saved.", nameof(certificate));
        var selected = certificate with { Der = (byte[])certificate.Der.Clone() };
        // Keep the operation/shutdown tokens themselves: the UI's linked timeout source is disposed after consent returns.
        return new(this, selected, identity, cancellation.IsCancellationRequested ? null : metadata.Capture(identity),
            cancellation, operationCancellation, shutdownCancellation);
    }

    internal bool IsCurrent(TokenPinApproval approval) => !approval.IsCancelled &&
        metadata.IsCurrent(approval.Identity, approval.Snapshot);

    internal async Task<ConsentResult> ReuseSavedAsync(TokenPinApproval approval, string reason,
        Func<CancellationToken, Task<bool>> review)
    {
        ArgumentNullException.ThrowIfNull(review);
        var mpass = approval.Identity.Family == "sac-mpass";
        if (!IsCurrent(approval) || !HasSaved(approval.Selected, mpass)) return ConsentResult.Cancelled;
        // Document/origin consent precedes protected credential lookup, including every fresh website approval.
        if (!await review(approval.Cancellation) || !IsCurrent(approval) || !HasSaved(approval.Selected, mpass)) return ConsentResult.Cancelled;
        var pin = await pins.LoadAsync(approval.Identity.Account, reason);
        return pin is null || !IsCurrent(approval) || !HasSaved(approval.Selected, mpass)
            ? ConsentResult.Cancelled : Approve(approval, pin, remember: true);
    }

    /// <summary>
    /// Keeps a PIN the token itself has just confirmed, after its holder asked for it on the result of a PIN change.
    /// The protected vault is the one every verified signature uses.
    /// </summary>
    public bool SaveConfirmed(CertificateSummary certificate, string pin)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        ArgumentException.ThrowIfNullOrEmpty(pin);
        if (TokenPinIdentity.FromCertificate(certificate) is not { IsProvider: false }) return false;
        try { return Commit(BeginApproval(certificate), pin) && HasSaved(certificate); }
        catch (Exception error) when (error is not OutOfMemoryException) { return false; }
    }

    /// <summary>"Change saved PIN" for a native token, connected or not. Null when no PIN is saved for exactly this account.</summary>
    public SavedPinReplacement? BeginReplacement(TokenPinIdentity identity, Func<bool> ready)
    {
        ArgumentNullException.ThrowIfNull(identity);
        ArgumentNullException.ThrowIfNull(ready);
        // Client and provider credentials are saved only by their own verified signature.
        if (identity.IsProvider || TokenPinIdentity.Parse(identity.Account) != identity) return null;
        var snapshot = metadata.Capture(identity);
        // A deletion since the form opened changes the revision, also when another PIN was saved after it.
        var form = new SavedPinReplacement(SavedPinReplacement.KindOf(identity),
            () => pins.Contains(identity.Account) && metadata.IsCurrent(identity, snapshot), pin => Replace(identity, snapshot, pin), ready);
        return form.IsAvailable ? form : null;
    }

    private bool Replace(TokenPinIdentity identity, TokenPinSnapshot? snapshot, string pin)
    {
        var written = false;
        var done = metadata.ConfirmSave(identity, snapshot, () =>
        {
            if (!pins.Contains(identity.Account)) return;
            pins.Save(pin, identity.Account);
            // What an earlier signature said was about the old PIN.
            metadata.Confirm(identity);
            written = pins.Contains(identity.Account);
        });
        if (!done || !written) return false;
        lock (_invalidated) _invalidated.Remove(identity.Account);
        return true;
    }

    private bool Commit(TokenPinApproval approval, string pin)
    {
        if (approval.IsCancelled) return false;
        var identity = approval.Identity;
        var committed = new StrongBox<bool>(); // set while the revision files are held
        void DiscardIfCancelled()
        {
            lock (_invalidated) _invalidated.Add(identity.Account);
            try { metadata.DiscardPendingSave(identity); }
            finally { pins.Delete(identity.Account); }
        }
        metadata.ConfirmSave(identity, approval.Snapshot, () =>
        {
            if (approval.IsCancelled) throw new OperationCanceledException();
            pins.Save(pin, identity.Account);
            if (approval.IsCancelled) { DiscardIfCancelled(); return; }
            metadata.Remember(approval.Selected, identity);
            if (approval.IsCancelled) { DiscardIfCancelled(); return; }
            metadata.Confirm(identity);
            if (approval.IsCancelled) { DiscardIfCancelled(); return; }
            committed.Value = true;
        });
        if (committed.Value) lock (_invalidated) _invalidated.Remove(identity.Account);
        return committed.Value;
    }

    internal ConsentResult Approve(TokenPinApproval approval, string pin, bool remember)
    {
        if (!IsCurrent(approval)) return ConsentResult.Cancelled;
        var selected = approval.Selected;
        var identity = approval.Identity;
        return ConsentResult.WithTokenPin(pin, outcome =>
        {
            selected.EnsureSameCard(outcome.Certificate);
            if (!outcome.Succeeded)
            {
                if (outcome.PinMayHaveBeenSent)
                {
                    lock (_invalidated) _invalidated.Add(identity.Account);
                    try { metadata.Invalidate(identity); }
                    finally { pins.Delete(identity.Account); }
                }
                return;
            }
            if (remember) Commit(approval, pin);
        }, () => IsCurrent(approval));
    }
}
