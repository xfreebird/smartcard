using System.Diagnostics;
using System.Security;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

/// <summary>Public metadata about an account-sealed PIN. This object never contains the PIN.</summary>
public sealed record LegacySavedPin(string Account, string Sha256, TokenFamily? Family,
    LegacyCardDetails? Certificate, DateTime SavedAtUtc, bool Available, bool UsesSignaturePin = false, bool UsesMpassSacPin = false);

/// <summary>An immutable authority captured before manual PIN entry or device authentication starts.</summary>
public sealed class LegacyPinApproval
{
    internal readonly LegacyPinVault Owner;
    internal readonly LegacyCertificate Certificate;
    internal readonly long Generation;
    internal readonly byte[]? Marker;
    internal readonly CancellationToken Cancellation;
    internal LegacyPinApproval(LegacyPinVault owner, LegacyCertificate certificate, long generation,
        byte[]? marker, CancellationToken cancellation)
    { Owner = owner; Certificate = certificate; Generation = generation; Marker = marker; Cancellation = cancellation; }
    public bool IsCurrent => Owner.IsCurrent(this);
    public bool Stage(string pin, bool remember, string? trustScope = null, bool trustForTenMinutes = false) =>
        Owner.Stage(this, pin, remember, trustScope, trustForTenMinutes);
}

/// <summary>
/// Saved signing PINs protected for the current Windows account with DPAPI. Releasing a PIN is not consent.
/// Stage follows explicit consent; only a verified card signature can confirm that staged save.
/// </summary>
public sealed class LegacyPinVault : IDisposable
{
    private const int Magic = 0x314E4950; // PIN1, little endian
    private const int MaximumCiphertext = 64 * 1024;
    private const string Extension = ".pin";
    private const int MarkerLength = 32; // 16-byte lease generation + 16-byte batch generation
    private readonly object _gate = new();
    private readonly string? _folder;
    private readonly Func<byte[], byte[], byte[]> _protect, _unprotect;
    private readonly Action<string, bool> _secure;
    private readonly Action<string> _delete;
    private readonly Dictionary<string, Pending> _pending = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Trust> _trust = new(StringComparer.Ordinal);
    private readonly HashSet<string> _invalidated = new(StringComparer.Ordinal);
    private readonly Func<long> _clock;
    private static readonly long TrustDuration = TimeSpan.FromMinutes(10).Ticks;
    private Timer? _expiry;
    private long _generation;
    private bool _disposed;

