using System.Security.Cryptography;
using System.Text;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.Core;

/// <summary>DPAPI protects both the local identity and the authenticated pairing list.
/// A copied or unprotected public key is never accepted as a trusted pairing.</summary>
internal sealed class LegacyPhoneStore : IPhoneSignerStore
{
    private const int MaxStore = 1024 * 1024;
    private readonly string _folder;
    private readonly Func<string, byte[], bool, byte[]> _protect;
    internal bool Verified { get; }
    private PhoneSignerIdentityKey? _identity;
    private IReadOnlyList<PhoneSignerPeer> _peers = [];

    public LegacyPhoneStore() : this(DefaultFolder(), Protect) { }

    private static string DefaultFolder()
    {
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        return string.IsNullOrWhiteSpace(local) ? "" : Path.Combine(local, "MoldSign", "Legacy", "PhoneSigner");
    }

    internal LegacyPhoneStore(string folder, Func<string, byte[], bool, byte[]> protect)
    {
        _folder = folder;
        _protect = protect;
        try
        {
            var data = Read("pairings");
            if (data == null)
            {
                // Only a complete reset removes both files. An unreadable key or a
                // partial deletion is not a confirmed removal of the last pairing.
                Verified = !Exists(Path.Combine(_folder, "identity"));
                return;
            }
            using var reader = new BinaryReader(new MemoryStream(data, writable: false), new UTF8Encoding(false, true));
            // Version 2 adds the USB token's family after each certificate.
            var version = reader.ReadInt32();
            if (version is not (1 or 2)) return;
            var identity = ReadIdentity();
            if (identity == null || !reader.ReadBytes(33).AsSpan().SequenceEqual(identity.PublicKey)) return;
            var count = reader.ReadInt32();
            if (count is < 0 or > 256) return;
            var peers = new List<PhoneSignerPeer>(count);
            for (var i = 0; i < count; i++)
            {
                var key = reader.ReadBytes(33);
                var name = reader.ReadString();
                var paired = DateTimeOffset.FromUnixTimeSeconds(reader.ReadInt64());
                var length = reader.ReadInt32();
                if (length is < 0 or > LegacyCardDetails.MaximumCertificateBytes ||
                    !PhoneSignerPrimitives.IsPoint(key) || peers.Any(p => p.Is(key)) ||
                    PhoneSignerContract.ScalarCount(name) is < 1 or > PhoneSignerContract.MaxNameLength) return;
                byte[]? certificate = length == 0 ? null : reader.ReadBytes(length);
                if (certificate?.Length != length && length != 0) return;
                var token = version == 2 ? TokenFamilies.FromId(reader.ReadString()) : null;
                peers.Add(new PhoneSignerPeer(key, name, paired, certificate, certificate == null ? null : token));
            }
            if (reader.BaseStream.Position != reader.BaseStream.Length) return;
            _peers = peers.AsReadOnly();
            _identity = identity;
            Verified = true;
        }
        catch (Exception) { _peers = []; }
    }

    public IReadOnlyList<PhoneSignerPeer> Peers => _peers;

    private PhoneSignerIdentityKey? ReadIdentity()
    {
        if (Read("identity") is not { } stored) return null;
        try { return new PhoneSignerIdentityKey(stored); }
        finally { CryptographicOperations.ZeroMemory(stored); }
    }

    public PhoneSignerIdentityKey? Identity()
    {
        if (_identity != null) return _identity;
        try
        {
            if (ReadIdentity() is { } existing) return _identity = existing;
            var key = new PhoneSignerIdentityKey();
            var bytes = key.Export();
            try { Write("identity", bytes, replace: false); }
            finally { CryptographicOperations.ZeroMemory(bytes); }
            return _identity = key;
        }
        catch (Exception) { return null; }
    }

    public void Save(IReadOnlyList<PhoneSignerPeer> peers)
    {
        try
        {
            if (_identity == null || peers.Count > 256) return;
            using var memory = new MemoryStream();
            using var writer = new BinaryWriter(memory, new UTF8Encoding(false, true), leaveOpen: true);
            // An older eSemnBun can still read the pairings of phones without a token.
            var tokens = peers.Any(peer => peer.Token != null);
            writer.Write(tokens ? 2 : 1);
            writer.Write(_identity.PublicKey);
            writer.Write(peers.Count);
            foreach (var peer in peers)
            {
                writer.Write(peer.Key);
                writer.Write(peer.Name);
                writer.Write(peer.PairedAt.ToUnixTimeSeconds());
                writer.Write(peer.Certificate?.Length ?? 0);
                if (peer.Certificate != null) writer.Write(peer.Certificate);
                if (tokens) writer.Write(peer.Certificate != null && peer.Token is { } token ? token.Id() : "");
            }
            writer.Flush();
            Write("pairings", memory.ToArray(), replace: true);
            _peers = peers.ToArray();
        }
        catch (Exception) { /* Memory-only pairing until Windows allows this profile to save. */ }
    }

    public void Reset()
    {
        _identity = null;
        _peers = [];
        if (_folder.Length == 0) return;
        foreach (var name in new[] { "identity", "pairings" })
        {
            try { CheckDirectory(); File.Delete(Path.Combine(_folder, name)); }
            catch (Exception) { }
        }
    }

    private void CheckDirectory()
    {
        if (_folder.Length == 0 || (File.GetAttributes(_folder) & FileAttributes.ReparsePoint) != 0)
            throw new IOException();
    }

    private static byte[] Protect(string name, byte[] data, bool seal)
    {
#if NETFRAMEWORK
        var purpose = Encoding.UTF8.GetBytes("eSemnBun legacy phone v1 " + name);
        return seal ? ProtectedData.Protect(data, purpose, DataProtectionScope.CurrentUser)
                    : ProtectedData.Unprotect(data, purpose, DataProtectionScope.CurrentUser);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    private static bool Exists(string path)
    {
        try { _ = File.GetAttributes(path); return true; }
        catch (Exception ex) when (ex is FileNotFoundException or DirectoryNotFoundException) { return false; }
    }

    private byte[]? Read(string name)
    {
        if (_folder.Length == 0) throw new IOException();
        var path = Path.Combine(_folder, name);
        if (!Exists(path)) return null;
        CheckDirectory();
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException();
        using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        var length = stream.Length;
        if (length is < 1 or > MaxStore) throw new InvalidDataException();
        using var reader = new BinaryReader(stream);
        var bytes = reader.ReadBytes((int)length);
        if (bytes.Length != length) throw new EndOfStreamException();
        return _protect(name, bytes, false);
    }

    private void Write(string name, byte[] data, bool replace)
    {
        if (_folder.Length == 0 || data.Length > MaxStore) throw new IOException();
        var bytes = _protect(name, data, true);
        if (bytes.Length > MaxStore) throw new IOException();
        Directory.CreateDirectory(_folder);
        CheckDirectory();
        var path = Path.Combine(_folder, name);
        var temporary = Path.Combine(_folder, Path.GetRandomFileName());
        var created = false;
        try
        {
            using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                file.Write(bytes, 0, bytes.Length);
                file.Flush(true);
            }
            if (replace && File.Exists(path))
            {
                if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException();
                File.Replace(temporary, path, null);
            }
            else File.Move(temporary, path);
            created = false;
        }
        finally { if (created) File.Delete(temporary); }
    }
}
