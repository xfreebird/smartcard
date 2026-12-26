using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Attributes = System.Collections.Generic.Dictionary<uint, byte[]>;

namespace MoldSign.Core;

/// <summary>One STISC CardFS identity. Only metadata EFs can be followed, never a key handle.</summary>
internal sealed class EPass2003Objects
{
    private const ushort CertificateFile = 0x24C0, PublicFile = 0x2480, PrivateFile = 0x24A0, MapFile = 0x2420;
    private const uint Class = 0, Value = 0x11, CertificateType = 0x80, KeyType = 0x100, Id = 0x102,
        Sign = 0x108, Modulus = 0x120, ModulusBits = 0x121, Exponent = 0x122, AlwaysAuthenticate = 0x202,
        Handle = 0x80000100;

    private readonly byte[] _certificate;
    private readonly string _id;
    private readonly ushort _publicHandle;
    internal byte[] Certificate => (byte[])_certificate.Clone();
    internal ushort PrivateHandle { get; }

    private EPass2003Objects(byte[] certificate, string id, ushort publicHandle, ushort privateHandle) =>
        (_certificate, _id, _publicHandle, PrivateHandle) = (certificate, id, publicHandle, privateHandle);

    internal bool Matches(byte[] der) => _certificate.AsSpan().SequenceEqual(der);
    internal bool SameBinding(EPass2003Objects other) =>
        _id == other._id && _publicHandle == other._publicHandle && PrivateHandle == other.PrivateHandle &&
        Matches(other._certificate);

    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "Invalid ePass2003 signing objects.");

    internal static EPass2003Objects Load(byte[] directory, Func<ushort, int, byte[]> read)
    {
        var identities = LoadAll(directory, read);
        return identities.Count == 1 ? identities[0] : throw Invalid();
    }

    internal static IReadOnlyList<EPass2003Objects> LoadAll(byte[] directory, Func<ushort, int, byte[]> read)
    {
        var sizes = ObjectSizes(directory);
        byte[] ReadFile(ushort fid)
        {
            var data = read(fid, sizes[fid]);
            return data.Length == sizes[fid] ? data : throw Invalid();
        }

        // The decimal file suffix and directory order carry no key binding. Join only on CKA_ID.
        Dictionary<string, Attributes> ReadClass(ushort first, uint expectedClass)
        {
            var result = new Dictionary<string, Attributes>(StringComparer.Ordinal);
            foreach (var fid in sizes.Keys.Where(f => (f & 0xFFE0) == first).Order())
            {
                var obj = ParseAttributes(ReadFile(fid));
                if (Word(obj, Class) != expectedClass || !obj.TryGetValue(Id, out var id) ||
                    id.Length is 0 or > 64 || !id.AsSpan().ContainsAnyExcept((byte)0) ||
                    !result.TryAdd(Convert.ToHexString(id), obj)) throw Invalid();
            }
            return result;
        }

        var certificates = ReadClass(CertificateFile, 1);
        var publicKeys = ReadClass(PublicFile, 2);
        var privateKeys = ReadClass(PrivateFile, 3);
        var identities = new List<EPass2003Objects>();
        var publicHandles = new HashSet<ushort>();
        var pairs = new Dictionary<uint, uint>();
        var seenCertificates = new List<byte[]>();
        foreach (var (id, cert) in certificates)
        {
            if (!publicKeys.TryGetValue(id, out var pub) || !privateKeys.TryGetValue(id, out var priv) ||
                Word(cert, CertificateType) != 0 || !cert.TryGetValue(Value, out var der) ||
                seenCertificates.Any(c => c.AsSpan().SequenceEqual(der)) ||
                Word(pub, KeyType) != 0 || Word(priv, KeyType) != 0 ||
                !pub.TryGetValue(Modulus, out var modulus) || modulus.Length != 256 || (modulus[0] & 0x80) == 0 ||
                !priv.TryGetValue(Modulus, out var privateModulus) || !privateModulus.AsSpan().SequenceEqual(modulus) ||
                Word(pub, ModulusBits) != 2048 || pub.GetValueOrDefault(Exponent) is not [1, 0, 1] ||
                (priv.TryGetValue(Exponent, out var exponent) && exponent is not [1, 0, 1]))
                throw Invalid();
            seenCertificates.Add(der);
            var pubHandle = KeyHandle(pub, 0x8000, 0x8FFF);
            var privHandle = KeyHandle(priv, 0xA020, 0xA0FF);
            if (!publicHandles.Add(pubHandle) || !pairs.TryAdd(privHandle, pubHandle)) throw Invalid();

            // Validate every triple, including those that cannot be used for signing.
            var canSign = Flag(priv, Sign);
            var requiresSeparateLogin = Flag(priv, AlwaysAuthenticate);
            if (ValidateCertificate(der, modulus) && canSign && !requiresSeparateLogin)
                identities.Add(new EPass2003Objects(der, id, pubHandle, privHandle));
        }
        if (pairs.Count > 1 && sizes.ContainsKey(MapFile)) CheckMap(ReadFile(MapFile), pairs);
        if (identities.Count == 0) throw Invalid();
        return identities;
    }

    private static uint Word(Attributes obj, uint type) =>
        obj.TryGetValue(type, out var bytes) && bytes.Length == 4 ? BinaryPrimitives.ReadUInt32LittleEndian(bytes) : throw Invalid();

    private static bool Flag(Attributes obj, uint type) => obj.GetValueOrDefault(type) switch
    {
        [0] => false,
        [1] => true,
        _ => throw Invalid(),
    };

    private static ushort KeyHandle(Attributes obj, uint min, uint max)
    {
        var handle = Word(obj, Handle);
        if (handle < min || handle > max || (handle & 0x1F) != 0) throw Invalid();
        return (ushort)handle;
    }

    /// <summary>Verify the optional map against all direct handle pairs, including expired keys.</summary>
    private static void CheckMap(ReadOnlySpan<byte> map, Dictionary<uint, uint> pairs)
    {
        if (map.Length < 32) throw Invalid();
        var offset = 32;
        for (; offset + 24 <= map.Length; offset += 24)
        {
            var priv = BinaryPrimitives.ReadUInt32LittleEndian(map[offset..]);
            var pub = BinaryPrimitives.ReadUInt32LittleEndian(map[(offset + 4)..]);
            if (priv == 0 && pub == 0) break;
            if (!pairs.Remove(priv, out var expected) || expected != pub) throw Invalid();
        }
        if (pairs.Count != 0 || map[offset..].ContainsAnyExcept((byte)0)) throw Invalid();
    }

    /// <summary>Validate all 50 records, aliases and allowed file classes before the first read.</summary>
    private static Dictionary<ushort, int> ObjectSizes(ReadOnlySpan<byte> directory)
    {
        if (directory.Length != 1500) throw Invalid();
        var sizes = new Dictionary<ushort, int>();
        var names = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < directory.Length; i += 30)
        {
            var entry = directory.Slice(i, 30);
            var fid = BinaryPrimitives.ReadUInt16LittleEndian(entry);
            if (fid == 0xFFFF) continue; // Directory label
            var folder = entry[2..12];
            var name = entry[12..25];
            if (fid == MapFile || (folder.StartsWith("internal"u8) && name.StartsWith("containermap"u8)))
            {
                if (fid != MapFile || !folder.SequenceEqual("internal\0\0"u8) || !name.SequenceEqual("containermap\0"u8))
                    throw Invalid();
            }
            else
            {
                ReadOnlySpan<byte> prefix = (fid & 0xFFE0) switch
                {
                    CertificateFile => "cert"u8,
                    PublicFile => "pubk"u8,
                    PrivateFile => "prvk"u8,
                    _ => [],
                };
                if (prefix.IsEmpty && !folder.StartsWith("pkcs11"u8)) continue;
                if (prefix.IsEmpty || !folder.SequenceEqual("pkcs11\0\0\0\0"u8) || !name.StartsWith(prefix) ||
                    name[8..].ContainsAnyExcept((byte)0)) throw Invalid();
                foreach (var b in name[4..8])
                    if (b is < (byte)'0' or > (byte)'9') throw Invalid();
                if (!names.Add(System.Text.Encoding.ASCII.GetString(name[..8]))) throw Invalid();
            }
            var used = BinaryPrimitives.ReadUInt16LittleEndian(entry[26..]);
            var allocated = BinaryPrimitives.ReadUInt16LittleEndian(entry[28..]);
            if (used is 0 or > 4096 || used > allocated || !sizes.TryAdd(fid, used)) throw Invalid();
        }
        int Count(ushort first) => sizes.Keys.Count(fid => (fid & 0xFFE0) == first);
        var count = Count(CertificateFile);
        // A020, A040, ... A0E0 are the seven distinct private handles in this profile.
        if (count is 0 or > 7 || Count(PublicFile) != count || Count(PrivateFile) != count) throw Invalid();
        return sizes;
    }

    /// <summary>Castle uses little-endian 32-bit type and size pairs, starting with CKA_CLASS.</summary>
    private static Attributes ParseAttributes(ReadOnlySpan<byte> data)
    {
        var values = new Attributes();
        while (!data.IsEmpty)
        {
            if (data.Length < 8) throw Invalid();
            var type = BinaryPrimitives.ReadUInt32LittleEndian(data);
            var length = BinaryPrimitives.ReadUInt32LittleEndian(data[4..]);
            data = data[8..];
            if ((values.Count == 0 && type != Class) || length > data.Length ||
                !values.TryAdd(type, data[..(int)length].ToArray())) throw Invalid();
            data = data[(int)length..];
        }
        return values;
    }

    /// <summary>Malformed or mismatched metadata is fatal. A valid encryption-only leaf is ineligible.</summary>
    private static bool ValidateCertificate(byte[] der, byte[] modulus)
    {
        try
        {
            using var certificate = SigningAsn.Certificate(der);
            if (!certificate.RawDataMemory.Span.SequenceEqual(der) || certificate.Version != 3 ||
                certificate.PublicKey.Oid.Value != "1.2.840.113549.1.1.1") throw Invalid();
            using var rsa = certificate.GetRSAPublicKey();
            if (rsa is null || rsa.KeySize != 2048) throw Invalid();
            var parameters = rsa.ExportParameters(false);
            if (parameters.Exponent is not [1, 0, 1] || !parameters.Modulus.AsSpan().SequenceEqual(modulus)) throw Invalid();
            return certificate.Extensions.OfType<X509KeyUsageExtension>().All(usage =>
                (usage.KeyUsages & (X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.NonRepudiation)) != 0);
        }
        catch (Exception e) when (e is CryptographicException or ArgumentException) { throw Invalid(); }
    }
}
