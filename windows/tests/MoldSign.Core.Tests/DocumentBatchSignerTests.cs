namespace MoldSign.Core.Tests;

public sealed class DocumentBatchSignerTests
{
    private static readonly CertificateSummary Certificate = new()
    {
        CommonName = "FICTIONAL HOLDER", Subject = "CN=Fixture", Issuer = "CN=Fixture",
        NotBefore = DateTimeOffset.UnixEpoch, NotAfter = DateTimeOffset.UnixEpoch.AddYears(100),
        SerialNumber = "01", Sha1 = new string('A', 40), Der = [],
    };

    [Fact]
    public void Frozen_batch_forwards_selected_identity_and_prompts_once()
    {
        var signer = new FakeSigner();
        var runner = new DocumentBatchSigner(signer);
        var jobs = new List<SigningDocumentJob> { new("a.pdf", SignatureFormat.PadesT), new("b.pdf", SignatureFormat.PadesT) };
        var prompts = 0;
        signer.BeforeSign = _ => jobs.Clear();
        var result = runner.Sign(jobs, "selected reader", Certificate.Sha1, XadesPackaging.Detached,
            _ => { prompts++; return ConsentResult.WithPin("0000"); }); // simulator-only
        Assert.Null(result.Error);
        Assert.Equal(2, result.Completed.Count);
        Assert.Equal(1, prompts);
        Assert.All(signer.Identities, identity => Assert.Equal(("selected reader", Certificate.Sha1), identity));
        Assert.True(signer.LastConsent!(Request("b.pdf")).IsCancelled); // runner disposed its scoped PIN session
    }

    [Fact]
    public void Duplicate_start_is_rejected_and_first_failure_stops_remaining_jobs()
    {
        var signer = new FakeSigner();
        var runner = new DocumentBatchSigner(signer);
        signer.BeforeSign = count =>
        {
            Assert.Throws<DocumentBatchBusyException>(() => runner.Sign([], "fixture", Certificate.Sha1,
                XadesPackaging.Detached, _ => ConsentResult.Cancelled));
            if (count == 2) throw new CardException(CardErrorKind.WrongPin, "Fixture rejection");
        };
        var result = runner.Sign([new("a.pdf", SignatureFormat.PadesT), new("b.pdf", SignatureFormat.PadesT), new("c.pdf", SignatureFormat.PadesT)],
            "fixture", Certificate.Sha1, XadesPackaging.Detached, _ => ConsentResult.WithPin("0000"));
        Assert.Single(result.Completed);
        Assert.Equal(CardErrorKind.WrongPin, Assert.IsType<CardException>(result.Error).Kind);
        Assert.Equal(2, signer.Identities.Count);
        Assert.True(signer.LastConsent!(Request("b.pdf")).IsCancelled);
    }

    [Fact]
    public void Cancellation_before_first_file_does_not_request_a_pin()
    {
        using var cancellation = new CancellationTokenSource(); cancellation.Cancel();
        var signer = new FakeSigner();
        var result = new DocumentBatchSigner(signer).Sign([new("a.pdf", SignatureFormat.PadesT)],
            "fixture", Certificate.Sha1, XadesPackaging.Detached,
            _ => throw new InvalidOperationException("No consent expected"), cancellationToken: cancellation.Token);
        Assert.IsAssignableFrom<OperationCanceledException>(result.Error);
        Assert.Empty(signer.Identities);
    }

    [Fact]
    public void Document_failure_is_reported_and_later_documents_continue()
    {
        var signer = new FakeSigner { BeforeSign = count => { if (count == 2) throw new CardException(CardErrorKind.Format, "Unsupported PDF"); } };
        var failures = new List<string>();
        var result = new DocumentBatchSigner(signer).Sign(
            [new("a.pdf", SignatureFormat.PadesT), new("bad.pdf", SignatureFormat.PadesT), new("c.pdf", SignatureFormat.PadesT)],
            "fixture", Certificate.Sha1, XadesPackaging.Detached, _ => ConsentResult.WithPin("0000"),
            failed: (job, _) => failures.Add(job.Path));
        Assert.Null(result.Error);
        Assert.Equal(2, result.Completed.Count);
        Assert.Equal(["bad.pdf"], failures);
        Assert.Equal(3, signer.Identities.Count);
    }

    [Fact]
    public void EPass2003_batch_stops_on_timestamp_failure_even_when_other_documents_can_be_skipped()
    {
        var selected = Certificate with { IsEPass2003 = true };
        var signer = new FakeSigner
        {
            BeforeSign = _ => throw new CardException(CardErrorKind.Network, "Test timestamp failure"),
        };
        var result = new DocumentBatchSigner(signer).Sign(
            [new("first.pdf", SignatureFormat.PadesT), new("second.pdf", SignatureFormat.PadesT)],
            "fixture", selected.Sha1, XadesPackaging.Detached, _ => ConsentResult.Cancelled,
            failed: (_, _) => Assert.Fail("A token operation must stop the batch"), selectedCertificate: selected);
        Assert.Equal(CardErrorKind.Network, Assert.IsType<CardException>(result.Error).Kind);
        Assert.Single(signer.Identities);
    }

