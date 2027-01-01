using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core.Tests;

public sealed class RomanianCEITests : IDisposable
{
    private readonly string _folder = Directory.CreateTempSubdirectory().FullName;
    private readonly ECDsa _key = ECDsa.Create(ECCurve.NamedCurves.nistP384);
    private readonly byte[] _certificate;
    private readonly string _input;
    private readonly SigningService _service;
    private readonly Reader _reader;

    public RomanianCEITests()
    {
        _certificate = Certificate("Alice");
        _reader = new Reader(_certificate, _key);
        _service = new SigningService(() => _reader) { RomanianCEIEnabled = true };
        _input = Path.Combine(_folder, "contract.pdf");
        File.WriteAllBytes(_input, PadesParsingTests.Pdf("<</Type/Catalog /Pages 2 0 R>>"));
    }

    private byte[] Certificate(string holder)
    {
        var request = new CertificateRequest("CN=" + holder, _key, HashAlgorithmName.SHA384);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        return cert.RawData;
    }

    public void Dispose()
    {
        _key.Dispose();
        Directory.Delete(_folder, recursive: true);
    }

    private SignResult Sign(ConsentProvider consent) => _service.SignDocument(
        new(_input, SignatureFormat.PadesB), XadesPackaging.Detached, consent, _reader.ReaderName,
        Convert.ToHexString(SHA1.HashData(_certificate)), Convert.ToHexString(SHA256.HashData(_certificate)), null);

    [Fact]
    public void Contact_signs_and_verifies_without_Moldovan_services()
    {
        Assert.True(_service.Certificate(_reader.ReaderName).IsRomanianCEI);
        Assert.Equal(0, _reader.Attempts);
        var output = Sign(request =>
        {
            Assert.True(request.Certificate.IsRomanianCEI);
            Assert.Equal("PAdES-B", request.Format);
            return ConsentResult.WithPin("012345");
        });
        Assert.Equal(1, _reader.Attempts);
        var bytes = File.ReadAllBytes(Assert.Single(output.OutputFiles));
        Assert.DoesNotContain("/Location(Moldova)", Encoding.Latin1.GetString(bytes));
        var report = Assert.Single(Validator.ValidatePdf(bytes));
        Assert.True(report.ContentIntact && report.SignatureValid);
        Assert.False(report.ChainTrusted);
        Assert.Null(report.TimestampTime);
        bytes[7] = (byte)'6';
        Assert.False(Assert.Single(Validator.ValidatePdf(bytes)).ContentIntact);
    }

    [Fact]
    public void Card_swap_after_approval_stops_before_VERIFY()
    {
        var failure = Assert.Throws<CardException>(() => Sign(_ =>
        {
            _reader.Certificate = Certificate("Bob");
            return ConsentResult.WithPin("012345");
        }));
        Assert.Equal(CardErrorKind.CardChanged, failure.Kind);
        Assert.Equal(0, _reader.Attempts);
    }

    [Theory]
    [InlineData("1234")]
    [InlineData("1234567")]
    [InlineData("12345A")]
    public void Wrong_role_or_format_never_reaches_card(string pin)
    {
        Assert.Equal(CardErrorKind.InvalidPinFormat, Assert.Throws<CardException>(() => Sign(_ => ConsentResult.WithPin(pin))).Kind);
        Assert.Equal(0, _reader.Attempts);
    }

    [Fact]
    public void Wrong_PIN_is_never_retried()
    {
        _reader.Status = 0x63C2;
        Assert.Equal(2, Assert.Throws<CardException>(() => Sign(_ => ConsentResult.WithPin("012345"))).RemainingAttempts);
        Assert.Equal(1, _reader.Attempts);
        Assert.Single(Directory.GetFiles(_folder));
    }

    private sealed class Reader(byte[] certificate, ECDsa key) : ICardTransport
    {
        public string ReaderName => "Synthetic CEI";
        public bool IsLocalReader => true;
        public byte[] Certificate { get; set; } = certificate;
        public int Attempts { get; private set; }
        public ushort Status { get; set; } = 0x9000;
        public void Dispose() { }

        public byte[] Transmit(byte[] apdu)
        {
            switch (apdu[1])
            {
                case 0xA4:
                    if (apdu[2] == 2) Assert.Equal("00A4020C02CE8E", Convert.ToHexString(apdu));
                    break;
                case 0xB0:
                    var offset = (apdu[2] << 8) | apdu[3];
                    return [.. Certificate.AsSpan(offset, apdu[4]), 0x90, 0];
                case 0x20:
                    Attempts++;
                    Assert.Equal("002000050C303132333435FFFFFFFFFFFF", Convert.ToHexString(apdu));
                    return [(byte)(Status >> 8), (byte)Status];
                case 0x22:
                    Assert.Equal("002241B60680010484018E", Convert.ToHexString(apdu));
                    break;
                case 0x2A:
                    Assert.Equal(48, apdu[4]);
                    return [.. key.SignHash(apdu.AsSpan(5, 48), DSASignatureFormat.IeeeP1363FixedFieldConcatenation), 0x90, 0];
                default: throw new InvalidOperationException("Unexpected command");
            }
            return [0x90, 0];
        }
    }
}
