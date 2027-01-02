#if !LEGACY
using System.Security.Cryptography;

namespace MoldSign.Core;

public sealed class RomanianCEIImages
{
    internal RomanianCEIImages(IdentityDocument? document, byte[]? handwriting, CertificateSummary signer)
    {
        Document = document;
        Handwriting = handwriting;
        Signer = signer;
    }

    internal const int TransferLimit = 600 * 1024;

    public static RomanianCEIImages FromPhone(byte[] bytes, CertificateSummary signer)
    {
        if (bytes.Length is < 52 or > TransferLimit || !signer.IsRomanianCEI || !RomanianCEIProfile.Issued(signer.Der) ||
            !bytes.AsSpan(0, 4).SequenceEqual("CEI1"u8) || !bytes.AsSpan(4, 32).SequenceEqual(SHA256.HashData(signer.Der)))
            throw new IdentityDocumentException();
        var offset = 36;
        byte[] File()
        {
            if (bytes.Length - offset < 4) throw new IdentityDocumentException();
            var length = System.Buffers.Binary.BinaryPrimitives.ReadInt32BigEndian(bytes.AsSpan(offset, 4));
            offset += 4;
            if (length < 0 || length > bytes.Length - offset) throw new IdentityDocumentException();
            var file = bytes.AsSpan(offset, length).ToArray();
            offset += length;
            return file;
        }
        var sod = File();
        var dg1 = File();
        var dg2 = File();
        var ink = File();
        if (offset != bytes.Length) throw new IdentityDocumentException();
        var dg7 = ink.Length == 0 ? null : ink;
        IdentityDocumentIntegrity.Verify(sod, dg1, dg2, null, dg7, romanian: true);
        var doc = new IdentityDocument(dg1, dg2, null);
        if (doc.IssuingState != "ROU") throw new IdentityDocumentException();
        return new RomanianCEIImages(doc, dg7 is null ? null : IdentityDocument.ReadHandwriting(dg7), signer);
    }

    public IdentityDocument? Document { get; }
    internal CertificateSummary Signer { get; }
    internal byte[]? Handwriting { get; }
    internal string Holder => Signer.CommonName;

    internal byte[] Save(bool ink) => ink
        ? [.. SHA256.HashData(Signer.Der), .. Handwriting ?? throw new IdentityDocumentException()]
        : Document?.SavedPreview(Signer.Der) ?? throw new IdentityDocumentException();

    internal static RomanianCEIImages Restore(CertificateSummary signer, byte[]? details, byte[]? ink)
    {
        if (!signer.IsRomanianCEI || details is null && ink is null) throw new IdentityDocumentException();
        var document = details is null ? null : IdentityDocument.FromSavedPreview(details, signer.Der);
        if (document is not null && document.IssuingState != "ROU") throw new IdentityDocumentException();
        byte[]? signature = null;
        if (ink is not null)
        {
            if (!ink.AsSpan().StartsWith(SHA256.HashData(signer.Der))) throw new IdentityDocumentException();
            signature = ink[32..];
            IdentityDocument.ValidateHandwriting(signature);
        }
        return new RomanianCEIImages(document, signature, signer);
    }

    internal PdfStampPlacement Placement(PdfStampEmblem ink)
    {
        if (Handwriting is null || ink.RasterBytes is null) throw new IdentityDocumentException();
        return new PdfStampPlacement(Emblem: ink, ShowsAppName: false)
        {
            HandwritingCertificate = SHA256.HashData(Signer.Der)
        };
    }

    public override string ToString() => "RomanianCEIImages(<redacted>)";
}

public sealed partial class SigningService
{
    /// <summary>
    /// The photo, details and handwritten signature of the Romanian identity card in a reader, with the number
    /// printed on the card (CAN). No PIN is sent. One attempt: the commands run without another program's between
    /// them and without a wait for a person. Whether the card gives them through a reader is the card's to say:
    /// its refusal by status word is <see cref="CardErrorKind.ContactlessOnly"/>; a number it does not accept, a
    /// lost connection, an answer that does not verify and another card's certificate end as they always did.
    /// </summary>
    internal RomanianCEIImages ReadRomanianImages(string reader, byte[] certificate, string can, CancellationToken cancellation)
    {
        lock (s_cardLock)
        {
            if (IdentityConnect is null || string.IsNullOrEmpty(reader) || certificate.Length == 0)
                throw new IdentityDocumentException();
            cancellation.ThrowIfCancellationRequested();
            using var transport = IdentityConnect(reader);
            if (!transport.IsLocalReader || transport.ReaderName != reader || TokenRecognizer.Family(transport.Atr) is not null)
                throw new IdentityDocumentException();
            transport.BeginExclusive(required: true);
            try
            {
                IdentityDocument doc;
                byte[]? handwriting;
                using (var channel = CeiPace.Open(transport, can, cancellation))
                {
                    channel.SelectTravelApplication();
                    (byte[], ushort) Send(byte ins, int parameters, byte[]? data, int? le)
                    {
                        cancellation.ThrowIfCancellationRequested();
                        return channel.Send(ins, parameters, data, le);
                    }
                    byte[] Read(BacFile file) => BacSession.ReadFile(file, Send) ?? throw new IdentityDocumentException();
                    var sod = Read(BacFile.SecurityObject);
                    var dg1 = Read(BacFile.MachineReadableZone);
                    var dg2 = Read(BacFile.Face);
                    var dg7 = BacSession.ReadFile(BacFile.Handwriting, Send);
                    IdentityDocumentIntegrity.Verify(sod, dg1, dg2, null, dg7, romanian: true);
                    doc = new IdentityDocument(dg1, dg2, null);
                    if (doc.IssuingState != "ROU") throw new IdentityDocumentException();
                    handwriting = dg7 is null ? null : IdentityDocument.ReadHandwriting(dg7);
                }
                cancellation.ThrowIfCancellationRequested();
                var signer = new RomanianCEICard(transport).ReadCertificate();
                if (!signer.Der.AsSpan().SequenceEqual(certificate)) throw new IdentityDocumentException();
                return new RomanianCEIImages(doc, handwriting, signer);
            }
            finally { transport.EndExclusive(unpower: true); }
        }
    }
}
#endif
