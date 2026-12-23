using System.Globalization;
using System.IO.Compression;
using System.Security.Cryptography.X509Certificates;
using System.Security.Cryptography;
using System.Text.Json;
using System.Text;

namespace MoldSign.Core.Tests;

/// <summary>The structure reader and the update writer on their own: syntax, filters, and the limits that stop a hostile file.</summary>
public sealed class PdfStructureTests : IClassFixture<PdfStructureTests.Signer>
{
    /// <summary>One key for the whole class: making one takes longer than any of these tests.</summary>
    public sealed class Signer : IDisposable
    {
        internal SigningCoreTests.TestIdentity Identity { get; } = new();
        internal SigningCoreTests.FakePki Pki { get; }

        public Signer() => Pki = new SigningCoreTests.FakePki(Identity);

        public void Dispose()
        {
            Pki.Dispose();
            Identity.Dispose();
        }
    }

    private readonly SigningCoreTests.TestIdentity _identity;
    private readonly SigningCoreTests.FakePki _pki;
    private readonly int _signCallsBefore;

    public PdfStructureTests(Signer signer)
    {
        (_identity, _pki) = (signer.Identity, signer.Pki);
        _signCallsBefore = _identity.SignCalls;
    }

    private static byte[] Latin1(string text) => Encoding.Latin1.GetBytes(text);

    private static PdfValue Parse(string text) => new PdfParser(Latin1(text)).Value() ?? throw new InvalidOperationException("not a PDF object");

    private static byte[] Deflated(byte[] data)
    {
        using var output = new MemoryStream();
        using (var zlib = new ZLibStream(output, CompressionLevel.Optimal, leaveOpen: true)) zlib.Write(data);
        return output.ToArray();
    }

    private static void AssertDamaged(Action action)
    {
        var error = Assert.Throws<CardException>(action);
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.Equal(PdfSigningFailure.Damaged, error.Message);
    }

    [Fact]
    public void Objects_are_written_back_as_they_were_read()
    {
        foreach (var source in (string[])["<</Type/Catalog/Pages 2 0 R>>", "[1 -2.50 +3 .5 true false null(a\\)b)<0A ff>/Name#20x]",
                     "<</A<</B[<</C(nested (parentheses) \\( here)>>]>>/D 12 0 R/E 12>>", "(line\\\nbreak)", "<</Kids[3 0 R 4 0 R]/Count 2>>"])
            Assert.Equal(source, Parse(source).Serialized);
        // White space and comments go; the tokens stay.
        Assert.Equal("<</Type/Catalog/Pages 2 0 R/Count 1>>", Parse("<< /Type /Catalog % a comment >>\n /Pages 2 0 R\r\n/Count 1 >>").Serialized);
        // Bytes outside ASCII in a name or a string are the bytes of the file, not characters to encode again.
        Assert.Equal(Latin1("<</N\u00E9(\u00FF\u0080)>>"), Latin1(Parse("<</N\u00E9 (\u00FF\u0080)>>").Serialized));
    }

    [Fact]
    public void References_numbers_and_names_are_told_apart()
    {
        Assert.Equal((12, 3), Parse("12 3 R").RefValue);
        Assert.Null(Parse("12 3 Rx").RefValue);
        Assert.Null(Parse("+12 0 R").RefValue);
        Assert.Null(Parse("-1 0 R").RefValue);
        Assert.Equal(12, Parse("12 0 obj").IntValue);
        Assert.Equal(-2.5, Parse("-2.50").DoubleValue);
        Assert.Equal(.5, Parse(".5").DoubleValue);
        Assert.Equal(4, Parse("4.").DoubleValue);
        Assert.Null(Parse("4.0").IntValue);
        Assert.Null(new PdfParser(Latin1("1e3")).Value());
        Assert.Null(new PdfParser(Latin1("--1")).Value());
        Assert.Equal("/A B", Parse("/A#20B").NameValue);
        var dict = Parse("<</A#42 1 /AB 2 /C 3>>").DictValue!;
        Assert.Equal(2, dict["/AB"]!.IntValue);   // the last of two equal keys counts
        Assert.Equal("<</A#42 9/C 3>>", dict.With("/AB", PdfValue.Number(9)).Serialized);   // the first keeps its place and spelling
        Assert.Equal("<</C 3>>", dict.With("/AB", null).Serialized);
        Assert.Equal("<</A#42 1/AB 2/C 3/D/x>>", dict.With("/D", PdfValue.Name("/x")).Serialized);
        Assert.Equal("<</A#42 1/AB 2/C 3>>", dict.Serialized);
    }

    [Fact]
    public void Strings_are_read_as_text_and_written_for_every_reader()
    {
        Assert.Equal("a(b)c\\\n\r\t\b\f", Parse("(a\\(b\\)c\\\\\\n\\r\\t\\b\\f)").TextValue);
        Assert.Equal("AB8\u00FF88", Parse("(\\101\\1028\\377\\708)").TextValue);   // octal codes of one to three digits
        Assert.Equal("A\nB", Parse("(A\r\nB)").TextValue);
        Assert.Equal("AB", Parse("(A\\\r\nB)").TextValue);
        Assert.Equal("Hello", Parse("<48 65 6C6c 6F>").TextValue);
        Assert.Equal("Hp", Parse("<487>").TextValue);   // an odd digit count ends in zero
        Assert.Equal("Ță\uD83D\uDE00", Parse("<FEFF021A0103D83DDE00>").TextValue);
        Assert.Equal("Signature1", Parse("( Signature1)").TextValue!.TrimStart());
        Assert.Null(Parse("12").TextValue);
        Assert.Equal("(MoldSign Signature)", PdfValue.TextString("MoldSign Signature").Serialized);
        Assert.Equal("(a \\(b\\) \\\\ c\\r\\n)", PdfValue.TextString("a (b) \\ c\r\n").Serialized);
        Assert.Equal("<FEFF0041021A>", PdfValue.TextString("AȚ").Serialized);
        Assert.Equal("AȚ", Parse(PdfValue.TextString("AȚ").Serialized).TextValue);
        Assert.Equal("a (b) \\ c\r\n", Parse(PdfValue.TextString("a (b) \\ c\r\n").Serialized).TextValue);
    }

