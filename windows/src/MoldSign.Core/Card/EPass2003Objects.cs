using System.Buffers.Binary;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>Single-container STISC CardFS profile. Only metadata EFs can be followed, never a key handle.</summary>
internal sealed class EPass2003Objects
{
    private const ushort CertificateFile = 0x24C0, PublicFile = 0x2480, PrivateFile = 0x24A0;
    private const uint Class = 0, Value = 0x11, CertificateType = 0x80, KeyType = 0x100, Id = 0x102,
        Sign = 0x108, Modulus = 0x120, ModulusBits = 0x121, Exponent = 0x122, AlwaysAuthenticate = 0x202,
        Handle = 0x80000100;

    internal byte[] Certificate { get; }
    internal ushort PrivateHandle => 0xA020;

    private EPass2003Objects(byte[] certificate) => Certificate = certificate;

    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "Invalid ePass2003 signing objects.");

    internal static EPass2003Objects Load(byte[] directory, Func<ushort, int, byte[]> read)
    {
        var sizes = ObjectSizes(directory);
        Dictionary<uint, byte[]> ReadObject(ushort fid)
        {
            var data = read(fid, sizes[fid]);
            if (data.Length != sizes[fid]) throw Invalid();
            return Attributes(data);
        }

        var cert = ReadObject(CertificateFile);
        var pub = ReadObject(PublicFile);
        var priv = ReadObject(PrivateFile);
        static bool Word(Dictionary<uint, byte[]> obj, uint type, uint expected) =>
            obj.TryGetValue(type, out var bytes) && bytes.Length == 4 && BinaryPrimitives.ReadUInt32LittleEndian(bytes) == expected;
        static bool Matches(Dictionary<uint, byte[]> obj, uint type, ReadOnlySpan<byte> expected) =>
            obj.TryGetValue(type, out var bytes) && bytes.AsSpan().SequenceEqual(expected);

        if (!Word(cert, Class, 1) || !Word(cert, CertificateType, 0) || !Word(pub, Class, 2) || !Word(priv, Class, 3) ||
            !Word(pub, KeyType, 0) || !Word(priv, KeyType, 0) || !cert.TryGetValue(Id, out var id) ||
            id.Length != 20 || !id.AsSpan().ContainsAnyExcept((byte)0) || !Matches(pub, Id, id) || !Matches(priv, Id, id) ||
            !Matches(priv, Sign, [1]) || !Matches(priv, AlwaysAuthenticate, [0]) ||
            !Word(pub, Handle, 0x8000) || !Word(priv, Handle, 0xA020) ||
            !pub.TryGetValue(Modulus, out var modulus) || modulus.Length != 256 || (modulus[0] & 0x80) == 0 ||
            !Matches(priv, Modulus, modulus) || !Word(pub, ModulusBits, 2048) ||
            !Matches(pub, Exponent, [1, 0, 1]) || (priv.ContainsKey(Exponent) && !Matches(priv, Exponent, [1, 0, 1])) ||
            !cert.TryGetValue(Value, out var der) || !MatchesCertificate(der, modulus))
            throw Invalid();
        return new EPass2003Objects(der);
    }

    /// <summary>Validate all 50 records before the first read. Reject aliases and extra containers.</summary>
    private static Dictionary<ushort, int> ObjectSizes(ReadOnlySpan<byte> directory)
    {
        if (directory.Length != 1500) throw Invalid();
        var sizes = new Dictionary<ushort, int>();
        for (var i = 0; i < directory.Length; i += 30)
        {
            var entry = directory.Slice(i, 30);
            var fid = BinaryPrimitives.ReadUInt16LittleEndian(entry);
            if (fid == 0xFFFF) continue; // Directory label
            var folder = entry[2..12];
            ReadOnlySpan<byte> name = fid switch
            {
                CertificateFile => "cert0001\0\0\0\0\0"u8,
                PublicFile => "pubk0001\0\0\0\0\0"u8,
                PrivateFile => "prvk0001\0\0\0\0\0"u8,
                _ => [],
            };
            if (name.IsEmpty && !folder.StartsWith("pkcs11"u8)) continue;
            var used = BinaryPrimitives.ReadUInt16LittleEndian(entry[26..]);
            var allocated = BinaryPrimitives.ReadUInt16LittleEndian(entry[28..]);
            if (!folder.SequenceEqual("pkcs11\0\0\0\0"u8) || !entry[12..25].SequenceEqual(name) ||
                used is 0 or > 4096 || used > allocated || !sizes.TryAdd(fid, used)) throw Invalid();
        }
        if (sizes.Count != 3) throw Invalid();
        return sizes;
    }

    /// <summary>Castle uses little-endian 32-bit type and size pairs, starting with CKA_CLASS.</summary>
    private static Dictionary<uint, byte[]> Attributes(ReadOnlySpan<byte> data)
    {
        var values = new Dictionary<uint, byte[]>();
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

    private static bool MatchesCertificate(byte[] der, byte[] modulus)
    {
        try
        {
            using var certificate = SigningAsn.Certificate(der);
            if (!certificate.RawDataMemory.Span.SequenceEqual(der) || certificate.Version != 3 ||
                certificate.PublicKey.Oid.Value != "1.2.840.113549.1.1.1") return false;
            foreach (var usage in certificate.Extensions.OfType<X509KeyUsageExtension>())
                if ((usage.KeyUsages & (X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.NonRepudiation)) == 0)
                    return false;
            using var rsa = certificate.GetRSAPublicKey();
            if (rsa is null || rsa.KeySize != 2048) return false;
            var parameters = rsa.ExportParameters(false);
            return parameters.Exponent is [1, 0, 1] && parameters.Modulus.AsSpan().SequenceEqual(modulus);
        }
        catch (Exception e) when (e is CryptographicException or ArgumentException) { return false; }
    }
}
