using System;
using System.Buffers.Binary;
using System.IO;
using System.Linq;

namespace MoldSign.Legacy.Tests;

// Exercises the production frame helper, linked from App/Preview. The wire bytes are
// spelled out here independently, so a change to the format fails these tests. All
// inputs are synthetic bytes; no document is generated or parsed.
public sealed class PdfPreviewFrameTests
{
    private const int MaxBytes = 64 * 1024 * 1024;
    private const int MaxPages = 100_000;
    private static readonly byte[] Magic = { 0x9B, 0x45, 0x53, 0x42, 0x50, 0x56, 0x00, 0x01 };
    private static readonly byte[] Utf8Preamble = { 0xEF, 0xBB, 0xBF };
    private static readonly byte[] Utf16LittleEndianPreamble = { 0xFF, 0xFE };
    private static readonly byte[] Utf16BigEndianPreamble = { 0xFE, 0xFF };
    private static readonly byte[] Utf32LittleEndianPreamble = { 0xFF, 0xFE, 0x00, 0x00 };
    private static readonly byte[] Zero = { 0x00 };
    private static readonly byte[] BitFlips = { 0x01, 0x80, 0xFF };

    // Starts with bytes that look like preambles and text-mode traps, then every value.
    private static readonly byte[] Payload = Join(
        Utf8Preamble,
        Utf16LittleEndianPreamble,
        new byte[] { 0x0D, 0x0A, 0x1A, 0x00 },
        Enumerable.Range(0, 256).Select(value => (byte)value).ToArray());

    [Fact]
    public void WriteEmitsTheDocumentedFrameAndKeepsThePdfUnmodified()
    {
        using var output = new MemoryStream();
        PdfPreviewFrame.Write(output, 0x0102, Payload);
        var written = output.ToArray();

        Assert.Equal(Frame(0x0102, Payload), written);
        Assert.NotEqual(0xEF, written[0]);
        // Read as the former untagged header, the tag is not a valid page index.
        Assert.True(BinaryPrimitives.ReadInt32LittleEndian(written) >= MaxPages);
    }

    [Fact]
    public void WriteRefusesOutOfRangeRequestsWithoutEmittingAnything()
    {
        using var output = new MemoryStream();
        Assert.Throws<InvalidDataException>(() => PdfPreviewFrame.Write(output, -1, Payload));
        Assert.Throws<InvalidDataException>(() => PdfPreviewFrame.Write(output, MaxPages, Payload));
        Assert.Throws<InvalidDataException>(() => PdfPreviewFrame.Write(output, 0, Array.Empty<byte>()));
        Assert.Equal(0L, output.Length);
    }

    [Fact]
    public void AcceptsTheExactFrame() => AssertAccepted(Frame(7, Payload), 7, Payload);

    [Fact]
    public void AcceptsExactlyOneUtf8PreambleBeforeTheMagic() =>
        AssertAccepted(Join(Utf8Preamble, Frame(7, Payload)), 7, Payload);

    // The preamble case mirrors a text writer emitting its preamble on the pipe before
    // the parent writes the binary frame through the underlying stream.
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void ReadsBackWhatWriteProduced(bool preamble)
    {
        using var output = new MemoryStream();
        if (preamble) output.Write(Utf8Preamble, 0, Utf8Preamble.Length);
        PdfPreviewFrame.Write(output, MaxPages - 1, Payload);

        AssertAccepted(output.ToArray(), MaxPages - 1, Payload);
    }

    // The worker checks its job between the two steps, so the header step must stop
    // exactly at the payload.
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void HeaderIsValidatedWithoutConsumingThePayload(bool preamble)
    {
        var bytes = WithOptionalPreamble(preamble, Frame(3, Payload));
        using var input = new MemoryStream(bytes);

        PdfPreviewFrame.ReadHeader(input, out int index, out int length);

        Assert.Equal(3, index);
        Assert.Equal(Payload.Length, length);
        Assert.Equal((long)(bytes.Length - Payload.Length), input.Position);
    }

    // Header-only input: the largest legal length is accepted without any body existing.
    [Theory]
    [InlineData(0, 1)]
    [InlineData(MaxPages - 1, MaxBytes)]
    public void AcceptsBoundaryHeadersWithoutTouchingAPayload(int index, int length)
    {
        PdfPreviewFrame.Check(index, length);
        var input = new Trickle(Header(index, length));

        PdfPreviewFrame.ReadHeader(input, out int readIndex, out int readLength);

        Assert.Equal(index, readIndex);
        Assert.Equal(length, readLength);
        Assert.Equal(16, input.Reads);
    }

