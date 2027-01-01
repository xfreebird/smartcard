#if !LEGACY
using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>
/// What a card says about itself (spec/country-profiles.md, "The card says which card it is"). No setting and
/// no person chooses the country: the answer to reset and one read-only question decide it.
/// </summary>
internal static class RomanianCEIProfile
{
    /// <summary>"WMDA_ASP" in the historical bytes of the Moldovan CosmoX ID-A card.</summary>
    private static ReadOnlySpan<byte> MoldovanMarker => "WMDA_ASP"u8;

    /// <summary>The fifteen historical bytes of the CEI. Cards of other countries share the first five.</summary>
    private static ReadOnlySpan<byte> RomanianHistory =>
        [0x80, 0x73, 0x84, 0x21, 0xE0, 0x55, 0x69, 0x78, 0x00, 0x00, 0x80, 0x83, 0x07, 0x90, 0x00];

    private static ReadOnlySpan<byte> P384 => [0x06, 0x05, 0x2B, 0x81, 0x04, 0x00, 0x22];

    /// <summary>A card that says so is never asked whether it is another country's: its session starts untouched.</summary>
    internal static bool IsMoldovan(byte[]? atr) => atr is { Length: <= 33 } && atr.AsSpan().IndexOf(MoldovanMarker) >= 0;

    internal static bool IsRomanian(byte[]? atr) => atr is { Length: <= 33 } && atr.AsSpan().IndexOf(RomanianHistory) >= 0;

    /// <summary>Whether a signing certificate has the key of this profile (P-384). Says nothing about who issued it.</summary>
    internal static bool Issued(X509Certificate2 certificate) =>
        certificate.PublicKey.Oid.Value == "1.2.840.10045.2.1" &&
        certificate.PublicKey.EncodedParameters is { RawData: { } curve } && curve.AsSpan().SequenceEqual(P384);

    internal static bool Issued(byte[] der)
    {
        try
        {
            using var certificate = X509CertificateLoader.LoadCertificate(der);
            return Issued(certificate);
        }
        catch (CryptographicException) { return false; }
    }

    /// <summary>
    /// The signing PIN: six digits when the card is handed over, and as many as twelve characters, letters and
    /// signs included, once its holder changed it. Printable ASCII only: it goes to the card as those bytes.
    /// The authentication PIN is separate and only used for HUB.
    /// </summary>
    internal static bool AcceptsSigningPin(string? pin) =>
        pin is { Length: >= 6 and <= 12 } && pin.All(character => character is >= ' ' and <= '~');

    /// <summary>The six digits printed on the card (CAN). Not a PIN: it opens the contactless channel only.</summary>
    internal static bool AcceptsCan(string? can) => can is { Length: 6 } && can.All(char.IsAsciiDigit);
}

/// <summary>
/// How a key is chosen (MANAGE SECURITY ENVIRONMENT) and asked to sign. The card's documentation is not public,
/// so the forms are the ones programs that work with real cards send, in their order
/// (spec/country-profiles.md, "What the card is sent").
/// </summary>
/// <param name="Selection"><c>00 22 41 A4</c> (authentication template) or <c>00 22 41 B6</c> (signature template), with its data.</param>
/// <param name="Header">INTERNAL AUTHENTICATE <c>00 88 00 00</c> or COMPUTE DIGITAL SIGNATURE <c>00 2A 9E 9A</c>.</param>
/// <param name="AsksPinAgain">The signing PIN once more after the key is chosen: the signature key may ask it for every signature.</param>
internal sealed record CeiSigningForm(byte[] Selection, byte[] Header, bool AsksPinAgain)
{
    private static CeiSigningForm Of(byte template, string data, bool signature, bool asksPinAgain = false)
    {
        var bytes = Convert.FromHexString(data);
        return new([0, 0x22, 0x41, template, (byte)bytes.Length, .. bytes],
            signature ? [0, 0x2A, 0x9E, 0x9A] : [0, 0x88, 0, 0], asksPinAgain);
    }

