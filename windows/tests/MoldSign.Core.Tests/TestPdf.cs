using System.Globalization;
using System.Text;
using System.Text.RegularExpressions;

namespace MoldSign.Core.Tests;

/// <summary>Small PDFs written from object bodies, with a correct classic cross-reference table.</summary>
internal static class TestPdf
{
    internal static byte[] Build(IReadOnlyList<(int Number, string Body)> objects, int root, string trailerExtra = "")
    {
        var text = new StringBuilder("%PDF-1.7\n%\u00E2\u00E3\u00CF\u00D3\n");
        var offsets = new Dictionary<int, int>();
        foreach (var (number, body) in objects)
        {
            offsets[number] = text.Length;
            text.Append(CultureInfo.InvariantCulture, $"{number} 0 obj\n{body}\nendobj\n");
        }
        var size = objects.Max(item => item.Number) + 1;
        var start = text.Length;
        text.Append(CultureInfo.InvariantCulture, $"xref\n0 {size}\n0000000000 65535 f \n");
        for (var number = 1; number < size; number++)
            text.Append(offsets.TryGetValue(number, out var offset)
                ? string.Create(CultureInfo.InvariantCulture, $"{offset:D10} 00000 n \n")
                : "0000000000 65535 f \n");
        text.Append(CultureInfo.InvariantCulture, $"trailer\n<< /Size {size} /Root {root} 0 R {trailerExtra} >>\nstartxref\n{start}\n%%EOF\n");
        // One character per byte, so the offsets counted above are byte offsets.
        return Encoding.Latin1.GetBytes(text.ToString());
    }

    /// <summary>
    /// <paramref name="count"/> pages (at most nine) of 600 x 800 points: page n, counted from 1, is object 9 + n.
    /// <paramref name="mark"/> makes two documents of the same length different files.
    /// </summary>
    internal static byte[] Pages(int count, string mark = "") => Build(
    [
        (1, $"<< /Type /Pages /Kids [{string.Join(" ", Enumerable.Range(10, count).Select(number => $"{number} 0 R"))}] /Count {count} /MediaBox [0 0 600 800] >>"),
        .. Enumerable.Range(10, count).Select(number => (number, "<< /Type /Page /Parent 1 0 R >>")),
        (20, $"<< /Type /Catalog /Pages 1 0 R /Mark ({mark}) >>"),
    ], root: 20);

    /// <summary>
    /// What a file shows on each of its pages, read back from the file itself: the kind and the rectangle of every
    /// annotation, as "/Widget 30.00000 680.00000 210.00000 760.00000", several on a page joined by "; ".
    /// </summary>
    internal static string[] Annotations(byte[] pdf)
    {
        var document = new PdfStructure(pdf);
        return [.. StampPdf.Pages(document, document.Catalog()).Select(page => string.Join("; ",
            (document.Resolve(page.Dict["/Annots"])?.ArrayValue ?? []).Select(item =>
            {
                var annotation = document.Resolve(item)?.DictValue ?? throw new InvalidDataException("An annotation is not a dictionary");
                var rectangle = document.Resolve(annotation["/Rect"])?.ArrayValue ?? throw new InvalidDataException("An annotation has no rectangle");
                return $"{annotation["/Subtype"]?.NameValue} " + string.Join(" ", rectangle.Select(number =>
                    (number.DoubleValue ?? double.NaN).ToString("F5", CultureInfo.InvariantCulture)));
            })))];
    }

    /// <summary>The update a signing call appended, as Latin-1 text.</summary>
    internal static string Update(byte[] signed, byte[] original) => Encoding.Latin1.GetString(signed.AsSpan(original.Length));

    /// <summary>Every ASCIIHex stream in <paramref name="text"/>, decoded.</summary>
    internal static List<string> HexStreams(string text)
    {
        var decoded = new List<string>();
        var at = 0;
        while (text.IndexOf("/Filter /ASCIIHexDecode", at, StringComparison.Ordinal) is var open and >= 0)
        {
            var start = text.IndexOf("stream\n", open, StringComparison.Ordinal);
            if (start < 0) break;
            start += 7;
            var end = text.IndexOf(">\nendstream", start, StringComparison.Ordinal);
            if (end < 0) break;
            decoded.Add(Encoding.UTF8.GetString(Convert.FromHexString(text.AsSpan(start, end - start))));
            at = end;
        }
        return decoded;
    }

    internal static int Count(string text, string part) => text.Split(part).Length - 1;

    /// <summary>The words a stamp draws, one line each, read back through its glyph-to-character map.</summary>
    internal static string StampText(string text)
    {
        var streams = HexStreams(text);
        var map = streams.First(stream => stream.Contains("beginbfchar", StringComparison.Ordinal));
        var characters = Regex.Matches(map, @"<([0-9A-F]{4})> <([0-9A-F]+)>").ToDictionary(entry => entry.Groups[1].Value,
            entry => Encoding.BigEndianUnicode.GetString(Convert.FromHexString(entry.Groups[2].Value)));
        var drawing = streams.First(stream => stream.StartsWith("q 0.65 G", StringComparison.Ordinal));
        return string.Join("\n", Regex.Matches(drawing, @"<([0-9A-F]*)> Tj").Select(line =>
            string.Concat(line.Groups[1].Value.Chunk(4).Select(glyph => characters[new string(glyph)]))));
    }
}
