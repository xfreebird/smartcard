using System.Diagnostics;
using System.Security;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

/// <summary>Public metadata about an account-sealed PIN. This object never contains the PIN.</summary>
public sealed record LegacySavedPin(string Account, string Sha256, TokenFamily? Family,
    LegacyCardDetails? Certificate, DateTime SavedAtUtc, bool Available);

/// <summary>
/// Saved signing PINs protected for the current Windows account with DPAPI. Releasing a PIN is not consent.
/// Stage follows explicit consent; only a verified card signature can confirm that staged save.
/// </summary>
public sealed class LegacyPinVault : IDisposable
{
    private const int Magic = 0x314E4950; // PIN1, little endian
    private const int MaximumCiphertext = 64 * 1024;
    private const string Extension = ".pin";
    private readonly object _gate = new();
    private readonly string? _folder;
    private readonly Func<byte[], byte[], byte[]> _protect, _unprotect;
    private readonly Action<string, bool> _secure;
    private readonly Dictionary<string, Pending> _pending = new(StringComparer.Ordinal);
    private readonly Dictionary<string, Trust> _trust = new(StringComparer.Ordinal);
    private readonly HashSet<string> _invalidated = new(StringComparer.Ordinal);
    private readonly Func<long> _clock;
    private static readonly long TrustDuration = TimeSpan.FromMinutes(10).Ticks;
    private Timer? _expiry;
    private long _generation;
    private bool _disposed;

