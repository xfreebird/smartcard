namespace MoldSign.Core;

/// <summary>Document signing boundary for desktop orchestration and hardware-free scenarios.</summary>
public interface IDocumentSigner
{
    SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
        PdfStampPlacement placement, string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null)
        => throw new CardException(CardErrorKind.Format, "Visible signatures are not supported by this signer");
    /// <param name="reason">Written to a PDF signature (/Reason); null = the standard one. XAdES has no reason.</param>
    SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                    string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
                    PdfSignatureReason? reason = null);

    /// <summary>Route a wallet job by its selected identity. Single-identity signers retain the legacy calls.</summary>
    SignResult SignDocument(SigningDocumentJob job, XadesPackaging packaging, ConsentProvider consent,
        string reader, string certificateSha1, string? certificateSha256, PdfSignatureReason? reason) =>
        job.Stamp is not null && job.Format == SignatureFormat.PadesT
            ? SignVisible(job.Path, job.Format, packaging, consent, job.Stamp with { Reason = job.Stamp.Reason ?? reason },
                reader: reader, expectedCertificateSha1: certificateSha1)
            : Sign(job.Path, job.Format, packaging, consent, reader: reader,
                expectedCertificateSha1: certificateSha1, reason: reason);
}

public sealed record SigningDocumentJob(string Path, SignatureFormat Format, PdfStampPlacement? Stamp = null)
{
    /// <summary>
    /// This document as the card that signs takes it (spec/country-profiles.md, "One flow, adjusted by the card"):
    /// XAdES with time and with validation data become plain XAdES for a Romanian identity card, and a stamp made
    /// of a card's handwritten signature is left out for every card but the one it was read from.
    /// </summary>
    public SigningDocumentJob For(CertificateSummary signer)
    {
        ArgumentNullException.ThrowIfNull(signer);
        var ownInk = Stamp is not { IsHandwritten: true } ink || signer.IsRomanianCEI &&
            ink.HandwritingCertificate.AsSpan().SequenceEqual(System.Security.Cryptography.SHA256.HashData(signer.Der));
        return this with { Format = SignatureFormats.ForCard(Format, signer.IsRomanianCEI), Stamp = ownInk ? Stamp : null };
    }
}
public sealed record DocumentBatchResult(IReadOnlyList<SignResult> Completed, Exception? Error);
public sealed class DocumentBatchBusyException() : InvalidOperationException("A document batch is already running.");

/// <summary>One frozen local batch: concurrency, scoped authorization, partial results and per-document failure reporting.</summary>
public sealed class DocumentBatchSigner(IDocumentSigner signer)
{
    private int _active;

    public DocumentBatchResult Sign(IReadOnlyList<SigningDocumentJob> jobs, string reader, string certificateSha1,
                                    XadesPackaging packaging, ConsentProvider authorize,
                                    Action<SigningDocumentJob, SignResult>? completed = null,
                                    CancellationToken cancellationToken = default,
                                    Action<SigningDocumentJob, Exception>? failed = null,
                                    PdfSignatureReason? reason = null, CertificateSummary? selectedCertificate = null)
    {
        var snapshot = jobs.ToArray();
        if (Interlocked.CompareExchange(ref _active, 1, 0) != 0) throw new DocumentBatchBusyException();
        var results = new List<SignResult>();
        try
        {
            if (snapshot.Length == 0) return new DocumentBatchResult([], null);
            // Each format by the name of what the card makes of it: a Romanian identity card's PDF has no timestamp.
            BatchConsentDocument[] Documents(bool romanian) =>
                [.. snapshot.Select(job => new BatchConsentDocument(job.Path, SignatureFormats.Label(job.Format, romanian)))];
            using var consent = new BatchConsentSession(certificateSha1, "Tu",
                Documents(selectedCertificate?.IsRomanianCEI == true), authorize);
            // Every document must still belong to the selection, including later uses of a batch PIN.
            ConsentResult Authorize(ConsentRequest request)
            {
                // A caller that did not say which card signs learns it here, before anything was approved.
                if (selectedCertificate is null && request.Certificate.IsRomanianCEI) consent.NameFormats(Documents(true));
                selectedCertificate ??= request.Certificate;
                selectedCertificate.EnsureSameCard(request.Certificate);
                return consent.Request(request);
            }
            foreach (var job in snapshot)
            {
                cancellationToken.ThrowIfCancellationRequested();
                try
                {
                    var result = signer.SignDocument(job, packaging, Authorize, reader, certificateSha1,
                        selectedCertificate?.Sha256, reason);
                    results.Add(result);
                    completed?.Invoke(job, result);
                }
                catch (Exception error) when (error is IOException || error is FormatException || error is CardException { Kind: CardErrorKind.Format or CardErrorKind.Network })
                {
                    if (failed is null || selectedCertificate?.IsUsbToken == true)
                        return new DocumentBatchResult(results.AsReadOnly(), error);
                    consent.SkipFailedDocument(job.Path);
                    failed(job, error);
                }
            }
            return new DocumentBatchResult(results.AsReadOnly(), null);
        }
        catch (Exception error) { return new DocumentBatchResult(results.AsReadOnly(), error); }
        finally { Interlocked.Exchange(ref _active, 0); }
    }
}
