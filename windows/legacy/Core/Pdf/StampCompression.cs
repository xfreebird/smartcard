using System.Buffers.Binary;
using System.IO.Compression;

namespace MoldSign.Core;

// CLR 4's DeflateStream supplies the raw payload. PNG IDAT and PDF FlateDecode use RFC 1950 framing.
internal static class StampCompression
{
    internal static void Write(Stream output, byte[] data)
    {
        output.WriteByte(0x78);
        output.WriteByte(0x9c);
        using (var deflater = new DeflateStream(output, CompressionLevel.Optimal, leaveOpen: true))
            deflater.Write(data, 0, data.Length);
        Span<byte> checksum = stackalloc byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(checksum, Adler32(data));
        output.Write(checksum);
    }

    internal static bool ValidTrailer(MemoryStream input, byte[] rows) =>
        input.Length >= 6 && input.Position == input.Length &&
        BinaryPrimitives.ReadUInt32BigEndian(input.GetBuffer().AsSpan((int)input.Length - 4, 4)) == Adler32(rows);

    private static uint Adler32(byte[] data)
    {
        uint a = 1, b = 0;
        foreach (var value in data)
        {
            a = (a + value) % 65521;
            b = (b + a) % 65521;
        }
        return (b << 16) | a;
    }
}