    internal static IReadOnlyList<CeiSigningForm> Authentication { get; } =
    [
        Of(0xA4, "8004FF200800840181", false), Of(0xA4, "840181", false),
        Of(0xA4, "840181800104", false), Of(0xA4, "950140840181", false),
        Of(0xA4, "800104840181", false), Of(0xB6, "8004FF150800840181", true),
    ];

    internal static IReadOnlyList<CeiSigningForm> Signing { get; } =
    [
        Of(0xA4, "8004FF20080084018E", signature: false),
        Of(0xB6, "8004FF15080084018E", signature: true, asksPinAgain: true),
        Of(0xB6, "84018E", signature: true, asksPinAgain: true),
        Of(0xB6, "80010484018E", signature: true, asksPinAgain: true),
    ];
}

/// <summary>2025 CEI, contact reader. One certificate-bound signing attempt per session.</summary>
internal sealed class RomanianCEICard(ICardTransport transport)
{
    private bool _used;
    private CertificateSummary? _recognised;

    /// <summary>The signing certificate, as it was read when the card said which card it is; else read now.</summary>
    internal CertificateSummary Certificate => _recognised ?? ReadCertificate();

    private const string National = "A000000077030C60000000FE00000500";
    private const string Generic = "E828BD080FD25047656E65726963";
    private static readonly byte[] s_selectCertificate = [0, 0xA4, 2, 0x0C, 2, 0xCE, 0x8E];

    private static CardException Invalid() => new(CardErrorKind.UnexpectedResponse, "Invalid CEI response.");

    /// <summary>The card's answer and its status word; null when the answer has no status or more bytes than asked for.</summary>
    private (byte[] Data, ushort Status)? Answer(byte[] command, int limit)
    {
        using var bytes = new MemoryStream();
        for (var i = 0; i < 16; i++)
        {
            var response = transport.Transmit(command);
            if (response.Length < 2 || response.Length - 2 > limit - bytes.Length) return null;
            bytes.Write(response, 0, response.Length - 2);
            if (response[^2] != 0x61) return (bytes.ToArray(), (ushort)((response[^2] << 8) | response[^1]));
            command = [0, 0xC0, 0, 0, response[^1]];
        }
        return null;
    }

    private byte[] Exchange(byte[] command, int limit = 0)
    {
        if (Answer(command, limit) is not (var data, var status)) throw Invalid();
        if (status == 0x9000) return data;
        throw CardException.FromStatusWord(status == 0x63C0 ? (ushort)0x6983 : status);
    }

    private static byte[] Select(string aid)
    {
        var bytes = Convert.FromHexString(aid);
        return [0, 0xA4, 4, 0x0C, (byte)bytes.Length, .. bytes];
    }

    /// <summary>
    /// Asks a card in a local reader whether it is a CEI: four read-only commands, never a PIN or an
    /// authentication. A card that refuses one of them, or holds something else there, is not one (null): the
    /// Moldovan card has the same two applications and no such file. A lost connection is an error, not an answer.
    /// A card that is one has its signing certificate read at once, between the same two marks that keep other
    /// programs' commands out: a few commands, no wait for a person or the network.
    /// </summary>
    internal static RomanianCEICard? Probe(ICardTransport transport)
    {
        if (!transport.IsLocalReader) return null;
        var card = new RomanianCEICard(transport);
        transport.BeginExclusive();
        try
        {
            byte[] first = [];
            foreach (var (command, limit) in new[]
                     {
                         (Select(National), 0), (Select(Generic), 0), (s_selectCertificate, 0),
                         (new byte[] { 0, 0xB0, 0, 0, 2 }, 2),
                     })
            {
                if (card.Answer(command, limit) is not (var data, 0x9000)) return null;
                first = data;
            }
            if (first is not [0x30, _]) return null;
            card._recognised = card.ReadCertificate();
            return card;
        }
        finally { transport.EndExclusive(); }
    }

