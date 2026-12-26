global using ZLibStream = MoldSign.Core.LegacyInflater;
using System.IO.Compression;

namespace MoldSign.Core;

// .NET Framework only supplies raw DEFLATE. The shared IDPrime reader checks
// the Adler-32 trailer itself. The PDF reader deliberately tolerates a bad
// checksum. Both callers bound the decoded length independently.
internal sealed class LegacyInflater : DeflateStream
{
    private readonly MemoryStream _input;

    internal LegacyInflater(MemoryStream input, CompressionMode mode)
        : base(SkipHeader(input), mode) => _input = input;

    private static Stream SkipHeader(MemoryStream input)
    {
        int cmf = input.ReadByte(), flg = input.ReadByte();
        if (cmf < 0 || flg < 0 || (cmf & 15) != 8 || cmf > 0x78 ||
            (cmf * 256 + flg) % 31 != 0 || (flg & 0x20) != 0)
            throw new InvalidDataException();
        return input;
    }

#if NETFRAMEWORK
    internal void ReadExactly(byte[] output)
    {
        for (var offset = 0; offset < output.Length;)
        {
            var count = Read(output, offset, output.Length - offset);
            if (count == 0) throw new EndOfStreamException();
            offset += count;
        }
    }
#endif

    public override int ReadByte()
    {
        var value = base.ReadByte();
        // DeflateStream may read ahead into the four-byte trailer. Consume
        // only the remaining trailer so IDPrime can still reject extra input.
        if (value < 0 && _input.Length - _input.Position <= 4) _input.Position = _input.Length;
        return value;
    }
}
