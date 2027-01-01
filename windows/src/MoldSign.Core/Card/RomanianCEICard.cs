#if !LEGACY
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>2025 CEI, contact reader. One certificate-bound signing attempt per session.</summary>
internal sealed class RomanianCEICard(ICardTransport transport)
{
    private bool _used;

    private static CardException Invalid() => new(CardErrorKind.UnexpectedResponse, "Invalid CEI response.");

    private byte[] Exchange(byte[] command, int limit = 0)
    {
        using var bytes = new MemoryStream();
        for (var i = 0; i < 16; i++)
        {
            var response = transport.Transmit(command);
            if (response.Length < 2 || response.Length - 2 > limit - bytes.Length) throw Invalid();
            bytes.Write(response, 0, response.Length - 2);
            var status = (ushort)((response[^2] << 8) | response[^1]);
            if (status == 0x9000) return bytes.ToArray();
            if (response[^2] != 0x61)
                throw CardException.FromStatusWord(status == 0x63C0 ? (ushort)0x6983 : status);
            command = [0, 0xC0, 0, 0, response[^1]];
        }
        throw Invalid();
    }

    private void Select(string aid)
    {
        var bytes = Convert.FromHexString(aid);
        Exchange([0, 0xA4, 4, 0x0C, (byte)bytes.Length, .. bytes]);
    }

    internal CertificateSummary ReadCertificate()
    {
        Select("A000000077030C60000000FE00000500");
        Select("E828BD080FD25047656E65726963");
        Exchange([0, 0xA4, 2, 0x0C, 2, 0xCE, 0x8E]);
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
            using var key = cert.GetECDsaPublicKey();
            if (key?.ExportParameters(false).Curve.Oid.Value != "1.3.132.0.34" ||
                !der.AsSpan().SequenceEqual(cert.RawData)) throw Invalid();
            return CertificateSummary.FromDer(der) with { IsRomanianCEI = true };
        }
        catch (CryptographicException e)
        {
            throw new CardException(CardErrorKind.UnexpectedResponse, "Invalid CEI certificate.", innerException: e);
        }
    }

    internal byte[] Sign(byte[] digest, CertificateSummary approved, string pin)
    {
        if (_used || digest.Length != 48 || !approved.IsRomanianCEI) throw Invalid();
        _used = true;
        if (pin.Length != 6 || !pin.All(char.IsAsciiDigit))
            throw new CardException(CardErrorKind.InvalidPinFormat, "CEI signing requires six digits.");
        transport.BeginExclusive(required: true);
        try
        {
            approved.EnsureSameCard(ReadCertificate());
            byte[] verify = [0, 0x20, 0, 5, 12, .. new byte[12]];
            verify.AsSpan(5).Fill(0xFF);
            for (var i = 0; i < pin.Length; i++) verify[5 + i] = (byte)pin[i];
            try { Exchange(verify); }
            finally { CryptographicOperations.ZeroMemory(verify); }
            Exchange(Convert.FromHexString("002241B60680010484018E"));
            var raw = Exchange([0, 0x2A, 0x9E, 0x9A, 48, .. digest, 0], 96);
            if (raw.Length != 96) throw Invalid();
            return SigningAsn.Encode(w =>
            {
                using (w.PushSequence())
                {
                    w.WriteIntegerUnsigned(raw.AsSpan(0, 48));
                    w.WriteIntegerUnsigned(raw.AsSpan(48));
                }
            });
        }
        finally { transport.EndExclusive(unpower: true); }
    }
}
#endif