    internal CertificateSummary ReadCertificate(bool authentication = false)
    {
        Exchange(Select(National));
        Exchange(Select(Generic));
        Exchange(authentication ? [0, 0xA4, 2, 0x0C, 2, 0xCE, 0x81] : s_selectCertificate);
        using var bytes = new MemoryStream();
        void Read(int count)
        {
            var offset = (int)bytes.Length;
            var part = Exchange([0, 0xB0, (byte)(offset >> 8), (byte)offset, (byte)count], count);
            if (part.Length != count) throw Invalid();
            bytes.Write(part);
        }
        Read(2);
        var header = bytes.GetBuffer();
        if (header[0] != 0x30 || header[1] > 0x82 || header[1] == 0x80) throw Invalid();
        var length = (int)header[1];
        if (length >= 0x81)
        {
            var size = length - 0x80;
            Read(size);
            header = bytes.GetBuffer();
            length = size == 1 ? header[2] : (header[2] << 8) | header[3];
            if (length < (size == 1 ? 128 : 256)) throw Invalid();
        }
        var total = length + (int)bytes.Length;
        if (length == 0 || total > 4096) throw Invalid();
        while (bytes.Length < total) Read(Math.Min(192, total - (int)bytes.Length));
        var der = bytes.ToArray();
        try
        {
            using var cert = X509CertificateLoader.LoadCertificate(der);
            if (!RomanianCEIProfile.Issued(cert) || !der.AsSpan().SequenceEqual(cert.RawData)) throw Invalid();
            return CertificateSummary.FromDer(der);
        }
        catch (CryptographicException e)
        {
            throw new CardException(CardErrorKind.UnexpectedResponse, "Invalid CEI certificate.", innerException: e);
        }
    }

