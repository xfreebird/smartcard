using System.Security.Cryptography;

namespace MoldSign.Core.PhoneSigner;

/// <summary>Position of each document in the batch the phone approves once.</summary>
public sealed class PhoneSignerBatch(IReadOnlyList<string> documents)
{
    private readonly string _id = Guid.NewGuid().ToString("D").ToUpperInvariant();
    private int _position = -1;

    /// <summary>Batches larger than one approval may list are split; each part is approved on its own.</summary>
    public (string Batch, int Index, IReadOnlyList<string> Documents) Next()
    {
        var current = Interlocked.Increment(ref _position);
        const int size = PhoneSignerContract.MaxDocuments;
        var part = current / size;
        var start = Math.Min(part * size, documents.Count);
        return ($"{_id}-{part}", current - part * size, documents.Skip(start).Take(size).ToArray());
    }
}

#if !LEGACY
/// <summary>
/// Builds each document on the computer and asks the connected phone for the card signature
/// (spec/phone-signer.md §7). The consent callback of <see cref="IDocumentSigner"/> is never used: approval and
/// the PIN happen on the phone, and this computer must not ask for, show or store a PIN for the phone's card.
/// </summary>
public sealed class PhoneDocumentSigner(SigningService service, PhoneSignerComputerSession session, byte[] certificate,
                                        PhoneSignerBatch batch, Action<PhoneSignerStage?> stage,
                                        CancellationToken cancellation = default) : IDocumentSigner
{
    private readonly string _certificateSha256 = Convert.ToHexStringLower(SHA256.HashData(certificate));

    public SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                           string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
                           PdfSignatureReason? reason = null) =>
        Sign(input, format, packaging, placement: null, reason);

    public SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
                                  PdfStampPlacement placement, string requester = "Tu", string? reader = null,
                                  string? expectedCertificateSha1 = null) =>
        Sign(input, format, packaging, placement, reason: null);

    private SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, PdfStampPlacement? placement,
                            PdfSignatureReason? reason)
    {
        cancellation.ThrowIfCancellationRequested();
        // One place per document, taken even when the document then fails to read: the phone's list stays in step.
        var place = batch.Next();
        return service.SignRemote(input, format, packaging, certificate, digestInfo =>
        {
            try
            {
                var request = new PhoneSignerSignRequest(place.Batch, place.Index, place.Documents, _certificateSha256, digestInfo);
                return session.SignAndWait(request, certificate, reached => stage(reached), cancellation);
            }
            catch (OperationCanceledException)
            {
                throw new CardException(CardErrorKind.Cancelled, "Signing cancelled");
            }
            finally
            {
                stage(null);
            }
        }, placement, reason);
    }
}
#endif