    [Fact]
    public void EPass2003_batch_rejects_an_eid_with_the_same_certificate_before_consent()
    {
        var selected = Certificate with { IsEPass2003 = true };
        var result = new DocumentBatchSigner(new FakeSigner()).Sign([new("first.pdf", SignatureFormat.PadesT)],
            "fixture", selected.Sha1, XadesPackaging.Detached,
            _ => throw new InvalidOperationException("Unexpected PIN prompt"), selectedCertificate: selected);
        Assert.Equal(CardErrorKind.CardChanged, Assert.IsType<CardException>(result.Error).Kind);
        Assert.Empty(result.Completed);
    }

    [Fact]
    public void The_batch_reason_reaches_every_document_and_a_stamp_without_one()
    {
        var signer = new FakeSigner();
        var own = new PdfStampPlacement(Reason: PdfSignatureReason.Endorsed);
        var result = new DocumentBatchSigner(signer).Sign(
            [new("plain.pdf", SignatureFormat.PadesT), new("stamped.pdf", SignatureFormat.PadesT, new PdfStampPlacement()),
             new("own.pdf", SignatureFormat.PadesT, own)],
            "reader", Certificate.Sha1, XadesPackaging.Detached, _ => ConsentResult.WithPin("0000"), // simulator-only
            reason: PdfSignatureReason.Approved);
        Assert.Null(result.Error);
        Assert.Equal([PdfSignatureReason.Approved, PdfSignatureReason.Approved, PdfSignatureReason.Endorsed], signer.Reasons);
        Assert.Equal([false, true, true], signer.Stamped);
    }

    /// <summary>
    /// A stamp with a place of its own on each page (spec/pdf/visible-signature.md) is handed to the signer as the
    /// document carries it: the batch adds its reason and changes nothing else.
    /// </summary>
    [Fact]
    public void Each_documents_stamp_reaches_the_signer_with_the_places_of_its_pages()
    {
        var signer = new FakeSigner();
        var both = new PdfStampPlacement().Selecting([0, 2], preferred: 0)
            .Placing(SigningCoreTests.TopLeft, 0).Placing(SigningCoreTests.BottomRight, 2).BoundTo([1, 2, 3]);
        var shorter = both.Fitted(2) with { Reason = PdfSignatureReason.Endorsed };
        var result = new DocumentBatchSigner(signer).Sign(
            [new("three.pdf", SignatureFormat.PadesT, both), new("two.pdf", SignatureFormat.PadesT, shorter)],
            "reader", Certificate.Sha1, XadesPackaging.Detached, _ => ConsentResult.WithPin("0000"), // simulator-only
            reason: PdfSignatureReason.Approved);
        Assert.Null(result.Error);
        Assert.Equal([both with { Reason = PdfSignatureReason.Approved }, shorter], signer.Placements);
        Assert.Equal(SigningCoreTests.TopLeft, signer.Placements[0].PlaceOn(0));
        Assert.Equal(SigningCoreTests.BottomRight, signer.Placements[0].PlaceOn(2));
        Assert.Equal(both.DocumentSHA256, signer.Placements[0].DocumentSHA256);
        // The shorter document shows the stamp on the page it has, at that page's place.
        Assert.Equal(new PdfStampPlacement(Reason: PdfSignatureReason.Endorsed) { Place = SigningCoreTests.TopLeft }, signer.Placements[1]);
        // The document's own stamp is as it was.
        Assert.Null(both.Reason);
    }

    [Fact]
    public void Without_a_batch_reason_nothing_is_named()
    {
        var signer = new FakeSigner();
        var result = new DocumentBatchSigner(signer).Sign(
            [new("plain.pdf", SignatureFormat.PadesT), new("stamped.pdf", SignatureFormat.PadesT, new PdfStampPlacement())],
            "reader", Certificate.Sha1, XadesPackaging.Detached, _ => ConsentResult.WithPin("0000")); // simulator-only
        Assert.Null(result.Error);
        Assert.Equal([null, null], signer.Reasons);
    }

    private static ConsentRequest Request(string file) => new()
    { Certificate = Certificate, Documents = [file], Format = "PAdES-T", Requester = "Tu" };

    private sealed class FakeSigner : IDocumentSigner
    {
        public List<(string?, string?)> Identities { get; } = [];
        public Action<int>? BeforeSign { get; set; }
        public ConsentProvider? LastConsent { get; private set; }
        public List<PdfSignatureReason?> Reasons { get; } = [];
        public List<bool> Stamped { get; } = [];
        public List<PdfStampPlacement> Placements { get; } = [];
        public SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                                      PdfStampPlacement placement, string requester = "Tu", string? reader = null,
                                      string? expectedCertificateSha1 = null)
        {
            Stamped.Add(true);
            Placements.Add(placement);
            return Sign(input, format, packaging, consent, requester, reader, expectedCertificateSha1, placement.Reason);
        }

        public SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                               string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
                               PdfSignatureReason? reason = null)
        {
            Reasons.Add(reason);
            if (Stamped.Count < Reasons.Count) Stamped.Add(false);
            LastConsent = consent;
            Identities.Add((reader, expectedCertificateSha1));
            BeforeSign?.Invoke(Identities.Count);
            var decision = consent(Request(Path.GetFileName(input)));
            if (decision.IsCancelled) throw new CardException(CardErrorKind.Cancelled, "Fixture cancellation");
            return new SignResult([input + ".signed"], Certificate, "PAdES-T");
        }
    }
}
