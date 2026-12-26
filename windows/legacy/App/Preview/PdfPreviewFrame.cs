using System;
using System.IO;

namespace MoldSign.Legacy;

// Request frame for the one-shot PDF preview worker, parent to worker standard input:
//
//   9B 45 53 42 50 56 00   tag; neither text nor any text-encoding preamble
//   01                     protocol version
//   int32, little endian   page index, 0 <= index < MaxPages
//   int32, little endian   PDF length, 1 <= length <= MaxBytes
//   byte[length]           the PDF, unmodified
//
// On .NET Framework, Process.Start wraps a redirected standard input in a text writer
// that uses the parent's console input encoding, and may therefore emit that encoding's
// preamble ahead of the first byte written through BaseStream. Exactly one UTF-8
// preamble (EF BB BF) immediately before the tag is tolerated. A partial, repeated or
// different preamble, any other tag or version and the former untagged header are
// rejected; read as that former header, the tag is an out-of-range page index.
internal static class PdfPreviewFrame
{
    internal const int MaxBytes = 64 * 1024 * 1024;
    internal const int MaxPages = 100_000;

    private const int PreambleLength = 3;
    private const int HeaderLength = 16;
    private static readonly byte[] Magic = { 0x9B, 0x45, 0x53, 0x42, 0x50, 0x56, 0x00, 0x01 };

    internal static void Check(int pageIndex, int length)
    {
        if (pageIndex < 0 || pageIndex >= MaxPages || length <= 0 || length > MaxBytes) throw Invalid();
    }

    // Emits nothing unless the request is in range.
    internal static void Write(Stream output, int pageIndex, byte[] pdf)
    {
        Check(pageIndex, pdf.Length);
        var header = new byte[HeaderLength];
        Buffer.BlockCopy(Magic, 0, header, 0, Magic.Length);
        Put(header, Magic.Length, pageIndex);
        Put(header, Magic.Length + 4, pdf.Length);
        output.Write(header, 0, header.Length);
        output.Write(pdf, 0, pdf.Length);
        output.Flush();
    }

    // Consumes the header and nothing after it, and validates all of it. The caller can
    // run its own checks before deciding to read the payload.
    internal static void ReadHeader(Stream input, out int pageIndex, out int length)
    {
        var header = new byte[HeaderLength];
        Fill(input, header, 0, PreambleLength);
        int have = PreambleLength;
        // Discard at most one preamble. A second one fails the comparison below.
        if (header[0] == 0xEF && header[1] == 0xBB && header[2] == 0xBF) have = 0;
        Fill(input, header, have, Magic.Length - have);
        for (int i = 0; i < Magic.Length; i++)
            if (header[i] != Magic[i]) throw Invalid();
        Fill(input, header, Magic.Length, HeaderLength - Magic.Length);
        pageIndex = Get(header, Magic.Length);
        length = Get(header, Magic.Length + 4);
        Check(pageIndex, length);
    }

    // The length is checked again before anything is allocated or read.
    internal static byte[] ReadPayload(Stream input, int length)
    {
        if (length <= 0 || length > MaxBytes) throw Invalid();
        var pdf = new byte[length];
        Fill(input, pdf, 0, length);
        return pdf;
    }

    // A pipe may return fewer bytes than requested; end of input is a truncated frame.
    private static void Fill(Stream input, byte[] buffer, int offset, int count)
    {
        while (count > 0)
        {
            int read = input.Read(buffer, offset, count);
            if (read <= 0 || read > count) throw Invalid();
            offset += read;
            count -= read;
        }
    }

    private static int Get(byte[] buffer, int offset) =>
        buffer[offset] | buffer[offset + 1] << 8 | buffer[offset + 2] << 16 | buffer[offset + 3] << 24;

    private static void Put(byte[] buffer, int offset, int value)
    {
        buffer[offset] = (byte)(value & 0xFF);
        buffer[offset + 1] = (byte)((value >> 8) & 0xFF);
        buffer[offset + 2] = (byte)((value >> 16) & 0xFF);
        buffer[offset + 3] = (byte)((value >> 24) & 0xFF);
    }

    // No request data in the message.
    private static InvalidDataException Invalid() => new("Invalid PDF preview frame.");
}
