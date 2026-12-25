namespace MoldSign.Core;

/// <summary>Native Desktop Suite request; enabled explicitly by the installed desktop host only.</summary>
public sealed record BridgeFileSigningRequest(
    IReadOnlyList<string> Files, string Destination, string Format, XadesPackaging Packaging,
    string Algorithm, string? CertificateBase64, bool Pdf, bool XmlResponse = false, PdfStampPlacement? Stamp = null);

/// <summary>Injectable file-signing boundary. The host obtains explicit consent before invoking it.</summary>
public interface IBridgeFileSigner
{
    string Sign(BridgeFileSigningRequest request, CardEntry card, ConsentProvider consent);

    /// <summary>The same request with the card at another device (PS-08): no reader, no consent, no PIN here.</summary>
    string SignRemote(BridgeFileSigningRequest request, byte[] certificateDer, Func<byte[], byte[]> remoteSignature) =>
        throw new NotSupportedException("This file signer cannot use a card on another device");
}

public sealed class BridgeFileSigner(SigningService signing) : IBridgeFileSigner
{
    public string Sign(BridgeFileSigningRequest request, CardEntry card, ConsentProvider consent)
    {
        if (request.Pdf)
            signing.SignPdf(request.Files.Single(), request.Destination, consent, "MoldSign Desktop Suite",
                card.Reader, card.Certificate.Sha1, request.Stamp, expectedCertificateSha256: card.Certificate.Sha256);
        else
            signing.SignXades(request.Files, Format(request), request.Packaging, request.Destination, consent,
                "MoldSign Desktop Suite", card.Reader, card.Certificate.Sha1, request.Algorithm,
                expectedCertificateSha256: card.Certificate.Sha256);
        return request.Destination;
    }

    public string SignRemote(BridgeFileSigningRequest request, byte[] certificateDer, Func<byte[], byte[]> remoteSignature)
    {
        var signed = request.Pdf
            ? signing.SignPdfRemote(File.ReadAllBytes(request.Files.Single()), certificateDer, remoteSignature, request.Stamp)
            : signing.SignXadesRemote(request.Files, Format(request), request.Packaging, certificateDer, remoteSignature,
                                      request.Algorithm);
        // Like the reader's path: the destination is created, never replaced.
        using var output = new FileStream(request.Destination, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        output.Write(signed);
        return request.Destination;
    }

    private static XadesFormat Format(BridgeFileSigningRequest request) => request.Format switch
    {
        "XAdES-BES" => XadesFormat.Bes,
        "XAdES-T" => XadesFormat.T,
        "XAdES-C" => XadesFormat.C,
        _ => throw new InvalidDataException("Unsupported signature format"),
    };
}