    /// <summary>
    /// One signature of a SHA-384 digest: the certificate is compared once more, the PIN goes to the card, and
    /// the known forms of the signing command are asked in their order (spec/country-profiles.md, "What the card
    /// is sent"). The commands run without another program's between them and end with the card's power taken
    /// away. Nothing here waits for a person or the network (Windows resets a card whose transaction idles).
    /// </summary>
    internal byte[] Sign(byte[] digest, CertificateSummary approved, string pin)
    {
        if (_used || digest.Length != 48 || !approved.IsRomanianCEI) throw Invalid();
        _used = true;
        if (!RomanianCEIProfile.AcceptsSigningPin(pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "The CEI signing PIN has 6 to 12 characters.");
        transport.BeginExclusive(required: true);
        try
        {
            approved.EnsureSameCard(ReadCertificate());
            SendPin(pin);
            return Sign(digest, approved, CeiSigningForm.Signing, () => SendPin(pin));
        }
        finally { transport.EndExclusive(unpower: true); }
    }

    internal byte[] AuthenticateHub(byte[] digest, CertificateSummary approved, string pin, CancellationToken cancellation)
    {
        if (_used || digest.Length != 48 || !approved.IsRomanianCEI || !RomanianHub.AcceptsPin(pin)) throw Invalid();
        _used = true;
        transport.BeginExclusive(required: true);
        try
        {
            approved.EnsureSameCard(ReadCertificate(authentication: true));
            cancellation.ThrowIfCancellationRequested();
            SendPin(pin, 3);
            return Sign(digest, approved, CeiSigningForm.Authentication, () => throw Invalid());
        }
        finally { transport.EndExclusive(unpower: true); }
    }

    /// <summary>
    /// VERIFY of the signing PIN: its characters as ASCII, filled to twelve bytes with FF. Anything but success
    /// is an error that ends the operation: a PIN the card did not accept is never sent a second time.
    /// </summary>
    private void SendPin(string pin, byte reference = 5)
    {
        byte[] verify = [0, 0x20, 0, reference, 12, .. new byte[12]];
        verify.AsSpan(5).Fill(0xFF);
        for (var i = 0; i < pin.Length; i++) verify[5 + i] = (byte)pin[i];
        try { Exchange(verify); }
        finally { CryptographicOperations.ZeroMemory(verify); }
    }

    /// <summary>
    /// Chooses the key and asks for the signature, one known form after another. A form the card refuses costs
    /// nothing: the next one is asked. The first 96 bytes the card returns are the answer and must be this
    /// certificate's signature. <paramref name="again"/> sends the PIN the card has just accepted once more,
    /// where a form needs it between choosing the key and signing.
    /// </summary>
    private byte[] Sign(byte[] digest, CertificateSummary approved, IReadOnlyList<CeiSigningForm> forms, Action again)
    {
        // What the card said last when it refused; "not found" when it was asked nothing.
        ushort refusal = 0x6A88;
        foreach (var form in forms)
        {
            if (Answer(form.Selection, Limit) is not (var reply, var selected)) throw Invalid();
            if (selected != 0x9000)
            {
                if (reply.Length != 0 || selected is not (0x6A80 or 0x6A86 or 0x6A88 or 0x6D00))
                    throw new CardException(CardErrorKind.UnexpectedStatus, "CEI key selection failed.", selected);
                refusal = selected;
                continue;
            }
            if (form.AsksPinAgain) again();
            if (Answer([.. form.Header, 48, .. digest, 0], Limit) is not (var raw, var status)) throw Invalid();
            if (status == 0x6D00 && raw.Length == 0) { refusal = status; continue; }
            if (status != 0x9000) throw new CardException(CardErrorKind.UnexpectedStatus, "CEI signing failed.", status);
            if (raw.Length != 96) throw Invalid();
            using var certificate = X509CertificateLoader.LoadCertificate(approved.Der);
            using var key = certificate.GetECDsaPublicKey();
            // A signature of another key is never a reason to ask the card again.
            if (key is null || !key.VerifyHash(digest, raw, DSASignatureFormat.IeeeP1363FixedFieldConcatenation)) throw Invalid();
            return DerSignature(raw);
        }
        throw new CardException(CardErrorKind.UnexpectedStatus, $"The CEI refused the signing command ({refusal:X4}).", refusal);
    }

    /// <summary>The most a card may answer to one of the signing commands; a signature is 96 bytes.</summary>
    private const int Limit = 4096;

    /// <summary>r and s side by side, as the card and XML signatures have them, into the DER form of CMS.</summary>
    internal static byte[] DerSignature(ReadOnlySpan<byte> raw)
    {
        if (raw.Length != 96) throw Invalid();
        // DER has no leading zero bytes; about one signature in 250 has a number that starts with one.
        static ReadOnlySpan<byte> Shortest(ReadOnlySpan<byte> number)
        {
            var start = 0;
            while (start < number.Length - 1 && number[start] == 0) start++;
            return number[start..];
        }
        var writer = new AsnWriter(AsnEncodingRules.DER);
        using (writer.PushSequence())
        {
            writer.WriteIntegerUnsigned(Shortest(raw[..48]));
            writer.WriteIntegerUnsigned(Shortest(raw[48..]));
        }
        return writer.Encode();
    }

    /// <summary>The DER form back into r and s side by side, 48 bytes each.</summary>
    internal static byte[] RawSignature(byte[] der)
    {
        try
        {
            var reader = new AsnReader(der, AsnEncodingRules.DER);
            var sequence = reader.ReadSequence();
            reader.ThrowIfNotEmpty();
            var raw = new byte[96];
            for (var part = 0; part < 2; part++)
            {
                var number = sequence.ReadIntegerBytes().Span;
                // Never a negative number; a leading zero only keeps the first bit from meaning one.
                if (number.Length == 0 || (number[0] & 0x80) != 0) throw Invalid();
                if (number.Length > 1 && number[0] == 0) number = number[1..];
                if (number.Length > 48) throw Invalid();
                number.CopyTo(raw.AsSpan(part * 48 + 48 - number.Length));
            }
            sequence.ThrowIfNotEmpty();
            return raw;
        }
        catch (AsnContentException) { throw Invalid(); }
    }
}
#endif