    private sealed class Pending(byte[] certificate, byte[] pin, bool remember, string? scope, bool trust,
        byte[]? marker, CancellationToken cancellation) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Pin = pin;
        internal readonly bool Remember = remember, GrantTrust = trust;
        internal readonly string? Scope = scope;
        // A mutation needs the complete public snapshot captured before the prompt opened.
        internal readonly byte[]? Marker = marker;
        internal readonly CancellationToken Cancellation = cancellation;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Pin, 0, Pin.Length); }
    }

    private sealed class Record(byte[] certificate, byte[] ciphertext, TokenFamily? family, DateTime saved,
        bool signaturePin, string storageAccount, bool mpass = false) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Ciphertext = ciphertext;
        internal readonly TokenFamily? Family = family;
        internal readonly DateTime Saved = saved;
        internal readonly bool SignaturePin = signaturePin;
        internal readonly bool Mpass = mpass;
        internal readonly string StorageAccount = storageAccount;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Ciphertext, 0, Ciphertext.Length); }
    }

    private sealed class Trust(byte[] certificate, byte[] pin, long expires, byte[] marker) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Pin = pin;
        internal readonly long Expires = expires;
        // The account's public marker when the lease was issued or last carried over. Never a secret.
        internal byte[] Marker = marker;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Pin, 0, Pin.Length); }
    }

    public LegacyPinVault() : this(DefaultFolder(), Seal, Open, LegacyPinFileAccess.Secure) { }

    /// <summary>
    /// For a host that only revokes, such as the CLI before a PIN change. It can delete a record and replace the
    /// public marker, but both protector paths refuse, so it can never release or store a PIN.
    /// </summary>
    internal static LegacyPinVault RevocationOnly() => new(DefaultFolder(), Refuse, Refuse, LegacyPinFileAccess.Secure);

    private static byte[] Refuse(byte[] bytes, byte[] purpose) =>
        throw new NotSupportedException("This host never handles a saved PIN.");

    // Only the offline tests inject a protector and file policy. The production constructor has no plaintext fallback.
    internal LegacyPinVault(string? folder, Func<byte[], byte[], byte[]> protect,
        Func<byte[], byte[], byte[]> unprotect, Action<string, bool>? secure = null, Func<long>? monotonicTicks = null,
        Action<string>? delete = null)
    {
        _folder = string.IsNullOrEmpty(folder) ? null : Path.GetFullPath(folder);
        _protect = protect;
        _unprotect = unprotect;
        _secure = secure ?? ((path, directory) => { if (directory) Directory.CreateDirectory(path); });
        _delete = delete ?? File.Delete;
        _clock = monotonicTicks ?? (() => (long)(Stopwatch.GetTimestamp() * ((double)TimeSpan.TicksPerSecond / Stopwatch.Frequency)));
    }

    public event Action? Changed;
    public event Action? SaveFailed;
    public bool Available => !_disposed && _folder != null;

    public static bool IsEligible(LegacyCertificate certificate) => certificate != null &&
        certificate.Family is null or TokenFamily.EPass2003 or TokenFamily.IdPrime or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64;

    /// <summary>The account binds the complete certificate and PIN role, not its holder, reader or fingerprint prefix.</summary>
    public static string Account(LegacyCertificate certificate)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        return Account(certificate.CopyDer(), certificate.Family, certificate.UsesSignaturePin, certificate.UsesMpassSacPin);
    }

    private static string Account(byte[] certificate, TokenFamily? family, bool signaturePin = false, bool mpass = false)
    {
        if (family is TokenFamily.EPass2003 or TokenFamily.IdPrime or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64)
        {
            using var sha = SHA256.Create();
            var source = mpass ? "sac-mpass" : family switch
            { TokenFamily.EPass2003 => "epass2003", TokenFamily.IdPrime => "idprime", TokenFamily.SafeNetJava => "safenet-client", _ => "cryptomate-client" };
            return "token-v1:" + source + ":" +
                (signaturePin ? "signature" : "user") + ":" + Hex.Encode(sha.ComputeHash(certificate)).ToLowerInvariant();
        }
        return PreviousAccount(certificate, family, signaturePin);
    }

    private static string PreviousAccount(byte[] certificate, TokenFamily? family, bool signaturePin = false)
    {
        var bytes = new byte[certificate.Length + 1];
        bytes[0] = Profile(family, signaturePin);
        Array.Copy(certificate, 0, bytes, 1, certificate.Length);
        using var sha = SHA256.Create();
        return Hex.Encode(sha.ComputeHash(bytes));
    }

    private static byte Profile(TokenFamily? family, bool signaturePin = false, bool mpass = false) => family switch
    {
        null => 0,
        TokenFamily.EPass2003 => 1,
        TokenFamily.IdPrime => mpass ? (byte)4 : signaturePin ? (byte)3 : (byte)2,
        TokenFamily.SafeNetJava => 5,
        TokenFamily.CryptoMate64 => 6,
        _ => throw new ArgumentException("This PIN role cannot be saved.")
    };

    private static TokenFamily? Family(byte profile) => profile switch
    {
        0 => null, 1 => TokenFamily.EPass2003, 2 or 3 or 4 => TokenFamily.IdPrime,
        5 => TokenFamily.SafeNetJava, 6 => TokenFamily.CryptoMate64,
        _ => throw new CryptographicException("Invalid saved PIN record.")
    };

    public bool HasSaved(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return false;
        lock (_gate)
        {
            var account = Account(certificate);
            if (IsInvalidated(account)) return false;
            using var record = Read(account); return Matches(record, certificate) && !IsInvalidated(record!.StorageAccount);
        }
    }

    /// <summary>True even if the record cannot be decrypted. Allows the UI to explain why manual entry is needed.</summary>
    public bool HasRecord(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return false;
        lock (_gate)
        {
            try { using var record = Read(Account(certificate)); return record != null; }
            catch (Exception error) when (Unavailable(error)) { return false; }
        }
    }

    /// <summary>A previously authorized lease only. Call UnlockForReviewAsync for a fresh biometric release.</summary>
    public string? TryGet(LegacyCertificate certificate, string? trustScope = null)
    {
        if (!IsEligible(certificate) || certificate.UsesSignaturePin || certificate.UsesProviderPin || !ValidScope(trustScope)) return null;
        lock (_gate)
        {
            if (!Available) return null;
            if (IsInvalidated(Account(certificate))) return null;
            return Lease(certificate, trustScope!) is { } trust ? Encoding.ASCII.GetString(trust.Pin) : null;
        }
    }

    public bool IsTrusted(LegacyCertificate certificate, string? trustScope)
    {
        if (!IsEligible(certificate) || certificate.UsesSignaturePin || certificate.UsesProviderPin || !ValidScope(trustScope)) return false;
        lock (_gate)
        {
            PurgeExpired();
            return Available && !IsInvalidated(Account(certificate)) && Lease(certificate, trustScope!) != null;
        }
    }

    /// <summary>
    /// Releases a saved PIN for an explicit review only after a current fingerprint match or a valid ten-minute lease.
    /// Refusal never downgrades. No-device/not-enrolled account-only release requires a separate explicit opt-in.
    /// </summary>
    public async Task<string?> UnlockForReviewAsync(LegacyCertificate certificate, string? trustScope,
        bool trustForTenMinutes, IBiometricVerifier verifier, CancellationToken cancellation = default,
        bool allowAccountOnly = false)
    {
        ArgumentNullException.ThrowIfNull(verifier);
        if (!IsEligible(certificate)) return null;
        var reused = TryGet(certificate, trustScope);
        if (reused != null) return reused; // Do not refresh the lease on use.
        long generation;
        lock (_gate) generation = _generation;
        var availability = await verifier.AvailabilityAsync(cancellation).ConfigureAwait(false);
        if (availability == BiometricAvailability.Available)
        {
            if (!await verifier.VerifyAsync(cancellation).ConfigureAwait(false)) return null;
        }
        else
        {
            if (!allowAccountOnly || availability is not (BiometricAvailability.NoDevice or BiometricAvailability.NotEnrolled)) return null;
            // Recheck immediately before DPAPI release. A newly available or disabled biometric policy is not a downgrade.
            if (await verifier.AvailabilityAsync(cancellation).ConfigureAwait(false) != availability) return null;
        }
        cancellation.ThrowIfCancellationRequested();
        lock (_gate)
        {
            if (!Available || generation != _generation || IsInvalidated(Account(certificate))) return null;
            using var record = Read(Account(certificate));
            if (!Matches(record, certificate) || IsInvalidated(record!.StorageAccount)) return null;
            var pin = ReadPin(record!, certificate);
            // Ten-minute trust is only staged by the approval and confirmed by a validated card signature.
            return pin;
        }
    }

    /// <summary>Records an explicit choice in memory. Card-signature verification confirms saving and manual trust.</summary>
    public bool Stage(LegacyCertificate certificate, string pin, bool remember,
        string? trustScope = null, bool trustForTenMinutes = false)
    {
        if (!IsEligible(certificate) || !certificate.IsValidPin(pin)) return false;
        return BeginApproval(certificate)?.Stage(pin, remember, trustScope, trustForTenMinutes) == true;
    }

    public LegacyPinApproval? BeginApproval(LegacyCertificate certificate, CancellationToken cancellation = default)
    {
        if (!IsEligible(certificate)) return null;
        lock (_gate)
        {
            if (!Available || cancellation.IsCancellationRequested) return null;
            return new(this, certificate, _generation, CaptureMarker(Account(certificate)), cancellation);
        }
    }

    internal bool IsCurrent(LegacyPinApproval approval)
    {
        lock (_gate) return Available && !approval.Cancellation.IsCancellationRequested &&
            approval.Generation == _generation && approval.Marker != null &&
            Same(approval.Marker, Marker(Account(approval.Certificate)));
    }

    internal bool Stage(LegacyPinApproval approval, string pin, bool remember,
        string? trustScope, bool trustForTenMinutes)
    {
        var certificate = approval.Certificate;
        if (!certificate.IsValidPin(pin)) return false;
        lock (_gate)
        {
            if (!IsCurrent(approval)) return false;
            var account = Account(certificate);
            ClearPendingAccount(account);
            var bytes = Encoding.ASCII.GetBytes(pin);
            if (_trust.Values.Any(entry => entry.Certificate.SequenceEqual(certificate.CopyDer()) && !entry.Pin.SequenceEqual(bytes)))
                RemoveTrust(account);
            var alreadyTrusted = !certificate.UsesProviderPin && ValidScope(trustScope) && Lease(certificate, trustScope!) != null;
            // Carry the prompt's original authority through confirmation; never capture a replacement after UI returns.
            _pending.Add(account, new Pending(certificate.CopyDer(), bytes, remember,
                ValidScope(trustScope) ? trustScope : null, trustForTenMinutes && !certificate.UsesSignaturePin && !certificate.UsesProviderPin && ValidScope(trustScope) && !alreadyTrusted,
                approval.Marker, approval.Cancellation));
            return true;
        }
    }

    public void ClearTrust()
    {
        lock (_gate)
        {
            _generation++;
            foreach (var entry in _trust.Values) entry.Dispose();
            _trust.Clear();
            foreach (var pending in _pending.Values) pending.Dispose();
            _pending.Clear();
        }
    }

    public void ClearTrust(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return;
        lock (_gate) { _generation++; RemoveTrust(Account(certificate)); ClearPendingAccount(Account(certificate)); }
    }

    private static bool ValidScope(string? scope) => scope is { Length: > 0 and <= 4096 } &&
        !scope.Any(char.IsControl) && (scope.StartsWith("local:", StringComparison.Ordinal) ||
        scope.StartsWith("web:", StringComparison.Ordinal) || scope.StartsWith("mcp:", StringComparison.Ordinal) ||
        scope.StartsWith("native:", StringComparison.Ordinal));

    private static string TrustKey(LegacyCertificate certificate, string scope) => scope + "\0" + Account(certificate);

    private void Grant(LegacyCertificate certificate, byte[] pin, string scope, byte[] marker)
    {
        PurgeExpired();
        var key = TrustKey(certificate, scope);
        if (_trust.TryGetValue(key, out var previous)) previous.Dispose();
        if (!_trust.ContainsKey(key) && _trust.Count >= 64)
        {
            var first = _trust.OrderBy(pair => pair.Value.Expires).First();
            first.Value.Dispose(); _trust.Remove(first.Key);
        }
        _trust[key] = new Trust(certificate.CopyDer(), pin, checked(_clock() + TrustDuration), marker);
        _expiry ??= new Timer(_ => { lock (_gate) if (!_disposed) PurgeExpired(); }, null,
            TimeSpan.FromSeconds(5), TimeSpan.FromSeconds(5));
    }

    private void PurgeExpired()
    {
        var now = _clock();
        foreach (var key in _trust.Where(pair => now >= pair.Value.Expires).Select(pair => pair.Key).ToArray())
        { _trust[key].Dispose(); _trust.Remove(key); }
    }

    private void RemoveTrust(string account)
    {
        foreach (var key in _trust.Keys.Where(key => key.EndsWith("\0" + account, StringComparison.Ordinal)).ToArray())
        { _trust[key].Dispose(); _trust.Remove(key); }
    }

    /// <summary>
    /// A lease is usable only until it expires or any instance replaces the account's marker: another window,
    /// another process, or the CLI before a PIN change. Using it never extends it, and a marker that is missing
    /// or cannot be read ends it.
    /// </summary>
    private Trust? Lease(LegacyCertificate certificate, string scope)
    {
        var key = TrustKey(certificate, scope);
        if (!_trust.TryGetValue(key, out var trust)) return null;
        if (_clock() < trust.Expires && certificate.MatchesDer(trust.Certificate) &&
            Same(Marker(Account(certificate)), trust.Marker)) return trust;
        trust.Dispose(); _trust.Remove(key);
        return null;
    }

    /// <summary>Leases that were current when this instance replaced the marker continue with their original expiry.</summary>
    private void Restamp(string account, byte[]? previous, byte[]? next)
    {
        foreach (var key in _trust.Keys.Where(key => key.EndsWith("\0" + account, StringComparison.Ordinal)).ToArray())
        {
            var trust = _trust[key];
            if (previous != null && next != null && trust.Marker.SequenceEqual(previous)) trust.Marker = next;
            else { trust.Dispose(); _trust.Remove(key); }
        }
    }

    public void ClearPending(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return;
        lock (_gate) ClearPendingAccount(Account(certificate));
    }

    /// <summary>A saved value is confirmed only after the signature verifies with this precise certificate.</summary>
    internal bool Confirm(LegacyCertificate certificate, string pin)
    {
        if (!IsEligible(certificate)) return false;
        bool saved;
        lock (_gate)
        {
            if (!Available) return false;
            var account = Account(certificate);
            if (!_pending.TryGetValue(account, out var pending)) return false;
            try
            {
                if (!certificate.MatchesDer(pending.Certificate) ||
                    !PinEquals(pending.Pin, pin) || pending.Cancellation.IsCancellationRequested) return false;
                var grant = pending.GrantTrust && pending.Scope != null;
                saved = Commit(account, pending, certificate.Family, certificate.UsesSignaturePin, certificate.UsesMpassSacPin, out var marker);
                if (saved) _invalidated.Remove(account); else _invalidated.Add(account);
                if (saved && grant && marker != null)
                    Grant(certificate, (byte[])pending.Pin.Clone(), pending.Scope!, marker);
            }
            finally { ClearPendingAccount(account); }
        }
        if (saved) Notify();
        else try { SaveFailed?.Invoke(); } catch { /* A storage notification cannot alter a completed signature. */ }
        return saved;
    }

    /// <summary>
    /// "Change saved PIN": replaces the saved value of exactly this account. No reader is opened and the old value is
    /// never decrypted. Null when nothing is saved there, or it belongs to an installed client.
    /// </summary>
    public MoldSign.Desktop.SavedPinReplacement? BeginReplacement(string account, Func<bool> ready)
    {
        ArgumentNullException.ThrowIfNull(account);
        ArgumentNullException.ThrowIfNull(ready);
        LegacyCertificate certificate;
        byte[]? shown;
        lock (_gate)
        {
            if (!Available || !ValidAccount(account)) return null;
            using var record = Read(account);
            if (record == null || record.Mpass || record.Family is not (null or TokenFamily.EPass2003 or TokenFamily.IdPrime)) return null;
            certificate = LegacyCertificate.Saved(record.Certificate, record.Family, record.SignaturePin);
            account = Account(certificate);
            shown = CaptureMarker(account);
        }
        // Deleted or replaced elsewhere while the form is open: nothing is written.
        bool Saved()
        {
            lock (_gate) return Available && shown != null && HasRecord(certificate) && Same(shown, Marker(account));
        }
        bool Write(string pin)
        {
            bool saved;
            lock (_gate)
            {
                if (!certificate.IsValidPin(pin) || !Saved()) return false;
                _generation++;
                RemoveTrust(account);
                ClearPendingAccount(account);
                using var pending = new Pending(certificate.CopyDer(), Encoding.ASCII.GetBytes(pin), true, null, false, shown, CancellationToken.None);
                saved = Commit(account, pending, certificate.Family, certificate.UsesSignaturePin, false, out _);
                if (saved) _invalidated.Remove(account);
                else { _invalidated.Add(account); shown = Marker(account); }
            }
            if (saved) Notify();
            return saved;
        }
        var kind = certificate.Family switch
        {
            null => MoldSign.Desktop.SavedPinKind.IdentityCard,
            TokenFamily.EPass2003 => MoldSign.Desktop.SavedPinKind.EPass2003,
            _ => certificate.UsesSignaturePin ? MoldSign.Desktop.SavedPinKind.SafeNetSignature : MoldSign.Desktop.SavedPinKind.SafeNetUser
        };
        var form = new MoldSign.Desktop.SavedPinReplacement(kind, Saved, Write, ready);
        return form.IsAvailable ? form : null;
    }

    /// <summary>A failed or indeterminate PIN command cannot be automatically retried with the saved value.</summary>
    internal void Failed(LegacyCertificate certificate, bool pinMayHaveBeenSent)
    {
        if (!IsEligible(certificate)) return;
        lock (_gate)
        {
            var account = Account(certificate);
            _generation++;
            RemoveTrust(account);
            ClearPendingAccount(account);
            if (pinMayHaveBeenSent) { _invalidated.Add(account); Revoke(account); }
        }
        if (pinMayHaveBeenSent) Notify();
    }

    public bool Forget(LegacyCertificate certificate) => IsEligible(certificate) && Forget(Account(certificate));

    public bool Forget(string account)
    {
        if (!ValidAccount(account)) return false;
        if (!IsTokenAccount(account)) account = account.ToUpperInvariant();
        bool forgotten;
        lock (_gate) { _generation++; RemoveTrust(account); ClearPendingAccount(account); _invalidated.Add(account); forgotten = Revoke(account); }
        if (forgotten) Notify();
        return forgotten;
    }

    public IReadOnlyList<LegacySavedPin> SavedPins()
    {
        lock (_gate)
        {
            if (!Available || !Directory.Exists(_folder)) return [];
            var result = new List<LegacySavedPin>();
            try
            {
                _secure(_folder!, true);
                if (IsLink(_folder!)) return [];
                foreach (var path in Directory.EnumerateFiles(_folder!, "*" + Extension).Take(257))
                {
                    if (result.Count == 256) break;
                    var account = Path.GetFileNameWithoutExtension(path).Replace('_', ':');
                    if (PathFor(account) == null) continue;
                    using var record = Read(account);
                    if (record == null) { result.Add(new(account, "", null, null, default, false)); continue; }
                    var details = LegacyCardDetails.FromDer(record.Certificate);
                    var logical = Account(record.Certificate, record.Family, record.SignaturePin, record.Mpass);
                    result.Add(new(logical, details.Sha256, record.Family, details, record.Saved,
                        !IsInvalidated(logical) && !IsInvalidated(record.StorageAccount), record.SignaturePin, record.Mpass));
                }
            }
            catch (Exception error) when (Unavailable(error)) { }
            return result.GroupBy(record => record.Account).Select(group => group.OrderByDescending(record => record.SavedAtUtc).First())
                .OrderBy(record => record.Certificate?.Holder ?? "", StringComparer.CurrentCultureIgnoreCase).ToArray();
        }
    }

    private static bool Matches(Record? record, LegacyCertificate certificate) => record != null &&
        record.Family == certificate.Family && record.SignaturePin == certificate.UsesSignaturePin &&
        record.Mpass == certificate.UsesMpassSacPin && certificate.MatchesDer(record.Certificate);

    private static bool PinEquals(byte[] bytes, string value)
    {
        var other = Encoding.ASCII.GetBytes(value);
        try { return bytes.SequenceEqual(other); }
        finally { Array.Clear(other, 0, other.Length); }
    }

    private string? ReadPin(Record record, LegacyCertificate certificate)
    {
        byte[]? plaintext = null, der = null, pin = null;
        try
        {
            plaintext = _unprotect(record.Ciphertext, Purpose(record.StorageAccount));
            if (plaintext.Length > MaximumCiphertext) return null;
            using var memory = new MemoryStream(plaintext, writable: false);
            using var reader = new BinaryReader(memory);
            if (reader.ReadInt32() != Magic || reader.ReadByte() != 1 || reader.ReadByte() != Profile(certificate.Family, certificate.UsesSignaturePin, certificate.UsesMpassSacPin)) return null;
            var length = reader.ReadInt32();
            if (length is < 1 or > LegacyCardDetails.MaximumCertificateBytes || length > memory.Length - memory.Position) return null;
            der = reader.ReadBytes(length);
            if (!certificate.MatchesDer(der)) return null;
            length = reader.ReadInt32();
            if (length is < 4 or > 64 || length > memory.Length - memory.Position) return null;
            pin = reader.ReadBytes(length);
            if (memory.Position != memory.Length || pin.Any(value => value is < 32 or > 126)) return null;
            var text = Encoding.ASCII.GetString(pin);
            return certificate.IsValidPin(text) ? text : null;
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
        finally { foreach (var bytes in new[] { plaintext, der, pin }) if (bytes != null) Array.Clear(bytes, 0, bytes.Length); }
    }

    private bool Write(string account, byte[] der, byte[] pin, TokenFamily? family, bool signaturePin, bool mpass, CancellationToken cancellation)
    {
        byte[]? plaintext = null, encrypted = null;
        string? temporary = null;
        try
        {
            var path = PathFor(account);
            if (path == null) return false;
            _secure(_folder!, true);
            if (IsLink(_folder!) || File.Exists(path) && IsLink(path)) return false;
            using (var memory = new MemoryStream())
            {
                using (var writer = new BinaryWriter(memory, Encoding.ASCII, leaveOpen: true))
                {
                    writer.Write(Magic); writer.Write((byte)1); writer.Write(Profile(family, signaturePin, mpass));
                    writer.Write(der.Length); writer.Write(der);
                    writer.Write(pin.Length); writer.Write(pin);
                }
                plaintext = memory.ToArray();
                if (memory.TryGetBuffer(out var buffer)) Array.Clear(buffer.Array!, buffer.Offset, buffer.Count);
            }
            encrypted = _protect(plaintext, Purpose(account));
            if (cancellation.IsCancellationRequested) return false;
            if (encrypted.Length is 0 or > MaximumCiphertext) return false;
            temporary = Path.Combine(_folder!, Path.GetRandomFileName());
            using (var memory = new MemoryStream())
            {
                using (var writer = new BinaryWriter(memory, Encoding.ASCII, leaveOpen: true))
                {
                    writer.Write(Magic); writer.Write((byte)1); writer.Write(Profile(family, signaturePin, mpass));
                    writer.Write(DateTime.UtcNow.Ticks); writer.Write(der.Length); writer.Write(der);
                    writer.Write(encrypted.Length); writer.Write(encrypted);
                }
                var fileBytes = memory.ToArray();
                try { LegacyPinFileAccess.WriteNew(temporary, fileBytes, _secure); }
                finally { Array.Clear(fileBytes, 0, fileBytes.Length); }
            }
            if (cancellation.IsCancellationRequested) return false;
            if (File.Exists(path)) File.Replace(temporary, path, null); else File.Move(temporary, path);
            temporary = null;
            _secure(path, false);
            return true;
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
        finally
        {
            if (plaintext != null) Array.Clear(plaintext, 0, plaintext.Length);
            if (encrypted != null) Array.Clear(encrypted, 0, encrypted.Length);
            if (temporary != null) try { File.Delete(temporary); } catch (Exception error) when (Unavailable(error)) { }
        }
    }

    private Record? Read(string account)
    {
        var direct = ReadAt(account);
        if (direct != null || !IsPreviousNativeAliasAccount(account)) return direct;
        // Old native user-PIN records retain their original DPAPI purpose. Read only exact validated aliases.
        foreach (var previous in PreviousRecords())
        {
            var record = ReadAt(previous);
            if (record == null) continue;
            if (Account(record.Certificate, record.Family, record.SignaturePin, record.Mpass) == account) return record;
            record.Dispose();
        }
        return null;
    }

    private IEnumerable<string> PreviousRecords()
    {
        try { return Directory.EnumerateFiles(_folder!, "*" + Extension).Take(256)
            .Select(Path.GetFileNameWithoutExtension).Where(name => name is { Length: 64 } && name.All(Uri.IsHexDigit)).ToArray()!; }
        catch (Exception error) when (Unavailable(error)) { return Array.Empty<string>(); }
    }

    private Record? ReadAt(string account)
    {
        byte[]? der = null, ciphertext = null;
        try
        {
            var path = PathFor(account);
            if (path == null || !File.Exists(path)) return null;
            _secure(_folder!, true); _secure(path, false);
            if (IsLink(_folder!) || IsLink(path)) return null;
            using var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (file.Length is 0 or > MaximumCiphertext) return null;
            using var reader = new BinaryReader(file);
            if (reader.ReadInt32() != Magic || reader.ReadByte() != 1) return null;
            var profile = reader.ReadByte();
            var family = Family(profile);
            var signaturePin = profile == 3;
            var mpass = profile == 4;
            var saved = new DateTime(reader.ReadInt64(), DateTimeKind.Utc);
            var length = reader.ReadInt32();
            if (length is < 1 or > LegacyCardDetails.MaximumCertificateBytes || length > file.Length - file.Position) return null;
            der = reader.ReadBytes(length);
            if (!string.Equals(account, Account(der, family, signaturePin, mpass), StringComparison.OrdinalIgnoreCase) &&
                !(profile <= 3 && string.Equals(account, PreviousAccount(der, family, signaturePin), StringComparison.OrdinalIgnoreCase))) return null;
            _ = LegacyCardDetails.FromDer(der);
            length = reader.ReadInt32();
            if (length is < 1 or > MaximumCiphertext || length != file.Length - file.Position) return null;
            ciphertext = reader.ReadBytes(length);
            var result = new Record(der, ciphertext, family, saved, signaturePin, account, mpass);
            der = ciphertext = null;
            return result;
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
        finally { foreach (var bytes in new[] { der, ciphertext }) if (bytes != null) Array.Clear(bytes, 0, bytes.Length); }
    }

    /// <summary>
    /// Revoke both generations before deleting the record and before sending a PIN. Never read the
    /// credential in the CLI. An in-flight save or batch always has a marker, even before the first save.
    /// </summary>
    private bool Revoke(string account)
    {
        try
        {
            if (PathFor(account) is not { } path) return false;
            if (!Exists(_folder!))
            {
                // A missing drive or share also reports "path not found". That is unavailable storage, not absence.
                var root = Path.GetPathRoot(_folder!);
                return !string.IsNullOrEmpty(root) && Directory.Exists(root);
            }
            _secure(_folder!, true);
            if (IsLink(_folder!)) return false;
            MarkInvalid(account);
            using var file = LockMarker(account, create: true);
            Rotate(file, null);
            _delete(path);
            return RevokePreviousAliases(account);
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private bool RevokePreviousAliases(string account)
    {
        if (!IsPreviousNativeAliasAccount(account)) return true;
        foreach (var previous in PreviousRecords())
        {
            using var record = ReadAt(previous);
            if (record != null && Account(record.Certificate, record.Family, record.SignaturePin, record.Mpass) == account && !Revoke(previous)) return false;
        }
        return true;
    }

    // Hold the same exclusive handle from the compare until after publication or deletion. A failed
    // lock is a storage failure: never wait, retry, or remove a newer instance's replacement record.
    private bool Commit(string account, Pending pending, TokenFamily? family, bool signaturePin, bool mpass, out byte[]? marker)
    {
        marker = null;
        try
        {
            if (pending.Marker == null || PathFor(account) is not { } path) return false;
            if (pending.Marker.Length == 0) return true;
            using var file = LockMarker(account, create: false);
            var generation = ReadMarker(file);
            var previous = Snapshot(account, generation);
            if (!Same(previous, pending.Marker)) { RemoveTrust(account); return false; }
            var next = Rotate(file, generation);
            MarkInvalid(account); // A failed/cancelled protected write must stay blocked after a restart.
            if (pending.Remember)
            {
                if (!Write(account, pending.Certificate, pending.Pin, family, signaturePin, mpass, pending.Cancellation)) return false;
            }
            else _delete(path);
            if (pending.Cancellation.IsCancellationRequested)
            {
                Rotate(file, null);
                _delete(path);
                RevokePreviousAliases(account);
                return false;
            }
            // Migration happens only after the exact certificate signed. Old user-role records never become a signature role.
            if (!RevokePreviousAliases(account)) return false;
            if (pending.Cancellation.IsCancellationRequested) { Rotate(file, null); _delete(path); return false; }
            File.Delete(path + ".invalid");
            if (pending.Cancellation.IsCancellationRequested) { MarkInvalid(account); Rotate(file, null); _delete(path); return false; }
            marker = Snapshot(account, next);
            Restamp(account, previous, marker);
            return true;
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private byte[]? CaptureMarker(string account)
    {
        try
        {
            if (PathFor(account) == null) return null;
            using var file = LockMarker(account, create: true);
            return Snapshot(account, ReadMarker(file));
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
    }

    private byte[]? Marker(string account)
    {
        try
        {
            using var file = LockMarker(account, create: false);
            return Snapshot(account, ReadMarker(file));
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
    }

    // A removed or replaced ciphertext also ends the lease. This digest stays in memory.
    private byte[] Snapshot(string account, byte[] generation)
    {
        var path = PathFor(account) ?? throw new IOException();
        if (!Exists(path)) return generation;
        _secure(path, false);
        if (IsLink(path)) throw new IOException();
        using var record = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        if (record.Length is 0 or > MaximumCiphertext) throw new IOException();
        using var sha = SHA256.Create();
        return generation.Concat(sha.ComputeHash(record)).ToArray();
    }

    // A confirmed save updates leases but must not invalidate its own authorized document batch.
    // A revocation replaces both generations, including when no PIN was ever saved.
    internal Guid? BatchEpoch(LegacyCertificate certificate, bool create)
    {
        if (!IsEligible(certificate)) return null;
        lock (_gate)
        {
            if (!Available) return null;
            try
            {
                using var file = LockMarker(Account(certificate), create);
                return new Guid(ReadMarker(file).Skip(16).ToArray());
            }
            catch (Exception error) when (Unavailable(error)) { return null; }
        }
    }

    private string MarkerFolder => Path.Combine(_folder!, "Revisions");

    private bool HasMarker(string account)
    {
        if (!Exists(MarkerFolder)) return false;
        if (IsLink(MarkerFolder)) throw new IOException();
        return Exists(Path.Combine(MarkerFolder, FileAccount(account) + ".rev"));
    }

    private FileStream LockMarker(string account, bool create)
    {
        if (!create && !Exists(_folder!)) throw new IOException();
        _secure(_folder!, true);
        if (IsLink(_folder!) || !create && !Exists(MarkerFolder)) throw new IOException();
        _secure(MarkerFolder, true);
        if (IsLink(MarkerFolder)) throw new IOException();
        var path = Path.Combine(MarkerFolder, FileAccount(account) + ".rev");
        if (create && !Exists(path)) LegacyPinFileAccess.WriteNew(path, RandomMarker(), _secure);
        else _secure(path, false);
        if (IsLink(path)) throw new IOException();
        return new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
    }

    private static byte[] ReadMarker(FileStream file)
    {
        var value = new byte[MarkerLength];
        if (file.Length != MarkerLength || file.Read(value, 0, MarkerLength) != MarkerLength)
            throw new IOException();
        return value;
    }

    private static byte[] RandomMarker()
    {
        var value = new byte[MarkerLength];
        using var random = RandomNumberGenerator.Create();
        random.GetBytes(value);
        return value;
    }

    private static byte[] Rotate(FileStream file, byte[]? preserveBatch)
    {
        var next = RandomMarker();
        if (preserveBatch != null) Array.Copy(preserveBatch, 16, next, 16, 16);
        file.Position = 0;
        file.Write(next, 0, MarkerLength);
        file.SetLength(MarkerLength);
        file.Flush(flushToDisk: true);
        return next;
    }

    // Directory.Exists and File.Exists also answer false when access is denied. Only "not found" proves absence;
    // every other error reaches the caller.
    private static bool Exists(string path)
    {
        try { File.GetAttributes(path); return true; }
        catch (FileNotFoundException) { return false; }
        catch (DirectoryNotFoundException) { return false; }
    }

    private bool IsInvalidated(string account)
    {
        if (_invalidated.Contains(account) || PathFor(account) is not { } path) return true;
        try { return Exists(path + ".invalid"); }
        catch (Exception error) when (Unavailable(error)) { return true; }
    }

    private void MarkInvalid(string account)
    {
        var path = (PathFor(account) ?? throw new IOException()) + ".invalid";
        _secure(_folder!, true);
        if (IsLink(_folder!) || Exists(path) && IsLink(path)) throw new IOException();
        if (!Exists(path)) LegacyPinFileAccess.WriteNew(path, new byte[] { 1 }, _secure);
        else _secure(path, false);
    }

    private static bool Same(byte[]? left, byte[]? right) =>
        left == null ? right == null : right != null && left.SequenceEqual(right);

    private static bool IsTokenAccount(string account)
    {
        var parts = account.Split(':');
        return parts is ["token-v1", "epass2003" or "idprime" or "sac-mpass" or "safenet-client" or "cryptomate-client", "user" or "signature", var digest] &&
            !(parts[1] != "idprime" && parts[2] == "signature") && digest.Length == 64 &&
            digest.All(c => c is >= '0' and <= '9' or >= 'a' and <= 'f');
    }
    private static bool IsPreviousNativeAliasAccount(string account) =>
        account.StartsWith("token-v1:epass2003:", StringComparison.Ordinal) || account.StartsWith("token-v1:idprime:", StringComparison.Ordinal);
    private static bool ValidAccount(string account) => account != null && (IsTokenAccount(account) || account is { Length: 64 } && account.All(Uri.IsHexDigit));
    private static string FileAccount(string account) => IsTokenAccount(account) ? account.Replace(':', '_') : account.ToUpperInvariant();
    private string? PathFor(string account) => Available && ValidAccount(account)
        ? Path.Combine(_folder!, FileAccount(account) + Extension) : null;

    private void ClearPendingAccount(string account)
    {
        if (_pending.TryGetValue(account, out var pending)) { _pending.Remove(account); pending.Dispose(); }
    }

    private void Notify() { try { Changed?.Invoke(); } catch { /* Storage does not alter a completed signature. */ } }
    private static bool IsLink(string path) => (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;
    private static byte[] Purpose(string account) => Encoding.ASCII.GetBytes("eSemnBun signing PIN v1:" + account);

    private static string? DefaultFolder()
    {
#if NETFRAMEWORK
        if (Environment.OSVersion.Platform == PlatformID.Win32NT)
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrEmpty(local) && Path.IsPathRooted(local)) return Path.Combine(local, "MoldSign", "Legacy", "Pins");
        }
#endif
        return null;
    }

    private static byte[] Seal(byte[] bytes, byte[] purpose)
    {
#if NETFRAMEWORK
        return ProtectedData.Protect(bytes, purpose, DataProtectionScope.CurrentUser);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    private static byte[] Open(byte[] bytes, byte[] purpose)
    {
#if NETFRAMEWORK
        return ProtectedData.Unprotect(bytes, purpose, DataProtectionScope.CurrentUser);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    private static bool Unavailable(Exception error) => error is IOException or UnauthorizedAccessException or
        SecurityException or CryptographicException or ArgumentException or NotSupportedException;

    public void Dispose()
    {
        lock (_gate)
        {
            _disposed = true;
            _expiry?.Dispose(); _expiry = null;
            foreach (var entry in _trust.Values) entry.Dispose();
            _trust.Clear();
            foreach (var pending in _pending.Values) pending.Dispose();
            _pending.Clear();
        }
    }
}
