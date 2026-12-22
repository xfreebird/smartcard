using System.Text;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>
/// "Apply to all queued PDFs" in the Windows app: one document's stamp for every PDF of the queue, each fitted to
/// its own pages, so a file shorter than the one the stamp was made on is still signed and stamped.
/// </summary>
public sealed class QueuedStampTests : IClassFixture<PdfStructureTests.Signer>, IDisposable
{
    private readonly PdfStructureTests.Signer _signer;
    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-queue-").FullName;

    public QueuedStampTests(PdfStructureTests.Signer signer) => _signer = signer;

    public void Dispose() => Directory.Delete(_folder, recursive: true);

    /// <summary>A file with <paramref name="pages"/> pages: page n is object 10 + n.</summary>
    private static byte[] Document(int pages) => TestPdf.Build(
    [
        (1, $"<< /Type /Pages /Kids [{string.Join(" ", Enumerable.Range(11, pages).Select(number => $"{number} 0 R"))}] /Count {pages} /MediaBox [0 0 600 800] >>"),
        .. Enumerable.Range(11, pages).Select(number => (number, "<< /Type /Page /Parent 1 0 R >>")),
        (40, "<< /Type /Catalog /Pages 1 0 R >>"),
    ], root: 40);

    private string Queued(string name, byte[] content)
    {
        var path = Path.Combine(_folder, name);
        File.WriteAllBytes(path, content);
        return path;
    }

    private byte[] Sign(byte[] pdf, PdfStampPlacement stamp) =>
        new PadesSigner(_signer.Pki.Trust).Sign(pdf, _signer.Identity.Certificate, _signer.Identity.Sign, stamp);

    /// <summary>The pages (1-based) whose objects the signing update wrote again.</summary>
    private static int[] PagesChanged(byte[] signed, byte[] original, int pages)
    {
        var update = TestPdf.Update(signed, original);
        return [.. Enumerable.Range(1, pages).Where(page => update.Contains($"\n{10 + page} 0 obj", StringComparison.Ordinal))];
    }

    [Fact]
    public void A_stamp_on_pages_5_to_7_still_signs_and_stamps_a_two_page_file_of_the_queue()
    {
        byte[] eight = Document(8), two = Document(2);
        var first = Queued("eight.pdf", eight);
        var shorter = Queued("two.pdf", two);
        var stamp = new PdfStampPlacement(Page: 4).Selecting([4, 5, 6], preferred: 4).BoundTo(eight);
        Assert.NotNull(stamp.DocumentSHA256);

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, shorter]);

        // The document the stamp was made on keeps it, still bound to its bytes.
        Assert.Same(stamp, stamps[first]);
        var signedFirst = Sign(eight, stamps[first]!);
        Assert.Equal([5, 6, 7], PagesChanged(signedFirst, eight, 8));

        // The two-page file has none of those pages: its last page takes the stamp.
        var fitted = stamps[shorter]!;
        Assert.Equal(1, fitted.Page);
        Assert.False(fitted.AllPages);
        Assert.Empty(fitted.OtherPages ?? []);
        Assert.Null(fitted.DocumentSHA256);
        Assert.Equal([1], fitted.StampedPages(2));
        // The look is the same stamp.
        Assert.Equal((stamp.X, stamp.Y, stamp.Width, stamp.Height, stamp.Reason, stamp.Emblem, stamp.ShowsAppName),
            (fitted.X, fitted.Y, fitted.Width, fitted.Height, fitted.Reason, fitted.Emblem, fitted.ShowsAppName));

        var signed = Sign(two, fitted);
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        var update = TestPdf.Update(signed, two);
        Assert.Equal([2], PagesChanged(signed, two, 2));
        Assert.Equal(1, TestPdf.Count(update, "/Subtype /Widget"));
        Assert.Equal(0, TestPdf.Count(update, "/Subtype /Stamp"));
        Assert.Contains("TEST SIGNER", TestPdf.StampText(update), StringComparison.Ordinal);

        // Without the fitting the same file is refused: this is what the queue did before.
        var copied = stamp with { DocumentSHA256 = null };
        Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => Sign(two, copied)).Kind);
    }

    [Fact]
    public void Pages_the_other_document_has_are_kept_and_all_pages_stays_all_pages()
    {
        byte[] eight = Document(8), six = Document(6), three = Document(3);
        var first = Queued("eight.pdf", eight);
        var some = Queued("six.pdf", six);
        var few = Queued("three.pdf", three);
        var stamp = new PdfStampPlacement(Page: 5).Selecting([4, 5, 6], preferred: 5).BoundTo(eight);

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, some, few]);
        Assert.Equal([5, 4], stamps[some]!.StampedPages(6));
        Assert.Equal([5, 6], PagesChanged(Sign(six, stamps[some]!), six, 6));
        Assert.Equal([2], stamps[few]!.StampedPages(3));

        var everywhere = new PdfStampPlacement(Page: 7, AllPages: true).BoundTo(eight);
        var all = QueuedStamp.ForQueue(everywhere, first, [first, few])[few]!;
        Assert.True(all.AllPages);
        Assert.Equal(2, all.Page);
        Assert.Null(all.DocumentSHA256);
        Assert.Equal([1, 2, 3], PagesChanged(Sign(three, all), three, 3));
    }

    [Fact]
    public void A_file_whose_pages_cannot_be_counted_keeps_the_stamp_unbound()
    {
        var eight = Document(8);
        var first = Queued("eight.pdf", eight);
        var text = Queued("not-a-pdf.pdf", Encoding.ASCII.GetBytes("plain text"));
        var missing = Path.Combine(_folder, "gone.pdf");
        var stamp = new PdfStampPlacement(Page: 4).Selecting([4, 5, 6], preferred: 4).BoundTo(eight);
        var unbound = stamp with { DocumentSHA256 = null };

        var stamps = QueuedStamp.ForQueue(stamp, first, [first, text, missing]);
        // Signing then says what is wrong with the file; the stamp is not changed by a guess.
        Assert.Equal(unbound, stamps[text]);
        Assert.Equal(unbound, stamps[missing]);
        Assert.Equal(unbound, QueuedStamp.For(stamp, null));
        Assert.Equal(unbound, QueuedStamp.For(stamp, []));
        Assert.Equal(unbound, QueuedStamp.ForFile(stamp, _folder));
    }

    [Fact]
    public void A_stamp_turned_off_for_the_queue_is_off_for_every_document()
    {
        var first = Queued("eight.pdf", Document(8));
        var other = Queued("two.pdf", Document(2));
        var stamps = QueuedStamp.ForQueue(null, first, [first, other]);
        Assert.Equal(2, stamps.Count);
        Assert.All(stamps.Values, Assert.Null);
    }
}
