using System.Security;
using System.Security.Cryptography;

namespace MoldSign.Core;

/// <summary>
/// The legacy app's disconnected eID list. Only the public signing certificate is
/// retained, sealed for the current Windows user. Saved entries cannot sign.
/// </summary>
public sealed class LegacyCardStore
{
    private const string Extension = ".card";
    private const int MaximumRecordBytes = LegacyCardDetails.MaximumCertificateBytes + 4096;
    private readonly string? _folder;
    private readonly Func<byte[], byte[]> _protect;
    private readonly Func<byte[], byte[]> _unprotect;

    // DPAPI protects data at rest. It cannot provide the interactive Windows Hello
    // check the modern app requires before every saved PIN read.
    public static bool CanSavePin => false;

    public LegacyCardStore()
        : this(DefaultFolder(), bytes => Protect(bytes, true), bytes => Protect(bytes, false)) { }

    internal LegacyCardStore(string? folder, Func<byte[], byte[]> protect, Func<byte[], byte[]> unprotect)
    {
        _folder = string.IsNullOrWhiteSpace(folder) ? null : Path.GetFullPath(folder);
        _protect = protect;
        _unprotect = unprotect;
    }

    private static string? DefaultFolder()
    {
#if NETFRAMEWORK
        if (Environment.OSVersion.Platform == PlatformID.Win32NT)
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            if (!string.IsNullOrWhiteSpace(local)) return Path.Combine(local, "MoldSign", "Legacy", "Cards");
        }
#endif
        return null;
    }

    private static byte[] Protect(byte[] input, bool seal)
    {
#if NETFRAMEWORK
        var purpose = "eSemnBun legacy public certificate v1"u8.ToArray();
        return seal
            ? ProtectedData.Protect(input, purpose, DataProtectionScope.CurrentUser)
            : ProtectedData.Unprotect(input, purpose, DataProtectionScope.CurrentUser);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    public bool Contains(string sha256) => Read(sha256) != null;

    public IReadOnlyList<LegacyCardDetails> SavedCards()
    {
        if (_folder is null) return [];
        var cards = new List<LegacyCardDetails>();
        try
        {
            if (IsLink(_folder)) return [];
            foreach (var path in Directory.EnumerateFiles(_folder, "*" + Extension))
            {
                if (Read(Path.GetFileNameWithoutExtension(path)) is { } details) cards.Add(details);
            }
        }
        catch (Exception error) when (Unavailable(error)) { }
        return cards.OrderBy(c => c.Holder, StringComparer.CurrentCultureIgnoreCase)
            .ThenBy(c => c.Sha256, StringComparer.Ordinal).ToArray();
    }

    /// <summary>For an explicit save or a successful local eID signature. USB identities are never stored.</summary>
    public bool Save(LegacyCertificate certificate)
    {
        ArgumentNullException.ThrowIfNull(certificate);
        if (certificate.Family != null || _folder is null || PathFor(certificate.Sha256) is not { } path) return false;
        try
        {
            var der = certificate.Details.ExportDer();
            if (!certificate.MatchesDer(der)) return false;
            Directory.CreateDirectory(_folder);
            if (IsLink(_folder)) return false;
            var existing = File.Exists(path);
            if (existing && IsLink(path)) return false;
            if (existing && Read(certificate.Sha256) is { } saved)
                return certificate.MatchesDer(saved.ExportDer());

            var record = _protect(der);
            if (record.Length is 0 or > MaximumRecordBytes) return false;
            var temp = Path.Combine(_folder, Path.GetRandomFileName());
            var created = false;
            try
            {
                using (var stream = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    created = true;
                    stream.Write(record, 0, record.Length);
                    stream.Flush(flushToDisk: true);
                }
                // A fresh, exact live certificate can repair its own damaged record.
                if (existing) File.Replace(temp, path, null);
                else File.Move(temp, path);
                created = false;
                return true;
            }
            finally { if (created) File.Delete(temp); }
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    /// <summary>Forget this certificate only, including a damaged local record.</summary>
    public bool Forget(string sha256)
    {
        if (_folder is null || PathFor(sha256) is not { } path) return false;
        try
        {
            if (IsLink(_folder)) return false;
            File.Delete(path);
            return true;
        }
        catch (Exception error) when (error is DirectoryNotFoundException or FileNotFoundException) { return true; }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    private LegacyCardDetails? Read(string sha256)
    {
        if (_folder is null || PathFor(sha256) is not { } path) return null;
        try
        {
            if (IsLink(_folder) || IsLink(path)) return null;
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            var size = stream.Length;
            if (size is 0 or > MaximumRecordBytes) return null;
            var record = new byte[(int)size];
            for (var offset = 0; offset < record.Length;)
            {
                var count = stream.Read(record, offset, record.Length - offset);
                if (count == 0) return null;
                offset += count;
            }
            if (stream.ReadByte() != -1) return null;
            var details = LegacyCardDetails.FromDer(_unprotect(record));
            return string.Equals(details.Sha256, sha256, StringComparison.OrdinalIgnoreCase) ? details : null;
        }
        catch (Exception error) when (Unavailable(error)) { return null; }
    }

    private string? PathFor(string sha256) =>
        _folder != null && sha256 is { Length: 64 } && sha256.All(Uri.IsHexDigit)
            ? Path.Combine(_folder, sha256.ToUpperInvariant() + Extension) : null;

    private static bool IsLink(string path) => (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0;

    private static bool Unavailable(Exception error) => error is IOException or UnauthorizedAccessException
        or SecurityException or CryptographicException or ArgumentException or NotSupportedException;
}