    [Theory]
    [InlineData(-1, 1)]
    [InlineData(int.MinValue, 1)]
    [InlineData(MaxPages, 1)]
    [InlineData(int.MaxValue, 1)]
    [InlineData(0, 0)]
    [InlineData(0, -1)]
    [InlineData(0, int.MinValue)]
    [InlineData(0, MaxBytes + 1)]
    [InlineData(0, int.MaxValue)]
    public void RejectsOutOfRangeHeadersBeforeAnyPayload(int index, int length)
    {
        Assert.Throws<InvalidDataException>(() => PdfPreviewFrame.Check(index, length));

        // Header-only input: the rejection cannot depend on, read or allocate a body.
        foreach (var bytes in new[] { Header(index, length), Join(Utf8Preamble, Header(index, length)) })
        {
            var input = new Trickle(bytes);
            Assert.Throws<InvalidDataException>(() => PdfPreviewFrame.ReadHeader(input, out _, out _));
            Assert.Equal(bytes.Length, input.Reads);
        }
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-1)]
    [InlineData(int.MinValue)]
    [InlineData(MaxBytes + 1)]
    [InlineData(int.MaxValue)]
    public void PayloadStepRejectsOutOfRangeLengthsWithoutReading(int length)
    {
        var input = new Trickle(Payload);
        Assert.Throws<InvalidDataException>(() => { PdfPreviewFrame.ReadPayload(input, length); });
        Assert.Equal(0, input.Reads);
    }

    // Covers an empty input, a lone or partial preamble, a partial magic, a partial
    // header and every short payload.
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void RejectsEveryTruncation(bool preamble)
    {
        var bytes = WithOptionalPreamble(preamble, Frame(3, Payload));
        for (int length = 0; length < bytes.Length; length++)
            AssertRejected(bytes.Take(length).ToArray());
    }

    [Fact]
    public void RejectsRepeatedPartialOrMisplacedUtf8Preambles()
    {
        var frame = Frame(0, Payload);
        AssertRejected(Join(Utf8Preamble, Utf8Preamble, frame));
        AssertRejected(Join(Utf8Preamble.Take(1).ToArray(), frame));
        AssertRejected(Join(Utf8Preamble.Take(2).ToArray(), frame));
        AssertRejected(Join(Utf8Preamble.Skip(1).ToArray(), frame));
        AssertRejected(Join(Utf8Preamble, Zero, frame));
        AssertRejected(Join(Zero, frame));
        // Between the magic and the fields rather than immediately before the magic.
        AssertRejected(Join(Magic, Utf8Preamble, Int32(0), Int32(Payload.Length), Payload));
    }

    [Fact]
    public void RejectsUtf16AndUtf32Input()
    {
        var frame = Frame(0, Payload);
        var widened = frame.SelectMany(value => new[] { value, (byte)0 }).ToArray();
        AssertRejected(Join(Utf16LittleEndianPreamble, frame));
        AssertRejected(Join(Utf16BigEndianPreamble, frame));
        AssertRejected(Join(Utf32LittleEndianPreamble, frame));
        AssertRejected(widened);
        AssertRejected(Join(Utf16LittleEndianPreamble, widened));
    }

    [Fact]
    public void RejectsAnyOtherMagicOrVersion()
    {
        for (int position = 0; position < Magic.Length; position++)
        {
            foreach (byte flip in BitFlips)
            {
                var frame = Frame(0, Payload);
                frame[position] ^= flip;
                AssertRejected(frame);
                AssertRejected(Join(Utf8Preamble, frame));
            }
        }

        var nextVersion = Frame(0, Payload);
        nextVersion[Magic.Length - 1] = 0x02;
        AssertRejected(nextVersion);
    }

    // Page indexes chosen so the former header shares zero, one and two leading bytes
    // with the magic.
    [Theory]
    [InlineData(0)]
    [InlineData(0x9B)]
    [InlineData(0x459B)]
    [InlineData(MaxPages - 1)]
    public void RejectsTheFormerUntaggedHeader(int index)
    {
        var legacy = Join(Int32(index), Int32(Payload.Length), Payload);
        AssertRejected(legacy);
        AssertRejected(Join(Utf8Preamble, legacy));
    }

    private static byte[] Int32(int value)
    {
        var bytes = new byte[4];
        BinaryPrimitives.WriteInt32LittleEndian(bytes, value);
        return bytes;
    }

    private static byte[] Join(params byte[][] parts) => parts.SelectMany(part => part).ToArray();

    private static byte[] Header(int index, int length) => Join(Magic, Int32(index), Int32(length));

    private static byte[] Frame(int index, byte[] pdf) => Join(Header(index, pdf.Length), pdf);

    private static byte[] WithOptionalPreamble(bool preamble, byte[] frame) =>
        preamble ? Join(Utf8Preamble, frame) : frame;

    // The same two steps as the worker: the whole header first, then the payload.
    private static (int Index, byte[] Pdf) Decode(Stream input)
    {
        PdfPreviewFrame.ReadHeader(input, out int index, out int length);
        return (index, PdfPreviewFrame.ReadPayload(input, length));
    }

    // A pipe may deliver everything at once or a byte at a time; both must agree.
    private static void AssertAccepted(byte[] bytes, int index, byte[] pdf)
    {
        foreach (Stream input in new Stream[] { new MemoryStream(bytes), new Trickle(bytes) })
        {
            var decoded = Decode(input);
            Assert.Equal(index, decoded.Index);
            Assert.Equal(pdf, decoded.Pdf);
            Assert.Equal((long)bytes.Length, input.Position);
        }
    }

    private static void AssertRejected(byte[] bytes)
    {
        Assert.Throws<InvalidDataException>(() => { Decode(new MemoryStream(bytes)); });
        Assert.Throws<InvalidDataException>(() => { Decode(new Trickle(bytes)); });
    }

    // Returns one byte per call and counts the calls.
    private sealed class Trickle : Stream
    {
        private readonly byte[] data;
        private int position;

        internal Trickle(byte[] data) => this.data = data;

        internal int Reads { get; private set; }

        public override bool CanRead => true;
        public override bool CanSeek => false;
        public override bool CanWrite => false;
        public override long Length => throw new NotSupportedException();

        public override long Position
        {
            get => position;
            set => throw new NotSupportedException();
        }

        public override int Read(byte[] buffer, int offset, int count)
        {
            Reads++;
            if (count == 0 || position == data.Length) return 0;
            buffer[offset] = data[position++];
            return 1;
        }

        public override void Flush() { }
        public override long Seek(long offset, SeekOrigin origin) => throw new NotSupportedException();
        public override void SetLength(long value) => throw new NotSupportedException();
        public override void Write(byte[] buffer, int offset, int count) => throw new NotSupportedException();
    }
}