    private sealed class Pending(byte[] certificate, byte[] pin, bool remember, string? scope, bool trust) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Pin = pin;
        internal readonly bool Remember = remember, GrantTrust = trust;
        internal readonly string? Scope = scope;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Pin, 0, Pin.Length); }
    }

    private sealed class Record(byte[] certificate, byte[] ciphertext, TokenFamily? family, DateTime saved) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Ciphertext = ciphertext;
        internal readonly TokenFamily? Family = family;
        internal readonly DateTime Saved = saved;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Ciphertext, 0, Ciphertext.Length); }
    }

    private sealed class Trust(byte[] certificate, byte[] pin, long expires) : IDisposable
    {
        internal readonly byte[] Certificate = certificate, Pin = pin;
        internal readonly long Expires = expires;
        public void Dispose() { Array.Clear(Certificate, 0, Certificate.Length); Array.Clear(Pin, 0, Pin.Length); }
    }

    public LegacyPinVault() : this(DefaultFolder(), Seal, Open, LegacyPinFileAccess.Secure) { }

    // Only the offline tests inject a protector and file policy. The production constructor has no plaintext fallback.
    internal LegacyPinVault(string? folder, Func<byte[], byte[], byte[]> protect,
        Func<byte[], byte[], byte[]> unprotect, Action<string, bool>? secure = null, Func<long>? monotonicTicks = null)
    {
        _folder = string.IsNullOrEmpty(folder) ? null : Path.GetFullPath(folder);
        _protect = protect;
        _unprotect = unprotect;
        _secure = secure ?? ((path, directory) => { if (directory) Directory.CreateDirectory(path); });
        _clock = monotonicTicks ?? (() => (long)(Stopwatch.GetTimestamp() * ((double)TimeSpan.TicksPerSecond / Stopwatch.Frequency)));
    }

    public event Action? Changed;
    public event Action? SaveFailed;
    public bool Available => !_disposed && _folder != null;

    public static bool IsEligible(LegacyCertificate certificate) => certificate != null &&
        !certificate.UsesSignaturePin && certificate.Family is null or TokenFamily.EPass2003 or TokenFamily.IdPrime;

    /// <summary>The account binds the complete certificate and PIN role, not its holder, reader or fingerprint prefix.</summary>
    public static string Account(LegacyCertificate certificate)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        return Account(certificate.CopyDer(), certificate.Family);
    }

    private static string Account(byte[] certificate, TokenFamily? family)
    {
        var bytes = new byte[certificate.Length + 1];
        bytes[0] = Profile(family);
        Array.Copy(certificate, 0, bytes, 1, certificate.Length);
        using var sha = SHA256.Create();
        return Hex.Encode(sha.ComputeHash(bytes));
    }

    private static byte Profile(TokenFamily? family) => family switch
    {
        null => 0,
        TokenFamily.EPass2003 => 1,
        TokenFamily.IdPrime => 2,
        _ => throw new ArgumentException("This PIN role cannot be saved.")
    };

    private static TokenFamily? Family(byte profile) => profile switch
    {
        0 => null, 1 => TokenFamily.EPass2003, 2 => TokenFamily.IdPrime,
        _ => throw new CryptographicException("Invalid saved PIN record.")
    };

    public bool HasSaved(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return false;
        lock (_gate)
        {
            var account = Account(certificate);
            if (_invalidated.Contains(account)) return false;
            using var record = Read(account); return Matches(record, certificate);
        }
    }

    /// <summary>True even if the record cannot be decrypted. Allows the UI to explain why manual entry is needed.</summary>
    public bool HasRecord(LegacyCertificate certificate)
    {
        if (!IsEligible(certificate)) return false;
        lock (_gate)
        {
            try { return PathFor(Account(certificate)) is { } path && File.Exists(path); }
            catch (Exception error) when (Unavailable(error)) { return false; }
        }
    }

    /// <summary>A previously authorized lease only. Call UnlockForReviewAsync for a fresh biometric release.</summary>
    public string? TryGet(LegacyCertificate certificate, string? trustScope = null)
    {
        if (!IsEligible(certificate) || !ValidScope(trustScope)) return null;
        lock (_gate)
        {
            if (!Available) return null;
            if (_invalidated.Contains(Account(certificate))) return null;
            var key = TrustKey(certificate, trustScope!);
            if (!_trust.TryGetValue(key, out var trust)) return null;
            if (_clock() >= trust.Expires || !certificate.MatchesDer(trust.Certificate))
            { trust.Dispose(); _trust.Remove(key); return null; }
            return Encoding.ASCII.GetString(trust.Pin);
        }
    }

    public bool IsTrusted(LegacyCertificate certificate, string? trustScope)
    {
        if (!IsEligible(certificate) || !ValidScope(trustScope)) return false;
        lock (_gate)
        {
            var key = TrustKey(certificate, trustScope!);
            PurgeExpired();
            return Available && !_invalidated.Contains(Account(certificate)) && _trust.TryGetValue(key, out var trust) &&
                certificate.MatchesDer(trust.Certificate);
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
            if (!Available || generation != _generation || _invalidated.Contains(Account(certificate))) return null;
            using var record = Read(Account(certificate));
            if (!Matches(record, certificate)) return null;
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
        lock (_gate)
        {
            if (!Available) return false;
            var account = Account(certificate);
            ClearPendingAccount(account);
            var bytes = Encoding.ASCII.GetBytes(pin);
            if (_trust.Values.Any(entry => entry.Certificate.SequenceEqual(certificate.CopyDer()) && !entry.Pin.SequenceEqual(bytes)))
                RemoveTrust(account);
            var alreadyTrusted = ValidScope(trustScope) && _trust.TryGetValue(TrustKey(certificate, trustScope!), out var existing) &&
                _clock() < existing.Expires && certificate.MatchesDer(existing.Certificate);
            _pending.Add(account, new Pending(certificate.CopyDer(), bytes, remember,
                ValidScope(trustScope) ? trustScope : null, trustForTenMinutes && ValidScope(trustScope) && !alreadyTrusted));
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

    private void Grant(LegacyCertificate certificate, byte[] pin, string scope)
    {
        PurgeExpired();
        var key = TrustKey(certificate, scope);
        if (_trust.TryGetValue(key, out var previous)) previous.Dispose();
        if (!_trust.ContainsKey(key) && _trust.Count >= 64)
        {
            var first = _trust.OrderBy(pair => pair.Value.Expires).First();
            first.Value.Dispose(); _trust.Remove(first.Key);
        }
        _trust[key] = new Trust(certificate.CopyDer(), pin, checked(_clock() + TrustDuration));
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
                    !PinEquals(pending.Pin, pin)) return false;
                saved = pending.Remember ? Write(account, pending.Certificate, pending.Pin, certificate.Family)
                    : ForgetAccount(account);
                if (saved) _invalidated.Remove(account); else _invalidated.Add(account);
                if (saved && pending.GrantTrust && pending.Scope != null)
                    Grant(certificate, (byte[])pending.Pin.Clone(), pending.Scope);
            }
            finally { ClearPendingAccount(account); }
        }
        if (saved) Notify();
        else try { SaveFailed?.Invoke(); } catch { /* A storage notification cannot alter a completed signature. */ }
        return saved;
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
            if (pinMayHaveBeenSent) { _invalidated.Add(account); ForgetAccount(account); }
        }
        if (pinMayHaveBeenSent) Notify();
    }

    public bool Forget(LegacyCertificate certificate) => IsEligible(certificate) && Forget(Account(certificate));

    public bool Forget(string account)
    {
        if (account is not { Length: 64 } || !account.All(Uri.IsHexDigit)) return false;
        bool forgotten;
        lock (_gate) { _generation++; RemoveTrust(account); ClearPendingAccount(account); _invalidated.Add(account); forgotten = ForgetAccount(account); }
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
                    var account = Path.GetFileNameWithoutExtension(path);
                    if (PathFor(account) == null) continue;
                    using var record = Read(account);
                    if (record == null) { result.Add(new(account, "", null, null, default, false)); continue; }
                    var details = LegacyCardDetails.FromDer(record.Certificate);
                    result.Add(new(account, details.Sha256, record.Family, details, record.Saved, !_invalidated.Contains(account)));
                }
            }
            catch (Exception error) when (Unavailable(error)) { }
            return result.OrderBy(record => record.Certificate?.Holder ?? "", StringComparer.CurrentCultureIgnoreCase).ToArray();
        }
    }

    private static bool Matches(Record? record, LegacyCertificate certificate) => record != null &&
        record.Family == certificate.Family && certificate.MatchesDer(record.Certificate);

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
            plaintext = _unprotect(record.Ciphertext, Purpose(Account(certificate)));
            if (plaintext.Length > MaximumCiphertext) return null;
            using var memory = new MemoryStream(plaintext, writable: false);
            using var reader = new BinaryReader(memory);
            if (reader.ReadInt32() != Magic || reader.ReadByte() != 1 || Family(reader.ReadByte()) != certificate.Family) return null;
            var length = reader.ReadInt32();
            if (length is < 1 or > LegacyCardDetails.MaximumCertificateBytes || length > memory.Length - memory.Position) return null;
            der = reader.ReadBytes(length);
            if (!certificate.MatchesDer(der)) return null;
            length = reader.ReadInt32();
            if (length is < 4 or > 16 || length > memory.Length - memory.Position) return null;
            pin = reader.ReadBytes(length);
            if (memory.Position != memory.Length || pin.Any(value => value is < 32 or > 126)) return null;
            var text = Encoding.ASCII.GetString(pin);
            return certificate.IsValidPin(text) ? text : null;
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
        finally { foreach (var bytes in new[] { plaintext, der, pin }) if (bytes != null) Array.Clear(bytes, 0, bytes.Length); }
    }

    private bool Write(string account, byte[] der, byte[] pin, TokenFamily? family)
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
                    writer.Write(Magic); writer.Write((byte)1); writer.Write(Profile(family));
                    writer.Write(der.Length); writer.Write(der);
                    writer.Write(pin.Length); writer.Write(pin);
                }
                plaintext = memory.ToArray();
                if (memory.TryGetBuffer(out var buffer)) Array.Clear(buffer.Array!, buffer.Offset, buffer.Count);
            }
            encrypted = _protect(plaintext, Purpose(account));
            if (encrypted.Length is 0 or > MaximumCiphertext) return false;
            temporary = Path.Combine(_folder!, Path.GetRandomFileName());
            using (var memory = new MemoryStream())
            {
                using (var writer = new BinaryWriter(memory, Encoding.ASCII, leaveOpen: true))
                {
                    writer.Write(Magic); writer.Write((byte)1); writer.Write(Profile(family));
                    writer.Write(DateTime.UtcNow.Ticks); writer.Write(der.Length); writer.Write(der);
                    writer.Write(encrypted.Length); writer.Write(encrypted);
                }
                var fileBytes = memory.ToArray();
                try { LegacyPinFileAccess.WriteNew(temporary, fileBytes, _secure); }
                finally { Array.Clear(fileBytes, 0, fileBytes.Length); }
            }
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
            var family = Family(reader.ReadByte());
            var saved = new DateTime(reader.ReadInt64(), DateTimeKind.Utc);
            var length = reader.ReadInt32();
            if (length is < 1 or > LegacyCardDetails.MaximumCertificateBytes || length > file.Length - file.Position) return null;
            der = reader.ReadBytes(length);
            if (!string.Equals(account, Account(der, family), StringComparison.OrdinalIgnoreCase)) return null;
            _ = LegacyCardDetails.FromDer(der);
            length = reader.ReadInt32();
            if (length is < 1 or > MaximumCiphertext || length != file.Length - file.Position) return null;
            ciphertext = reader.ReadBytes(length);
            var result = new Record(der, ciphertext, family, saved);
            der = ciphertext = null;
            return result;
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
        finally { foreach (var bytes in new[] { der, ciphertext }) if (bytes != null) Array.Clear(bytes, 0, bytes.Length); }
    }

    private bool ForgetAccount(string account)
    {
        try
        {
            if (PathFor(account) is not { } path) return false;
            if (!Directory.Exists(_folder)) return true;
            _secure(_folder!, true);
            if (IsLink(_folder!)) return false;
            File.Delete(path);
            return true;
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private string? PathFor(string account) => Available && account is { Length: 64 } && account.All(Uri.IsHexDigit)
        ? Path.Combine(_folder!, account.ToUpperInvariant() + Extension) : null;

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