    [Fact]
    public void Nesting_deeper_than_any_real_file_is_refused_without_exhausting_the_stack()
    {
        Assert.NotNull(new PdfParser(Latin1(new string('[', 150) + new string(']', 150))).Value());
        Assert.Null(new PdfParser(Latin1(new string('[', 100_000) + new string(']', 100_000))).Value());
        Assert.Null(new PdfParser(Latin1(string.Concat(Enumerable.Repeat("<</A", 100_000)))).Value());
        var deep = TestPdf.Build([(1, "<< /Type /Catalog /Pages 2 0 R /X " + new string('[', 50_000) + new string(']', 50_000) + " >>"),
            (2, "<< /Type /Pages /Kids [] /Count 0 >>")], root: 1);
        AssertDamaged(() => _ = new PdfStructure(deep));
    }

    [Fact]
    public void Compressed_data_is_bounded_and_a_wrong_checksum_is_tolerated()
    {
        var data = Enumerable.Range(0, 100_000).Select(index => (byte)(index * 7)).ToArray();
        var packed = Deflated(data);
        Assert.Equal(data, PdfStructure.Inflate(packed));
        Assert.Equal(data, PdfStructure.Inflate(packed, limit: data.Length));
        AssertDamaged(() => PdfStructure.Inflate(packed, limit: data.Length - 1));
        AssertDamaged(() => PdfStructure.Inflate(Deflated(new byte[4 << 20]), limit: 1 << 20));   // a small file that grows
        var wrongChecksum = (byte[])packed.Clone();
        wrongChecksum[^1] ^= 0xFF;
        Assert.Equal(data, PdfStructure.Inflate(wrongChecksum));   // as the Swift core, which does not check it
        Assert.Equal(data, PdfStructure.Inflate(packed[..^4]));
        AssertDamaged(() => PdfStructure.Inflate([]));
        AssertDamaged(() => PdfStructure.Inflate([0x78]));
        AssertDamaged(() => PdfStructure.Inflate([0x78, 0x9D, 1, 2, 3]));         // header check bits
        AssertDamaged(() => PdfStructure.Inflate([0x78, 0xBB, 0, 0, 0, 0, 1]));   // preset dictionary
        AssertDamaged(() => PdfStructure.Inflate([0x1F, 0x8B, 8, 0, 0, 0]));      // gzip, not zlib
        AssertDamaged(() => PdfStructure.Inflate([0x78, 0x9C, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF]));
    }

    /// <summary>Three objects and a cross-reference stream whose rows go through <paramref name="encode"/>.</summary>
    private static byte[] StreamFile(Func<byte[], byte[]> encode, string entries, int offsetWidth = 2)
    {
        var text = new StringBuilder("%PDF-1.5\n");
        var offsets = new List<int>();
        foreach (var body in (string[])["<</Type/Catalog/Pages 2 0 R>>", "<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 200 200]>>", "<</Type/Page/Parent 2 0 R>>"])
        {
            offsets.Add(text.Length);
            text.Append(CultureInfo.InvariantCulture, $"{offsets.Count} 0 obj\n{body}\nendobj\n");
        }
        offsets.Add(text.Length);
        var rows = new List<byte> { 0 };
        rows.AddRange(new byte[offsetWidth]);
        rows.Add(0xFF);
        foreach (var offset in offsets)
        {
            rows.Add(1);
            for (var shift = (offsetWidth - 1) * 8; shift >= 0; shift -= 8) rows.Add((byte)((long)offset >> shift));
            rows.Add(0);
        }
        var data = encode([.. rows]);
        var head = Latin1(text + string.Create(CultureInfo.InvariantCulture,
            $"4 0 obj\n<</Type/XRef/Size 5/W[1 {offsetWidth} 1]/Root 1 0 R{entries}/Length {data.Length}>>\nstream\n"));
        return [.. head, .. data, .. Latin1(string.Create(CultureInfo.InvariantCulture, $"\nendstream\nendobj\nstartxref\n{offsets[^1]}\n%%EOF\n"))];
    }

    private static byte[] Hex(byte[] data) => Latin1(Convert.ToHexString(data) + ">");

    /// <summary>PNG rows of <paramref name="columns"/> bytes, each written with the next of the five row filters.</summary>
    private static byte[] PngRows(byte[] data, int columns, int firstKind = 0)
    {
        var output = new List<byte>();
        var previous = new byte[columns];
        for (var row = 0; row * columns < data.Length; row++)
        {
            var current = data.AsSpan(row * columns, columns).ToArray();
            var kind = (firstKind + row) % 5;
            output.Add((byte)kind);
            for (var index = 0; index < columns; index++)
            {
                int left = index > 0 ? current[index - 1] : 0, up = previous[index], corner = index > 0 ? previous[index - 1] : 0;
                var estimate = left + up - corner;
                var paeth = Math.Abs(estimate - left) <= Math.Abs(estimate - up) && Math.Abs(estimate - left) <= Math.Abs(estimate - corner) ? left
                    : Math.Abs(estimate - up) <= Math.Abs(estimate - corner) ? up : corner;
                var predicted = kind switch { 1 => left, 2 => up, 3 => (left + up) / 2, 4 => paeth, _ => 0 };
                output.Add(unchecked((byte)(current[index] - predicted)));
            }
            previous = current;
        }
        return [.. output];
    }

    public static TheoryData<string> Encodings() => ["plain", "hex", "hex-spaced", "flate", "flate-short-name", "hex-then-flate", "flate-params-null",
        "png-0", "png-1", "png-2", "png-3", "png-4", "png-in-array", "predictor-1", "wide-offsets"];

