using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace MoldSign.Core.Tests;

/// <summary>spec/pdf/stamp-vectors.json: what the Swift core recorded and this port must reproduce exactly.</summary>
public sealed class PdfStampVectorTests
{
    private static readonly Lazy<JsonDocument> s_vectors = new(() =>
        JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "pdf", "stamp-vectors.json"))));

    private static JsonElement Vectors(string name) => s_vectors.Value.RootElement.GetProperty(name);

    private static int[]? Pages(JsonElement entry) =>
        entry.TryGetProperty("pages", out var pages) && pages.ValueKind == JsonValueKind.Array
            ? [.. pages.EnumerateArray().Select(page => page.GetInt32())] : null;

    [Fact]
    public void Reasons_and_page_lists()
    {
        var reasons = Vectors("reasons").EnumerateArray().ToList();
        Assert.True(reasons.Count >= 13);
        foreach (var entry in reasons)
        {
            var language = Enum.Parse<PdfStampLanguage>(entry.GetProperty("language").GetString()!, ignoreCase: true);
            var stored = entry.TryGetProperty("reason", out var reason) ? reason.GetString() : null;
            Assert.Equal(entry.GetProperty("text").GetString(), PdfSignatureReason.FromStoredValue(stored).Text(language));
        }
        var lists = Vectors("pageLists").EnumerateArray().ToList();
        Assert.True(lists.Count >= 17);
        foreach (var entry in lists)
        {
            var text = entry.GetProperty("text").GetString()!;
            var parsed = PdfStampPages.Parse(text, entry.GetProperty("pageCount").GetInt32());
            Assert.True(Pages(entry) is { } expected ? parsed is not null && expected.SequenceEqual(parsed) : parsed is null, $"page list \"{text}\"");
        }
        var texts = Vectors("pageTexts").EnumerateArray().ToList();
        Assert.True(texts.Count >= 4);
        foreach (var entry in texts)
            Assert.Equal(entry.GetProperty("text").GetString(), PdfStampPages.Text(Pages(entry) ?? []));
    }

    // The digits must not depend on the user's language: Romanian and Russian write a decimal comma.
    [Theory]
    [InlineData("")]
    [InlineData("ro-RO")]
    [InlineData("ru-RU")]
    [InlineData("ar-SA")]
    public void Emblems_become_the_same_operators_in_every_core(string culture)
    {
        var (previous, previousUi) = (CultureInfo.CurrentCulture, CultureInfo.CurrentUICulture);
        try
        {
            CultureInfo.CurrentCulture = CultureInfo.CurrentUICulture = CultureInfo.GetCultureInfo(culture);
            var emblems = Vectors("emblems").EnumerateArray().ToList();
            Assert.True(emblems.Count >= 40);
            foreach (var entry in emblems)
            {
                var name = entry.GetProperty("name").GetString()!;
                var svg = Encoding.UTF8.GetBytes(entry.GetProperty("svg").GetString() ?? "");
                if (name == "not-utf8-text") svg = [0x3C, 0x73, 0x76, 0x67, 0xFF, 0xFE, 0x3E];
                if (entry.TryGetProperty("error", out var failing) && failing.ValueKind == JsonValueKind.True)
                {
                    var error = Assert.Throws<CardException>(() => SvgEmblem.Convert(svg));
                    Assert.True(error.Kind == CardErrorKind.Format && error.Message == PdfSigningFailure.Emblem, name);
                    Assert.False(PdfStampEmblem.CanUse(svg), name);
                    continue;
                }
                var form = SvgEmblem.Convert(svg);
                Assert.True(entry.GetProperty("width").GetString() == SvgEmblem.Fmt(form.Width, 6), $"{name}: width {SvgEmblem.Fmt(form.Width, 6)}");
                Assert.True(entry.GetProperty("height").GetString() == SvgEmblem.Fmt(form.Height, 6), $"{name}: height {SvgEmblem.Fmt(form.Height, 6)}");
                Assert.True(entry.GetProperty("content").GetString() == form.Content, $"{name}:\n{form.Content}\nexpected:\n{entry.GetProperty("content").GetString()}");
                Assert.True(PdfStampEmblem.CanUse(svg), name);
            }
            // The bundled coat of arms: too long to list, so its size and digest stand for it.
            var arms = SvgEmblem.FormFor(PdfStampEmblem.CoatOfArms)!;
            var expected = Vectors("coatOfArms");
            var content = Encoding.UTF8.GetBytes(arms.Content);
            Assert.Equal(expected.GetProperty("length").GetInt32(), content.Length);
            Assert.Equal(expected.GetProperty("sha256").GetString(), Convert.ToHexString(SHA256.HashData(content)).ToLowerInvariant());
            Assert.Equal(expected.GetProperty("width").GetString(), SvgEmblem.Fmt(arms.Width, 6));
            Assert.Equal(expected.GetProperty("height").GetString(), SvgEmblem.Fmt(arms.Height, 6));
            // Converted again, not taken from the cache: the same digits in this culture too.
            Assert.Equal(arms.Content, SvgEmblem.Convert(StampPdf.Resource("coat-of-arms.svg")).Content);
            Assert.Null(SvgEmblem.FormFor(PdfStampEmblem.None));
        }
        finally
        {
            CultureInfo.CurrentCulture = previous;
            CultureInfo.CurrentUICulture = previousUi;
        }
    }

    [Fact]
    public void Numbers_are_printed_by_one_rule()
    {
        Assert.Equal("0", SvgEmblem.Fmt(0));
        Assert.Equal("0", SvgEmblem.Fmt(-0.0004));
        Assert.Equal("-0.001", SvgEmblem.Fmt(-0.0005));
        Assert.Equal("1.5", SvgEmblem.Fmt(1.5));
        Assert.Equal("0.123", SvgEmblem.Fmt(0.1234));
        Assert.Equal("0.124", SvgEmblem.Fmt(0.1235001));
        Assert.Equal("2", SvgEmblem.Fmt(1.9996));
        Assert.Equal("-12.05", SvgEmblem.Fmt(-12.05));
        Assert.Equal("600.678589", SvgEmblem.Fmt(600.678589, 6));
        Assert.Equal("0.000001", SvgEmblem.Fmt(0.000001, 6));
        Assert.Equal("999999999.999", SvgEmblem.Fmt(999999999.999));
        Assert.Equal("0", SvgEmblem.Fmt(1e9));
        Assert.Equal("0", SvgEmblem.Fmt(double.NaN));
        Assert.Equal("0", SvgEmblem.Fmt(double.PositiveInfinity));
        Assert.Equal([1.5, 0.5, 10, -5, 1000, 0.25], SvgEmblem.Numbers("1.5.5 10-5,1e3 2.5e-1"));
        Assert.Equal(96, SvgEmblem.Length("1in"));
        Assert.Equal(12, SvgEmblem.Length(" 12 px"));
        Assert.Null(SvgEmblem.Length("50%"));
    }

    [Fact]
    public void Hostile_input_stops_at_the_limits()
    {
        static bool CanUse(string svg) => PdfStampEmblem.CanUse(Encoding.UTF8.GetBytes(svg));
        var deep = string.Concat(Enumerable.Repeat("<g>", 200)) + "<rect width='1' height='1'/>" + string.Concat(Enumerable.Repeat("</g>", 200));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{deep}</svg>"));
        Assert.True(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat("<g>", 60))}<rect width='1' height='1'/>{string.Concat(Enumerable.Repeat("</g>", 60))}</svg>"));
        byte[] large = [.. "<svg viewBox='0 0 1 1'>"u8, .. Enumerable.Repeat((byte)0x20, SvgEmblem.MaximumInput), .. "</svg>"u8];
        Assert.False(PdfStampEmblem.CanUse(large));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat("<rect width='1' height='1'/>", 60_000))}</svg>"));
        // A path longer than the step limit, and one whose output would pass the size limit.
        Assert.True(CanUse($"<svg viewBox='0 0 1 1'><path d='M0 0L1 1{new string('z', 1000)}'/></svg>"));
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'><path d='M0 0L1 1{new string('z', 400_001)}'/></svg>"));
        var curves = "<path d='M0 0" + string.Concat(Enumerable.Repeat("a9 9 0 1 1 1 1", 900)) + "'/>";
        Assert.False(CanUse($"<svg viewBox='0 0 1 1'>{string.Concat(Enumerable.Repeat(curves, 30))}</svg>"));
        // An entity declared in the file is never expanded, an external one never fetched.
        Assert.False(CanUse("<!DOCTYPE svg [<!ENTITY e SYSTEM 'file:///etc/passwd'>]><svg viewBox='0 0 1 1'><path d='&e;'/></svg>"));
    }

    /// <summary>The Swift core takes out the first comment and looks again from the start: the same text must be left.</summary>
    [Fact]
    public void Style_sheet_comments_are_removed_as_the_reference_does()
    {
        static string Reference(string css)
        {
            while (true)
            {
                var open = css.IndexOf("/*", StringComparison.Ordinal);
                if (open < 0) return css;
                var close = css.IndexOf("*/", open + 2, StringComparison.Ordinal);
                if (close < 0) return css;
                css = css.Remove(open, close + 2 - open);
            }
        }
        string[] cases =
        [
            "", "a{fill:red}", "/**/", "/*/", "/* a */b{}", "a/* b */c/* d */e", "a/* unclosed", "*/a/*",
            // Text on both sides of a comment forms a new one.
            "//**/* x */b", "a//**/**/*/z", "/*a*//*b*/c", "//**//**/*/", "/ /**/ *", "//**/*/",
        ];
        foreach (var css in cases) Assert.Equal(Reference(css), SvgEmblem.WithoutComments(css));
        var random = new Random(7);
        for (var round = 0; round < 20_000; round++)
        {
            var css = string.Concat(Enumerable.Range(0, random.Next(0, 24)).Select(_ => "/*a "[random.Next(0, 4)]));
            Assert.Equal(Reference(css), SvgEmblem.WithoutComments(css));
        }
        // A sheet of nothing but comments costs its length, not its square.
        var many = string.Concat(Enumerable.Repeat("/**/", 100_000));
        Assert.Equal("", SvgEmblem.WithoutComments(many));
        var joints = "/" + string.Concat(Enumerable.Repeat("/**", 3_000)) + "*/";
        Assert.Equal(Reference(joints), SvgEmblem.WithoutComments(joints));
    }
}
