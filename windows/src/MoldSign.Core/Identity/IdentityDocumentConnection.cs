namespace MoldSign.Core;

/// <summary>A transport that can reset the card on the connection it already holds (<c>SCARD_RESET_CARD</c>).</summary>
public interface IResettableCardTransport : ICardTransport
{
    void Reset();
}

/// <summary>
/// Another program holds the reader. Inner exception of the <see cref="CardException"/> an exclusive connection
/// fails with; an exclusive request is never downgraded to shared access.
/// </summary>
public sealed class ReaderBusyException() : Exception("Another program is using the reader");

/// <summary>
/// Reads the portrait and details for one selected certificate: one connection, one access attempt, no
/// signing-channel authentication and no PIN. The caller holds the card lock.
/// </summary>
internal static class IdentityDocumentConnection
{
    public static IdentityDocument Read(Func<string?, ICardTransport> connect, string reader,
#if LEGACY
                                        Func<byte[], bool> matchesCertificate,
#else
                                        byte[] expectedCertificateDer,
#endif
                                        string documentNumber, string birthDate, string expiryDate,
                                        CancellationToken cancellation)
    {
        cancellation.ThrowIfCancellationRequested();
        try
        {
            using var transport = connect(reader);
#if LEGACY
            void ResetApplication()
            {
                var connection = LegacySigningService.RequireIdentityCard(transport, reader, cancellation);
                connection.Reset();
                LegacySigningService.RequireIdentityCard(transport, reader, cancellation);
            }
#else
            if (TokenRecognizer.Family(transport.Atr) is not null)
                throw Fail(TravelDocumentFailure.WrongCard);
            cancellation.ThrowIfCancellationRequested();
            if (transport.ReaderName != reader) throw Fail(TravelDocumentFailure.WrongCard);
            var resettable = transport as IResettableCardTransport;
            void ResetApplication() => resettable?.Reset();
#endif

            // Discard stale secure messaging, then read the public EF 0001 on this same handle: a cached
            // certificate cannot tell whether the card in the reader changed.
            ResetApplication();
            var card = new Checked(transport, cancellation);
            if (card.Transmit([0x00, 0xA4, 0x04, 0x00, (byte)CosmoXCard.IasAid.Length, .. CosmoXCard.IasAid, 0x00]) is not [.., 0x90, 0x00])
                throw Fail(TravelDocumentFailure.ApplicationUnavailable);
            var certificate = PublicCertificate(card);
#if LEGACY
            if (!matchesCertificate(certificate)) throw Fail(TravelDocumentFailure.WrongCard);
#else
            if (!certificate.AsSpan().SequenceEqual(expectedCertificateDer)) throw Fail(TravelDocumentFailure.WrongCard);
#endif

            cancellation.ThrowIfCancellationRequested();
            ResetApplication();
            var document = TravelDocumentReader.Read(card, documentNumber, birthDate, expiryDate, cancellation);
            cancellation.ThrowIfCancellationRequested();
            CheckHolder(document.IssuingState, document.PersonalNumber, certificate);
#if LEGACY
            LegacySigningService.RequireIdentityCard(transport, reader, cancellation);
#endif
            return document;
        }
        catch (Exception e) when (e is not OperationCanceledException and not TravelDocumentException)
        {
            cancellation.ThrowIfCancellationRequested();
            throw Fail(e is CardException { InnerException: ReaderBusyException } ? TravelDocumentFailure.ReaderBusy : TravelDocumentFailure.ConnectionLost);
        }
    }

    private static TravelDocumentException Fail(TravelDocumentFailure failure) => new(failure);

    /// <summary>
    /// The issuing state recorded in DG1 and, when DG11 names one, the holder. A consistency check, independent of
    /// whether the document signer chains to a trusted country certificate.
    /// </summary>
    internal static void CheckHolder(string issuingState, string? personalNumber, byte[] certificate)
    {
        if (issuingState != "MDA") throw Fail(TravelDocumentFailure.InvalidDocument);
        if (personalNumber is not null && CertificateHolder.SubjectSerialNumber(certificate) != personalNumber)
            throw Fail(TravelDocumentFailure.WrongCard);
    }

    /// <summary>EF 0001 under the Generic ADF, in the clear: no authentication and no PIN command is sent.</summary>
    internal static byte[] PublicCertificate(ICardTransport transport)
    {
        static CardException Unusable() => new(CardErrorKind.CardNotResponding, "The public certificate could not be read");
        byte[] Exchange(byte[] command)
        {
            var result = new List<byte>();
            for (var i = 0; i < 8; i++)
            {
                var response = transport.Transmit(command);
                if (response.Length < 2) throw Unusable();
                result.AddRange(response.AsSpan(0, response.Length - 2));
                if (result.Count > 4096) throw Unusable();
                if (response[^2] != 0x61) return response is [.., 0x90, 0x00] ? [.. result] : throw Unusable();
                command = [0x00, 0xC0, 0x00, 0x00, response[^1]];
            }
            throw Unusable();
        }

        Exchange([0x00, 0xA4, 0x04, 0x04, (byte)CosmoXCard.GenericAdf.Length, .. CosmoXCard.GenericAdf, 0x00]);
        Exchange([0x00, 0xA4, 0x02, 0x04, 0x02, 0x00, 0x01, 0x00]);
        var certificate = new List<byte>();
        void Append(int count)
        {
            var part = Exchange([0x00, 0xB0, (byte)(certificate.Count >> 8), (byte)certificate.Count, (byte)count]);
            if (part.Length != count) throw Unusable();
            certificate.AddRange(part);
        }
        Append(2);
        if (certificate[0] != 0x30) throw Unusable();
        int payload = certificate[1];
        if (payload >= 128)
        {
            var width = payload & 127;
            if (width is < 1 or > 2) throw Unusable();
            Append(width);
            if (certificate[2] == 0) throw Unusable();
            payload = width == 1 ? certificate[2] : certificate[2] << 8 | certificate[3];
            if (payload < 128) throw Unusable();
        }
        var total = certificate.Count + payload;
        if (total > 4096) throw Unusable();
        while (certificate.Count < total) Append(Math.Min(128, total - certificate.Count));
        return [.. certificate];
    }

    /// <summary>
    /// Borrows one transport for both applications and checks cancellation around every command. The owner closes
    /// the connection.
    /// </summary>
    private sealed class Checked(ICardTransport transport, CancellationToken cancellation) : ICardTransport
    {
        public string ReaderName => transport.ReaderName;

#if NETFRAMEWORK
        public bool IsLocalReader => false;
        public byte[]? Atr => transport.Atr;
        public bool UsesT0 => transport.UsesT0;
        public bool PowerCycle() => false;
        public void BeginExclusive() => throw new NotSupportedException();
        public void BeginExclusive(bool required) => throw new NotSupportedException();
        public void EndExclusive() => throw new NotSupportedException();
        public void EndExclusive(bool unpower) => throw new NotSupportedException();
#endif

        public byte[] Transmit(byte[] apdu)
        {
            cancellation.ThrowIfCancellationRequested();
            var response = transport.Transmit(apdu);
            cancellation.ThrowIfCancellationRequested();
            return response;
        }

        public void Dispose() { }
    }
}