    [Theory]
    [MemberData(nameof(Encodings))]
    public void Cross_reference_streams_are_read_through_their_filters(string encoding)
    {
        var pdf = encoding switch
        {
            "plain" => StreamFile(rows => rows, ""),
            "hex" => StreamFile(Hex, "/Filter/ASCIIHexDecode"),
            "hex-spaced" => StreamFile(rows => Latin1(string.Join("\n", Convert.ToHexString(rows).ToLowerInvariant().Chunk(7).Select(part => new string(part))) + " >"), "/Filter/AHx"),
            "flate" => StreamFile(Deflated, "/Filter/FlateDecode"),
            "flate-short-name" => StreamFile(Deflated, "/Filter[/Fl]"),
            "hex-then-flate" => StreamFile(rows => Hex(Deflated(rows)), "/Filter[/ASCIIHexDecode/FlateDecode]"),
            "flate-params-null" => StreamFile(Deflated, "/Filter/FlateDecode/DecodeParms null"),
            "png-in-array" => StreamFile(rows => Hex(Deflated(PngRows(rows, 4))), "/Filter[/AHx/Fl]/DecodeParms[null<</Predictor 12/Columns 4>>]"),
            "predictor-1" => StreamFile(Deflated, "/Filter/FlateDecode/DecodeParms<</Predictor 1/Columns 4>>"),
            "wide-offsets" => StreamFile(rows => Deflated(PngRows(rows, 10, 2)), "/Filter/FlateDecode/DecodeParms<</Predictor 15/Columns 10>>", offsetWidth: 8),
            _ => StreamFile(rows => Deflated(PngRows(rows, 4, int.Parse(encoding[4..], CultureInfo.InvariantCulture))),
                string.Create(CultureInfo.InvariantCulture, $"/Filter/FlateDecode/DecodeParms<</Predictor {10 + int.Parse(encoding[4..], CultureInfo.InvariantCulture)}/Columns 4>>")),
        };
        var document = new PdfStructure(pdf);
        Assert.False(document.Rebuilt, encoding);
        Assert.True(document.UsesXRefStream);
        Assert.Equal(5, document.NextObjectNumber);
        Assert.Equal("/Page", document.Object(3).DictValue!["/Type"]!.NameValue);
        Assert.Equal(1, StampPdf.PageCount(pdf));

        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign, new PdfStampPlacement());
        var after = new PdfStructure(signed);
        Assert.False(after.Rebuilt, encoding);
        Assert.True(after.UsesXRefStream);
        Assert.Contains("/Type/XRef /Size ", TestPdf.Update(signed, pdf));
        // Catalog, page, and the twelve new objects with the stream itself: three runs of seven-byte rows.
        Assert.Contains(" /W[1 4 2] /Index[1 1 3 1 5 12] /Length 98>>\nstream\n", TestPdf.Update(signed, pdf));
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
    }

    [Theory]
    [InlineData("/Filter/LZWDecode")]
    [InlineData("/Filter/FlateDecode/DecodeParms<</Predictor 2/Columns 4>>")]
    [InlineData("/Filter/FlateDecode/DecodeParms<</Predictor 12/Columns 0>>")]
    [InlineData("/Filter/FlateDecode/DecodeParms<</Predictor 12/Columns 4/Colors -1>>")]
    public void Filters_the_reader_does_not_know_make_the_file_be_read_by_scanning(string entries)
    {
        // The objects are there, so the file still opens, as it does in a viewer; the update then lists every object.
        var pdf = StreamFile(Deflated, entries);
        var document = new PdfStructure(pdf);
        Assert.True(document.Rebuilt);
        Assert.Equal((1, 0), document.Root());
        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign);
        Assert.False(new PdfStructure(signed).Rebuilt);
        Assert.DoesNotContain("/Prev", TestPdf.Update(signed, pdf));
        Assert.True(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);
    }

    [Fact]
    public void A_row_filter_that_does_not_exist_and_sizes_no_data_can_hold_are_refused()
    {
        var pdf = StreamFile(rows => Deflated([.. PngRows(rows, 4)[..5], 9, .. PngRows(rows, 4)[6..]]), "/Filter/FlateDecode/DecodeParms<</Predictor 12/Columns 4>>");
        Assert.True(new PdfStructure(pdf).Rebuilt);
        // Columns far past the data: nothing is read from the stream, and nothing overflows.
        foreach (var size in (string[])["/Columns 9223372036854775807", "/Columns 4/Colors 9223372036854775807/BitsPerComponent 9223372036854775807", "/Columns 1000000"])
            Assert.True(new PdfStructure(StreamFile(Deflated, $"/Filter/FlateDecode/DecodeParms<</Predictor 12{size}>>")).Rebuilt, size);
    }

    [Theory]
    [InlineData("/W[1 2]")]
    [InlineData("/W[1 9 1]")]
    [InlineData("/W[1 0 1]")]
    [InlineData("/W[1 -2 1]")]
    [InlineData("/Index[0]")]
    [InlineData("/Index[-1 5]")]
    [InlineData("/Index[0 -5]")]
    [InlineData("/Index[9223372036854775807 5]")]
    public void Cross_reference_streams_with_impossible_layouts_are_not_followed(string entry)
    {
        // The later of two equal keys counts, so these replace the sound /W of the file.
        var document = new PdfStructure(StreamFile(rows => rows, entry));
        Assert.True(document.Rebuilt, entry);
        Assert.Equal("/Catalog", document.Catalog()["/Type"]!.NameValue);
    }

    [Fact]
    public void Chains_of_sections_that_loop_or_never_end_stop()
    {
        var plain = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
            (3, "<< /Type /Page /Parent 1 0 R >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2);
        var start = Encoding.Latin1.GetString(plain).IndexOf("xref\n0 4", StringComparison.Ordinal);
        // /Prev names the section itself.
        var loop = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
            (3, "<< /Type /Page /Parent 1 0 R >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2, trailerExtra: $"/Prev {start}");
        Assert.Equal(start, Encoding.Latin1.GetString(loop).IndexOf("xref\n0 4", StringComparison.Ordinal));
        var document = new PdfStructure(loop);
        Assert.False(document.Rebuilt);
        Assert.Equal(1, StampPdf.PageCount(loop));
        // /Prev outside the file, and /XRefStm that names the table or nothing: the file is still read.
        foreach (var extra in (string[])["/Prev 99999999", "/Prev -5", $"/XRefStm {start}", "/XRefStm 99999999"])
        {
            var odd = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"),
                (3, "<< /Type /Page /Parent 1 0 R >>"), (2, "<< /Type /Catalog /Pages 1 0 R >>")], root: 2, trailerExtra: extra);
            Assert.Equal("/Catalog", new PdfStructure(odd).Catalog()["/Type"]!.NameValue);
        }
        // A table that announces more entries than any file has.
        var huge = Encoding.Latin1.GetString(plain).Replace("xref\n0 4\n", "xref\n0 9999999999\n", StringComparison.Ordinal);
        Assert.True(new PdfStructure(Latin1(huge)).Rebuilt);
    }

    [Fact]
    public void References_that_lead_back_to_themselves_end_as_damage()
    {
        var circular = TestPdf.Build([(1, "<< /Type /Pages /Kids 4 0 R /Count 1 /MediaBox [0 0 600 800] >>"),
            (3, "<< /Type /Page /Parent 1 0 R >>"), (4, "5 0 R"), (5, "4 0 R"), (2, "<< /Type /Catalog /Pages 1 0 R /AcroForm << /Fields 4 0 R >> >>")], root: 2);
        var document = new PdfStructure(circular);
        AssertDamaged(() => document.Resolve(PdfValue.Ref(4, 0)));
        Assert.Null(StampPdf.PageCount(circular));
        AssertDamaged(() => new PadesSigner(_pki.Trust).Sign(circular, _identity.Certificate, _identity.Sign));
        Assert.Equal(_signCallsBefore, _identity.SignCalls);
    }

    /// <summary>A file whose catalog lies in an object stream; the stream's entries come from <paramref name="entries"/>.</summary>
    private static byte[] ObjectStreamFile(string entries, Func<byte[], byte[]>? encode = null, string members = "1 0 6 30 ", string? length = null)
    {
        var text = new StringBuilder("%PDF-1.5\n");
        var offsets = new Dictionary<int, int>();
        void Add(int number, byte[] body)
        {
            offsets[number] = text.Length;
            text.Append(CultureInfo.InvariantCulture, $"{number} 0 obj\n").Append(Encoding.Latin1.GetString(body)).Append("\nendobj\n");
        }
        Add(2, Latin1("<</Type/Pages/Kids[3 0 R]/Count 1/MediaBox[0 0 200 200]>>"));
        Add(3, Latin1("<</Type/Page/Parent 2 0 R>>"));
        var inside = Latin1(members + "<</Type/Catalog/Pages 2 0 R>>".PadRight(30) + "/FlateDecode ");
        var data = (encode ?? (bytes => bytes))(inside);
        Add(5, [.. Latin1(string.Create(CultureInfo.InvariantCulture, $"<</Type/ObjStm/N 2/First {members.Length}{entries}{length ?? $"/Length {data.Length}"}>>\nstream\n")), .. data, .. Latin1("\nendstream")]);
        offsets[4] = text.Length;
        var rows = new List<byte>();
        void Row(int kind, int second, int third) => rows.AddRange([(byte)kind, (byte)(second >> 8), (byte)second, (byte)third]);
        Row(0, 0, 255); Row(2, 5, 0); Row(1, offsets[2], 0); Row(1, offsets[3], 0); Row(1, offsets[4], 0); Row(1, offsets[5], 0); Row(2, 5, 1);
        text.Append(CultureInfo.InvariantCulture, $"4 0 obj\n<</Type/XRef/Size 7/W[1 2 1]/Root 1 0 R/Length {rows.Count}>>\nstream\n")
            .Append(Encoding.Latin1.GetString([.. rows])).Append(CultureInfo.InvariantCulture, $"\nendstream\nendobj\nstartxref\n{offsets[4]}\n%%EOF\n");
        return Latin1(text.ToString());
    }

    [Fact]
    public void Object_streams_are_read_and_their_limits_hold()
    {
        foreach (var (entries, encode) in ((string, Func<byte[], byte[]>?)[])[("", null), ("/Filter/FlateDecode", Deflated), ("/Filter[/AHx/Fl]", bytes => Hex(Deflated(bytes)))])
        {
            var pdf = ObjectStreamFile(entries, encode);
            var document = new PdfStructure(pdf);
            Assert.False(document.Rebuilt, entries);
            Assert.Equal(PdfLocationKind.Compressed, document.Locations[1].Kind);
            Assert.Equal("/FlateDecode", document.Object(6).NameValue);
            var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign, new PdfStampPlacement());
            Assert.False(new PdfStructure(signed).Rebuilt);
            // The catalog leaves the object stream: its new version is an object of its own, generation 0.
            Assert.Contains("\n1 0 obj\n<</Type/Catalog/Pages 2 0 R/AcroForm 8 0 R/Extensions<<", TestPdf.Update(signed, pdf));
            Assert.Equal(PdfLocationKind.Offset, new PdfStructure(signed).Locations[1].Kind);
            Assert.True(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);
        }
        // The index of the cross-reference entry is wrong: the member is found by its number.
        Assert.Equal("/Catalog", new PdfStructure(ObjectStreamFile("", members: "6 30 1 0 ")).Catalog()["/Type"]!.NameValue);
        // Counts and offsets no stream can have.
        foreach (var entries in (string[])["/N 99999999", "/N -1", "/First 99999999", "/First -1", "/N 3"])
            AssertDamaged(() => _ = new PdfStructure(ObjectStreamFile(entries)));
    }

    [Fact]
    public void A_stream_whose_filter_is_kept_inside_that_stream_ends_instead_of_recursing()
    {
        // Object 6, the filter's name, is a member of the very stream it would decode.
        AssertDamaged(() => _ = new PdfStructure(ObjectStreamFile("/Filter 6 0 R", Deflated)));
        // The same for its parameters. Read by scanning, the parameters count as absent and the stream opens.
        var parameters = new PdfStructure(ObjectStreamFile("/Filter/FlateDecode/DecodeParms 6 0 R", Deflated));
        Assert.True(parameters.Rebuilt);
        Assert.Equal("/Catalog", parameters.Catalog()["/Type"]!.NameValue);
        AssertDamaged(() => new PadesSigner(_pki.Trust).Sign(ObjectStreamFile("/Filter 6 0 R", Deflated), _identity.Certificate, _identity.Sign));
        Assert.False(new PdfStampPlacement().CanApplyTo(ObjectStreamFile("/Filter 6 0 R", Deflated)));
        Assert.Equal(_signCallsBefore, _identity.SignCalls);
    }

    [Fact]
    public void Stream_lengths_that_are_missing_wrong_or_indirect_still_find_the_data()
    {
        // The data then ends before the next "endstream".
        foreach (var length in (string[])["", "/Length 3", "/Length 99999999", "/Length -4", "/Length 2 0 R", "/Length 9 0 R", "/Length(x)", "/Length 4 0 R"])
        {
            var document = new PdfStructure(ObjectStreamFile("", length: length));
            Assert.False(document.Rebuilt, length);
            Assert.Equal("/Catalog", document.Catalog()["/Type"]!.NameValue);
            Assert.Equal("/FlateDecode", document.Object(6).NameValue);
        }
    }

    [Fact]
    public void The_update_keeps_generations_identifiers_and_the_free_list()
    {
        var text = "%PDF-1.4\n";
        var offsets = new List<int>();
        foreach (var body in (string[])["1 0 obj\n<</Type/Catalog/Pages 2 0 R>>\nendobj\n", "2 0 obj\n<</Type/Pages/Kids[3 2 R]/Count 1/MediaBox[0 0 200 200]>>\nendobj\n",
                     "3 2 obj\n<</Type/Page/Parent 2 0 R>>\nendobj\n", "5 0 obj\n<</Title(x)>>\nendobj\n"])
        {
            offsets.Add(text.Length);
            text += body;
        }
        var xref = text.Length;
        text += $"xref\n0 6\n0000000004 65535 f \n{offsets[0]:D10} 00000 n \n{offsets[1]:D10} 00000 n \n{offsets[2]:D10} 00002 n \n0000000000 00001 f \n{offsets[3]:D10} 00000 n \n" +
            $"trailer\n<</Size 6/Root 1 0 R/Info 5 0 R/ID[<00FF>(\u00E9\\)\u00FF)]>>\nstartxref\n{xref}\n%%EOF";
        var pdf = Latin1(text);
        var document = new PdfStructure(pdf);
        Assert.False(document.Rebuilt);
        Assert.Equal(2, document.Generation(3));
        Assert.Equal(PdfLocationKind.Free, document.Locations[4].Kind);
        Assert.True(document.Object(4).IsNull);

        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign, new PdfStampPlacement());
        var update = TestPdf.Update(signed, pdf);
        Assert.StartsWith("\n6 0 obj\n<< /Type/Sig ", update);
        Assert.Contains("\n3 2 obj\n<</Type/Page/Parent 2 0 R/Annots[", update);    // the page keeps its generation
        Assert.Contains("/P 3 2 R", update);
        Assert.Contains("xref\n0 1\n0000000004 65535 f \n1 1\n", update);           // the head of the free list as it was
        Assert.Matches(@"\n3 1\n\d{10} 00002 n \n", update);
        // /ID as the file has it, byte for byte, also where a string holds bytes outside ASCII.
        Assert.EndsWith($" /Root 1 0 R /Prev {xref} /Info 5 0 R /ID [<00FF>(\u00E9\\)\u00FF)]>>\nstartxref\n", update[..update.LastIndexOf("startxref\n", StringComparison.Ordinal)] + "startxref\n");
        var after = new PdfStructure(signed);
        Assert.False(after.Rebuilt);
        Assert.Equal(2, after.Generation(3));
        Assert.Equal(1, StampPdf.PageCount(signed));
        Assert.True(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);
    }

    [Fact]
    public void Esic_is_added_beside_other_extensions_and_never_twice()
    {
        static string With(string catalog) => PadesSigner.AddingEsic(Parse(catalog).DictValue!).Serialized;
        const string esic = "/ESIC<</BaseVersion/1.7/ExtensionLevel 2>>";
        Assert.Equal($"<</Type/Catalog/Extensions<<{esic}>>>>", With("<</Type/Catalog>>"));
        Assert.Equal($"<</Type/Catalog/Extensions<<{esic}>>>>", With("<</Type/Catalog/Extensions null>>"));
        Assert.Equal($"<</Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 3>>{esic}>>/Type/Catalog>>",
            With("<</Extensions<</ADBE<</BaseVersion/1.7/ExtensionLevel 3>>>>/Type/Catalog>>"));
        Assert.Equal("<</Extensions<</ESIC<</BaseVersion/1.7/ExtensionLevel 5>>>>>>", With("<</Extensions<</ESIC<</BaseVersion /1.7 /ExtensionLevel 5>>>>>>"));
        // Kept in another object: left alone.
        Assert.Equal("<</Extensions 9 0 R>>", With("<</Extensions 9 0 R>>"));
    }

    [Fact]
    public void The_next_signature_name_is_read_from_the_fields_wherever_they_are()
    {
        var pdf = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"), (3, "<< /Type /Page /Parent 1 0 R >>"),
            (4, "<< /T ( Signature4) /FT /Sig >>"), (5, "<< /T (Group) /Kids [6 0 R 5 0 R 4 0 R] >>"), (6, "<< /T <FEFF005300690067006E0061007400750072006500310032> >>"),
            (7, "<< /T (Signature99x) >>"), (8, "<< /T (Signature) >>"), (9, "<< /T (xSignature500) >>"), (10, "<< /T (Signature99999999999999999999) >>"),
            (11, "<< /T 12 0 R >>"), (12, "(Signature7)"),
            (2, "<< /Type /Catalog /Pages 1 0 R /AcroForm << /Fields [4 0 R 5 0 R 8 0 R 9 0 R 10 0 R 11 0 R 40 0 R << /T (Signature3) >>] >> >>")], root: 2);
        var document = new PdfStructure(pdf);
        var fields = document.Catalog()["/AcroForm"]!.DictValue!["/Fields"]!.ArrayValue!;
        Assert.Equal(12, PadesSigner.HighestSignatureIndex(document, fields));
        Assert.Equal(99, PadesSigner.HighestSignatureIndex(document, [.. fields, PdfValue.Ref(7, 0)]));
        Assert.Equal(0, PadesSigner.HighestSignatureIndex(document, []));
        Assert.Equal((3, 0), PadesSigner.FirstPage(document, document.Catalog()));
        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign);
        Assert.Contains("/T(Signature13)", TestPdf.Update(signed, pdf));
        Assert.Contains("/T(Signature14)", TestPdf.Update(new PadesSigner(_pki.Trust).Sign(signed, _identity.Certificate, _identity.Sign), signed));
    }

    private const string Catalog = "<< /Type /Catalog /Pages 2 0 R >>";
    private const string Pages = "<< /Type /Pages /Kids [3 0 R] /Count 1 >>";
    private const string Page = "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] >>";

    private static byte[] Replaced(byte[] pdf, string old, string with)
    {
        var text = Encoding.Latin1.GetString(pdf);
        Assert.Contains(old, text, StringComparison.Ordinal);
        return Latin1(text.Replace(old, with, StringComparison.Ordinal));
    }

    /// <summary>Port of Swift <c>PDFHostileInputTests</c>: numbers past <see cref="PdfStructure.ObjectNumberLimit"/> are not believed.</summary>
    [Fact]
    public void Object_numbers_that_do_not_fit_are_not_believed()
    {
        const string largest = "9223372036854775807";
        var good = TestPdf.Build([(1, Catalog), (2, Pages), (3, Page)], 1);

        // A table that starts at the largest number: the file is read by scanning instead.
        var table = new PdfStructure(Replaced(good, "xref\n0 4\n", $"xref\n{largest} 4\n"));
        Assert.True(table.Rebuilt);
        Assert.Equal(4, table.NextObjectNumber);
        var above = new PdfStructure(Replaced(good, "xref\n0 4\n", "xref\n2147483648 4\n"));
        Assert.True(above.Rebuilt);

        // A size that leaves no number for the signature's objects is ignored.
        var size = Replaced(good, "/Size 4 ", $"/Size {largest} ");
        Assert.Equal(4, new PdfStructure(size).NextObjectNumber);
        Assert.Equal(4, new PdfStructure(Replaced(good, "/Size 4 ", "/Size 2147483648 ")).NextObjectNumber);
        var signed = new PadesSigner(_pki.Trust).Sign(size, _identity.Certificate, _identity.Sign);
        Assert.True(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);

        // An object header with such a number in a file that has to be scanned.
        var text = Encoding.Latin1.GetString(good);
        var scanned = Latin1(text[..(text.LastIndexOf("startxref\n", StringComparison.Ordinal) + 10)] + $"7\n%%EOF\n{largest} 0 obj\n<< >>\nendobj\n2147483648 0 obj\n<< >>\nendobj\n");
        Assert.Equal(4, new PdfStructure(scanned).NextObjectNumber);
    }

    [Fact]
    public void Numbers_at_the_limit_leave_no_room_and_are_refused()
    {
        var good = TestPdf.Build([(1, Catalog), (2, Pages), (3, Page)], 1);
        var full = Replaced(good, "/Size 4 ", $"/Size {PdfStructure.ObjectNumberLimit} ");
        Assert.Equal(PdfStructure.ObjectNumberLimit, new PdfStructure(full).NextObjectNumber);
        var called = false;
        AssertDamaged(() => new PadesSigner(_pki.Trust).Sign(full, _identity.Certificate, info => { called = true; return _identity.Sign(info); }));
        Assert.False(called, "nothing is signed for a file that cannot take the update");
    }

    /// <summary>A name and a literal /ID with bytes above 0x7F come back as the bytes they were.</summary>
    [Fact]
    public void Bytes_above_ascii_are_written_back_unchanged()
    {
        const string identifier = "(\u0080\u0081\u00FE\u00FF abc)";
        var pdf = TestPdf.Build([(1, "<< /Type /Catalog /Pages 2 0 R /Caf\u00E9 (\u00E9t\u00E9) >>"), (2, Pages), (3, Page)], 1, $"/ID [{identifier}{identifier}]");
        var signed = new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign);
        var update = signed.AsSpan(pdf.Length);
        Assert.True(update.IndexOf((ReadOnlySpan<byte>)[0x2F, 0x43, 0x61, 0x66, 0xE9]) >= 0, "/Caf\\xE9 in the rewritten catalog");
        Assert.True(update.IndexOf((ReadOnlySpan<byte>)[0x28, 0xE9, 0x74, 0xE9, 0x29]) >= 0, "its string value");
        Assert.True(update.IndexOf((ReadOnlySpan<byte>)[0x28, 0x80, 0x81, 0xFE, 0xFF, 0x20, 0x61, 0x62, 0x63, 0x29]) >= 0, "/ID in the new trailer");
        Assert.True(update.IndexOf((ReadOnlySpan<byte>)[0xC3, 0xA9]) < 0, "no byte became two");
        Assert.True(update.IndexOf((ReadOnlySpan<byte>)[0xC2, 0x80]) < 0);
        Assert.True(Assert.Single(Validator.ValidatePdf(signed)).ContentIntact);
    }

    [Fact]
    public void A_drawing_whose_arc_cannot_be_computed_is_refused()
    {
        foreach (var path in (string[])["M0 0 A 1 1 0 0 1 1e308 1e308", "M0 0 A 1e308 1e308 0 0 1 5 5", "M-1e308 -1e308 A 1 1 0 1 1 1e308 1e308"])
        {
            var svg = Encoding.UTF8.GetBytes($"<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'><path d='{path}'/></svg>");
            // Refused or drawn: either way the converter returns, and nothing it wrote is "not a number".
            try { Assert.DoesNotContain("NaN", SvgEmblem.Convert(svg).Content, StringComparison.OrdinalIgnoreCase); }
            catch (CardException error) { Assert.Equal(PdfSigningFailure.Emblem, error.Message); }
        }
        Assert.False(PdfStampEmblem.CanUse(Encoding.UTF8.GetBytes("<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 10 10'><path d='M0 0 A 1 1 0 0 1 1e308 1e308'/></svg>")));
    }

    [Fact]
    public void Encrypted_files_are_refused_as_such_before_anything_is_read_from_them()
    {
        // The catalog cannot be read without the key; the trailer alone says why.
        var pdf = TestPdf.Build([(1, "<< /Type /Pages /Kids [3 0 R] /Count 1 /MediaBox [0 0 600 800] >>"), (3, "<< /Type /Page /Parent 1 0 R >>"),
            (4, "<< /Filter /Standard /V 4 >>"), (2, "(not a catalog)")], root: 2, trailerExtra: "/Encrypt 4 0 R");
        Assert.True(new PdfStructure(pdf).IsEncrypted);
        var error = Assert.Throws<CardException>(() => new PadesSigner(_pki.Trust).Sign(pdf, _identity.Certificate, _identity.Sign));
        Assert.Equal(PdfSigningFailure.Encrypted, error.Message);
        Assert.NotEqual(PdfSigningFailure.Damaged, PdfSigningFailure.Encrypted);
        Assert.False(new PdfStampPlacement().CanApplyTo(pdf));
        Assert.Null(PdfStampDocument.PageSizes(pdf));
        Assert.Equal(_signCallsBefore, _identity.SignCalls);
    }

    [Fact]
    public void Files_past_the_size_limit_are_refused_before_they_are_read()
    {
        var error = Assert.Throws<CardException>(() =>
            new PadesSigner(_pki.Trust).Sign(new byte[DocumentRegex.MaximumDocumentBytes + 1], _identity.Certificate, _identity.Sign));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.Equal(_signCallsBefore, _identity.SignCalls);
    }
}

