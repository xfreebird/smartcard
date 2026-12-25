using System.Buffers.Binary;
using System.IO.Compression;
using System.Security.Cryptography;

namespace MoldSign.Core;

/// <summary>One public Windows minidriver certificate joined to its active container, signing key and PIN.</summary>
internal sealed record IDPrimeIdentity(byte[] Der, ushort File, int Slot, bool Exchange, byte KeyReference,
    byte PinReference, int SignatureBytes, byte[] Container)
{
    internal const int CertificateLimit = 8192;
    private const int ContainerSize = 86;
    private const int EntrySize = 21;

    internal bool SameBinding(IDPrimeIdentity other) =>
        File == other.File && Slot == other.Slot && Exchange == other.Exchange &&
        KeyReference == other.KeyReference && PinReference == other.PinReference &&
        Container.AsSpan().SequenceEqual(other.Container) && Der.AsSpan().SequenceEqual(other.Der);

    private readonly record struct Binding(byte Key, byte Pin);

    private static Dictionary<int, Binding> ReadReferences(byte[]? file)
    {
        if (file is null || file.Length is < 8 or > 256 * 8 || file.Length % 8 != 0) throw Invalid();
        var keys = new HashSet<byte>();
        var bindings = new Dictionary<int, Binding>();
        for (var offset = 0; offset < file.Length; offset += 8)
        {
            var row = file.AsSpan(offset, 8);
            if (row[0] == 0) continue;
            byte pin = row[7] switch { 1 => 0x11, 3 => 0x83, _ => throw Invalid() };
            if (row[1] is 0 or 0xFF || !keys.Add(row[1]) || !bindings.TryAdd(row[2], new Binding(row[1], pin)))
                throw Invalid();
        }
        return bindings;
    }

    internal static IReadOnlyList<IDPrimeIdentity> Read(IDPrimeProfile profile, byte[] containers,
        byte[]? references, byte[] index, Func<ushort, byte[]> readCertificate)
    {
        if ((profile == IDPrimeProfile.Md940) != (references is not null) ||
            containers.Length is < ContainerSize or > 100 * ContainerSize || containers.Length % ContainerSize != 0 ||
            index.Length is < 1 or > 8192 || index[0] == 0 || index.Length < 1 + index[0] * EntrySize ||
            index.AsSpan(1 + index[0] * EntrySize).ContainsAnyExcept((byte)0)) throw Invalid();
        var bindings = profile == IDPrimeProfile.Md940 ? ReadReferences(references) : null;
        var files = new HashSet<ushort>();
        var keys = new HashSet<byte>();
        var seen = new HashSet<string>(StringComparer.Ordinal);
        var identities = new List<IDPrimeIdentity>();
        var candidates = 0;
        for (var i = 0; i < index[0]; i++)
        {
            var row = index.AsSpan(1 + i * EntrySize, EntrySize);
            var file = BinaryPrimitives.ReadUInt16BigEndian(row);
            if (!files.Add(file)) throw Invalid();
            if (!row[12..].StartsWith("mscp\0"u8)) continue;
            var exchange = row[4..7].SequenceEqual("kxc"u8);
            if (!exchange && !row[4..7].SequenceEqual("ksc"u8)) continue;
            var expectedLength = BinaryPrimitives.ReadUInt16BigEndian(row[2..]);
            if (++candidates > 32 || expectedLength > CertificateLimit ||
                row[7] is < 48 or > 57 || row[8] is < 48 or > 57 || row[9] != 0 ||
                file is 0 or 5 or 0x0101 or >= 0x0201 and <= 0x0204 or 0x3F00 or 0x3FFF or 0xFFFF)
                throw Invalid();
            var slot = (row[7] - '0') * 10 + row[8] - '0';
            if (slot >= containers.Length / ContainerSize) continue;
            // Deleted entries retain their positions. Never renumber the remaining containers.
            var container = containers.AsSpan(slot * ContainerSize, ContainerSize);
            if (container[0] == 0 || (container[80] & 1) == 0) continue;
            Binding binding;
            if (bindings is not null)
            {
                if (!bindings.TryGetValue(slot, out binding)) continue;
            }
            else
            {
                var first = profile == IDPrimeProfile.Md930 && !exchange ? 0x11 : 0x10;
                binding = new Binding((byte)(first + 2 * slot), 0x11);
            }
            if (!keys.Add(binding.Key)) throw Invalid();
            var encoded = readCertificate(file);
            var der = CertificateBytes(encoded);
            if (expectedLength != 0 && expectedLength != encoded.Length && expectedLength != der.Length)
                throw Invalid();
            if (!seen.Add(Convert.ToHexString(SHA256.HashData(der)))) throw Invalid();
            var expectedBits = BinaryPrimitives.ReadUInt16LittleEndian(container[(exchange ? 84 : 82)..]);
            var signatureBytes = UsbTokenTrust.SignatureSize(der, expectedBits);
            // The plain MD 930 advertises RSA-2048 and RSA-4096 only. 930 Plus and 940 add RSA-3072.
            if (signatureBytes == 0 || (profile == IDPrimeProfile.Md930 && signatureBytes == 384)) continue;
            identities.Add(new IDPrimeIdentity(der, file, slot, exchange, binding.Key, binding.Pin,
                signatureBytes, container.ToArray()));
        }
        return identities;
    }

    /// <summary>Plain DER or the minidriver's 01 00, little-endian length and zlib stream.</summary>
    internal static byte[] CertificateBytes(byte[] file)
    {
        if (file.Length is < 4 or > CertificateLimit) throw Invalid();
        if (file[0] == 0x30) return file;
        if (file is not [1, 0, ..] || file.Length < 10) throw Invalid();
        var length = BinaryPrimitives.ReadUInt16LittleEndian(file.AsSpan(2));
        if (length is < 4 or > CertificateLimit) throw Invalid();
        var result = new byte[length];
        try
        {
            using var input = new MemoryStream(file, 4, file.Length - 4, writable: false);
            using var inflater = new ZLibStream(input, CompressionMode.Decompress);
            inflater.ReadExactly(result);
            if (inflater.ReadByte() != -1 || input.Position != input.Length || result[0] != 0x30) throw Invalid();
            // Some runtimes return EOF even when the trailer was cut short.
            uint a = 1, b = 0;
            foreach (var value in result)
            {
                a = (a + value) % 65521;
                b = (b + a) % 65521;
            }
            if (BinaryPrimitives.ReadUInt32BigEndian(file.AsSpan(^4)) != (b << 16 | a)) throw Invalid();
            return result;
        }
        catch (Exception error) when (error is IOException or InvalidDataException) { throw Invalid(); }
    }

    private static CardException Invalid() => new(CardErrorKind.UnexpectedResponse, "Invalid SafeNet IDPrime signing metadata.");
}