/// <summary>
/// Signs every PDF embedded in spec/pdf/corpus/manifest.json and checks the results recorded alongside it.
/// The Swift and Kotlin cores run the same corpus.
///
/// <c>MSIGN_PDF_CORPUS_OUT=&lt;folder&gt;</c> keeps the signed files for scripts/pdf-corpus-verify.py, which reads
/// them with independent PDF libraries.
/// </summary>
public sealed class PdfCorpusTests : IClassFixture<PdfCorpusTests.CorpusSigner>
{
    private sealed record Expectation(string Result, int Pages, string Field, string XRef, bool Stamp, string PdfBase64, string Sha256);

    /// <summary>A real key with a self-signed certificate, so the files also verify outside this project.</summary>
    public sealed class CorpusSigner : IDisposable
    {
        private readonly RSA _key = RSA.Create(2048);
        private readonly X509Certificate2 _certificate;
        private readonly SigningCoreTests.TestIdentity _timestampAuthority = new();
        private readonly SigningCoreTests.FakePki _pki;

        public CorpusSigner()
        {
            var request = new CertificateRequest("CN=Ștefan Țurcanu,C=MD", _key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.NonRepudiation, true));
            _certificate = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));
            _pki = new SigningCoreTests.FakePki(_timestampAuthority);
        }

        internal int SignCalls { get; private set; }

        internal byte[] Certificate => _certificate.RawData;

        internal byte[] Sign(byte[] pdf, PdfStampPlacement? placement = null, PdfSignatureReason? reason = null) =>
            new PadesSigner(_pki.Trust).Sign(pdf, Certificate, digestInfo =>
            {
                SignCalls++;
                var digest = SigningAsn.Read(digestInfo).Children()[1].Value;
                return _key.SignHash(digest, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
            }, placement, reason);

        public void Dispose()
        {
            _pki.Dispose();
            _timestampAuthority.Dispose();
            _certificate.Dispose();
            _key.Dispose();
        }
    }

    private static readonly Lazy<Dictionary<string, Expectation>> s_manifest = new(() =>
    {
        var path = Path.Combine(VectorFile.RepoRoot, "spec", "pdf", "corpus", "manifest.json");
        using var json = JsonDocument.Parse(File.ReadAllBytes(path));
        return json.RootElement.GetProperty("files").EnumerateObject().ToDictionary(file => file.Name, file => new Expectation(
            file.Value.GetProperty("result").GetString() ?? "", file.Value.GetProperty("pages").GetInt32(),
            file.Value.GetProperty("field").GetString() ?? "", file.Value.GetProperty("xref").GetString() ?? "",
            file.Value.GetProperty("stamp").GetBoolean(), file.Value.GetProperty("pdfBase64").GetString() ?? "",
            file.Value.GetProperty("sha256").GetString() ?? ""), StringComparer.Ordinal);
    });

    // Verify the fixture before testing the reader, including PDFs that are deliberately damaged.
    private static byte[] Corpus(string name)
    {
        var entry = s_manifest.Value[name];
        var pdf = Convert.FromBase64String(entry.PdfBase64);
        Assert.NotEmpty(pdf);
        Assert.Equal(entry.PdfBase64, Convert.ToBase64String(pdf));
        Assert.Equal(entry.Sha256, Convert.ToHexStringLower(SHA256.HashData(pdf)));
        return pdf;
    }

    private readonly CorpusSigner _signer;

    public PdfCorpusTests(CorpusSigner signer) => _signer = signer;

    public static TheoryData<string> Files()
    {
        var data = new TheoryData<string>();
        foreach (var name in s_manifest.Value.Keys.Order(StringComparer.Ordinal)) data.Add(name);
        return data;
    }

    private static void Keep(byte[] data, string name)
    {
        if (Environment.GetEnvironmentVariable("MSIGN_PDF_CORPUS_OUT") is not { Length: > 0 } output) return;
        Directory.CreateDirectory(output);
        File.WriteAllBytes(Path.Combine(output, name), data);
    }

    /// <summary>Field names of the document's form, read the way a viewer would: through the cross-reference data.</summary>
    private static List<string> FieldNames(PdfStructure document)
    {
        var form = document.Resolve(document.Catalog()["/AcroForm"])?.DictValue;
        var names = new List<string>();
        var pending = new List<PdfValue>(document.Resolve(form?["/Fields"])?.ArrayValue ?? []);
        for (var steps = 0; pending.Count > 0 && steps < 1000; steps++)
        {
            var item = pending[^1];
            pending.RemoveAt(pending.Count - 1);
            if (document.Resolve(item)?.DictValue is not { } field) continue;
            if (document.Resolve(field["/T"])?.TextValue is { } name) names.Add(name);
            pending.AddRange(document.Resolve(field["/Kids"])?.ArrayValue ?? []);
        }
        return names;
    }

    private static void Check(byte[] signed, byte[] original, string name, Expectation expectation, string field, int signatures)
    {
        Assert.True(signed.AsSpan(0, original.Length).SequenceEqual(original), $"{name}: the original bytes must stay");
        var document = new PdfStructure(signed);
        Assert.False(document.Rebuilt, $"{name}: the signed file must have sound cross-references");
        Assert.False(document.IsEncrypted);
        var names = FieldNames(document);
        Assert.True(names.Contains(field), $"{name}: field {field} in [{string.Join(", ", names)}]");
        if (expectation.Stamp) Assert.Equal(expectation.Pages, StampPdf.PageCount(signed));
        var reports = Validator.ValidatePdf(signed);
        Assert.True(reports.Count == signatures, $"{name}: {reports.Count} signatures found, {signatures} expected");
        Assert.All(reports, report =>
        {
            Assert.True(report.ContentIntact, $"{name}: {report.Notes}");
            Assert.True(report.SignatureValid, $"{name}: {report.Notes}");
        });
        // Every object the update wrote is where its cross-reference entry says.
        foreach (var (number, location) in document.Locations)
        {
            if (location.Kind != PdfLocationKind.Offset || location.First + document.Origin < original.Length) continue;
            Assert.True(new PdfParser(document.Bytes, (int)location.First).IndirectObject()?.Number == number, $"{name}: object {number}");
        }
    }

    [Fact]
    public void The_corpus_is_complete()
    {
        Assert.Equal(44, s_manifest.Value.Count);
        foreach (var name in s_manifest.Value.Keys) Corpus(name);
    }

    [Theory]
    [MemberData(nameof(Files))]
    public void Every_corpus_file_signs_or_fails_as_the_manifest_says(string name)
    {
        var expectation = s_manifest.Value[name];
        var original = Corpus(name);
        switch (expectation.Result)
        {
            case "signed":
                var signed = _signer.Sign(original);
                Keep(signed, name + ".signed.pdf");
                Check(signed, original, name, expectation, expectation.Field, 1);
                var appended = Encoding.Latin1.GetString(signed.AsSpan(original.Length));
                Assert.Equal(expectation.XRef, appended.Contains("/Type/XRef", StringComparison.Ordinal) ? "stream" : "table");
                Assert.EndsWith("%%EOF\n", appended, StringComparison.Ordinal);

                // A second signature keeps the first one valid and takes the next name.
                var next = string.Create(CultureInfo.InvariantCulture, $"Signature{int.Parse(expectation.Field[9..], CultureInfo.InvariantCulture) + 1}");
                var twice = _signer.Sign(signed, reason: PdfSignatureReason.Approved);
                Keep(twice, name + ".twice.pdf");
                Check(twice, signed, name + " twice", expectation, next, 2);

                var placement = new PdfStampPlacement(AllPages: true, Language: PdfStampLanguage.Ro);
                Assert.Equal(expectation.Stamp, StampPdf.CanApply(placement, original));
                Assert.Equal(expectation.Stamp, placement.CanApplyTo(original));
                if (expectation.Stamp)
                {
                    var stamped = _signer.Sign(original, placement, PdfSignatureReason.Endorsed);
                    Keep(stamped, name + ".stamped.pdf");
                    Check(stamped, original, name + " stamped", expectation, expectation.Field, 1);
                    var document = new PdfStructure(stamped);
                    foreach (var page in StampPdf.Pages(document, document.Catalog()))
                        Assert.True(document.Resolve(page.Dict["/Annots"])?.ArrayValue is { Count: > 0 }, $"{name}: page {page.Number} has the stamp");
                    Assert.Contains("/Reason(Avizat)", Encoding.Latin1.GetString(stamped.AsSpan(original.Length)), StringComparison.Ordinal);
                }
                else
                {
                    var calls = _signer.SignCalls;
                    Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => _signer.Sign(original, placement)).Kind);
                    Assert.Equal(calls, _signer.SignCalls);
                }
                break;
            case "encrypted" or "damaged":
                var before = _signer.SignCalls;
                var error = Assert.Throws<CardException>(() => _signer.Sign(original));
                Assert.Equal(CardErrorKind.Format, error.Kind);
                Assert.Equal(expectation.Result == "encrypted" ? PdfSigningFailure.Encrypted : PdfSigningFailure.Damaged, error.Message);
                Assert.Equal(before, _signer.SignCalls);
                Assert.False(StampPdf.CanApply(new PdfStampPlacement(), original), name);
                Assert.Null(PdfStampDocument.PageSizes(original));
                break;
            default:
                Assert.Fail($"{name}: unknown result {expectation.Result}");
                break;
        }
    }

    /// <summary>
    /// The signer tells the diagnostic log how each file is built (spec/diagnostics.md, <c>pdf.sign</c>) and nothing
    /// of what it holds. The log is shared by the process, so this test runs with the others that start it.
    /// </summary>
    [Collection("card statics")]
    public sealed class Diagnostics(CorpusSigner signer) : IClassFixture<CorpusSigner>
    {
        [Fact]
        public void The_log_says_how_each_file_is_built()
        {
            var folder = Path.Combine(Path.GetTempPath(), "pdf-diag-" + Guid.NewGuid().ToString("N"));
            var file = Path.Combine(folder, "log.jsonl");
            var plain = Corpus("classic-minimal");
            var streams = Corpus("xref-stream");
            var shifted = Corpus("junk-before-header");
            var scanned = Corpus("xref-missing");
            try
            {
                // Before the log is started nothing is written, and signing does not start it.
                signer.Sign(plain);
                Assert.False(DiagnosticLog.Shared.IsEnabled);
                Assert.True(DiagnosticLog.Shared.Start(file, "tests", "1.2.3", "Windows-11", "ro"));
                try
                {
                    signer.Sign(plain);
                    signer.Sign(streams, new PdfStampPlacement(Language: PdfStampLanguage.Ro));
                    signer.Sign(shifted);
                    signer.Sign(scanned);
                    Assert.Throws<CardException>(() => signer.Sign(Corpus("encrypted-rc4")));
                }
                finally
                {
                    DiagnosticLog.Shared.Stop();
                }
                var records = File.ReadAllLines(file).Where(line => line.Contains("\"e\":\"pdf.sign\"", StringComparison.Ordinal))
                    .Select(line => line[line.IndexOf("\"e\":", StringComparison.Ordinal)..]).ToArray();
                var header = shifted.AsSpan().IndexOf("%PDF-"u8);
                Assert.True(header > 0);
                // The encrypted file is refused before the record: there is none for it.
                Assert.Equal(
                [
                    $"\"e\":\"pdf.sign\",\"bytes\":{plain.Length},\"xref\":\"table\",\"rebuilt\":false,\"before-header\":0,\"stamp\":false}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{streams.Length},\"xref\":\"stream\",\"rebuilt\":false,\"before-header\":0,\"stamp\":true}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{shifted.Length},\"xref\":\"table\",\"rebuilt\":false,\"before-header\":{header},\"stamp\":false}}",
                    $"\"e\":\"pdf.sign\",\"bytes\":{scanned.Length},\"xref\":\"table\",\"rebuilt\":true,\"before-header\":0,\"stamp\":false}}",
                ], records);
                var text = File.ReadAllText(file);
                Assert.DoesNotContain("urcanu", text, StringComparison.OrdinalIgnoreCase);
                Assert.DoesNotContain(Convert.ToHexString(signer.Certificate.AsSpan(0, 24)), text, StringComparison.OrdinalIgnoreCase);
            }
            finally
            {
                if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
            }
        }
    }

    /// <summary>
    /// Local files that cannot be committed (documents of third parties), from the folder MSIGN_PDF_EXTRA: they
    /// must sign and keep their pages. Without the folder the test has nothing to do.
    /// </summary>
    [Fact]
    public void Extra_local_files_sign()
    {
        if (Environment.GetEnvironmentVariable("MSIGN_PDF_EXTRA") is not { Length: > 0 } extra) return;
        foreach (var path in Directory.EnumerateFiles(extra).Where(path => Path.GetExtension(path).Equals(".pdf", StringComparison.OrdinalIgnoreCase)).Order(StringComparer.Ordinal))
        {
            var original = File.ReadAllBytes(path);
            var name = Path.GetFileNameWithoutExtension(path);
            var signed = _signer.Sign(original);
            Keep(signed, $"extra-{name}.signed.pdf");
            var reports = Validator.ValidatePdf(signed);
            Assert.True(reports.Count > 0 && reports[^1].ContentIntact, $"{name}: {string.Join("; ", reports.Select(report => report.Notes))}");
            Assert.False(new PdfStructure(signed).Rebuilt, name);
            if (StampPdf.CanApply(new PdfStampPlacement(), original))
                Keep(_signer.Sign(original, new PdfStampPlacement(Language: PdfStampLanguage.Ro), PdfSignatureReason.Approved), $"extra-{name}.stamped.pdf");
        }
    }
}
