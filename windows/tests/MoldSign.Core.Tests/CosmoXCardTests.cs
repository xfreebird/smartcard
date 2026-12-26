using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using static MoldSign.Core.Tests.VectorFile;

namespace MoldSign.Core.Tests;

/// <summary>CosmoXCard over fake transports: exact APDU sequence, SW mapping, 61xx loop, certificate read.</summary>
public partial class CosmoXCardTests
{
    [Fact]
    public void Authenticate_sends_the_reference_sequence_and_opens_the_channel()
    {
        var serial = Ascii("kdf", "serial_ascii");
        var seed = Ascii("kdf", "seed_ascii");
        var transport = new ScriptedTransport(AuthenticationScript());

        var card = new CosmoXCard(transport);
        card.Authenticate();

        transport.AssertDone();
        Assert.True(card.HasSecureChannel);
        Assert.Equal(serial, card.SerialNumber);
        Assert.Equal(seed, card.RandomSeed);

        // SSC = plain[8..<16] || rnd_ifd[8..<16]; plain[0..<16] is the documented challenge.
        var challenge = Bytes("response_decode", "challenge");
        Assert.Equal([.. challenge[8..16], .. IasEcc.RndIfd[8..16]], card.Channel!.Ssc);
    }

    [Fact]
    public void Authenticate_with_a_bad_card_cryptogram_is_sm_out_of_sync()
    {
        var response = Bytes("response_decode", "response");
        response[0] ^= 0xFF;
        var transport = new ScriptedTransport(
            ("*", "9000"), ("*", "9000"), ("*", "9000"),
            ("*", "0410" + Hex.Encode(Ascii("kdf", "serial_ascii")) + "9000"),
            ("*", "9000"), ("*", Hex.Encode(Ascii("kdf", "seed_ascii")) + "9000"),
            ("*", "9000"), ("*", String("external_auth", "rnd_icc") + "9000"),
            ("*", Hex.Encode(response) + "9000"));

        var card = new CosmoXCard(transport);
        var e = Assert.Throws<CardException>(card.Authenticate);
        Assert.Equal(CardErrorKind.SmOutOfSync, e.Kind);
        Assert.False(card.HasSecureChannel);
    }

    [Fact]
    public void Authentication_setup_failure_stops_before_external_authentication()
    {
        var transport=new ScriptedTransport(("*","9000"),("*","6982"));
        var card=new CosmoXCard(transport);
        Assert.Throws<CardException>(card.Authenticate);Assert.False(card.HasSecureChannel);transport.AssertDone();
    }

    [Fact]
    public void Short_D003_stops_before_derivation_or_PIN()
    {
        var transport=new ScriptedTransport(("*","9000"),("*","9000"),("*","9000"),("00B0000012","041001029000"));
        var card=new CosmoXCard(transport);
        Assert.Equal(CardErrorKind.CardNotResponding,Assert.Throws<CardException>(card.Authenticate).Kind);
        Assert.False(card.HasSecureChannel);transport.AssertDone();
    }

    [Fact]
    public void Verify_pin_sends_the_vector_but_rejects_bare_success()
    {
        var wrapped = Root.GetProperty("sm").GetProperty("wrap").EnumerateArray()
            .Single(c => c.GetProperty("apdu").GetString() == "00200003083132333435363738")
            .GetProperty("wrapped").GetString()!;
        var transport = new ScriptedTransport((wrapped, "9000"));
        var card = new CosmoXCard(transport) { Channel = SecureChannelVectorTests.FreshChannel() };
        var channel=card.Channel;

        Assert.Equal(CardErrorKind.SmOutOfSync,Assert.Throws<CardException>(()=>card.VerifyPin("12345678")).Kind);

        transport.AssertDone();
        // SW-only answer: SSC still advanced for the response (initial + 2).
        var expected = Bytes("sm", "ssc_initial");
        SecureChannelVectorTests.Increment(expected);
        SecureChannelVectorTests.Increment(expected);
        Assert.Equal(expected, channel!.Ssc);
        Assert.False(card.HasSecureChannel);
    }

    [Theory]
    [InlineData("63C2", CardErrorKind.WrongPin, 2)]
    [InlineData("63C0", CardErrorKind.WrongPin, 0)]
    [InlineData("6983", CardErrorKind.PinBlocked, 0)]
    [InlineData("6985", CardErrorKind.CardStateStuck, null)]
    [InlineData("6988", CardErrorKind.SmOutOfSync, null)]
    [InlineData("6A82", CardErrorKind.UnexpectedStatus, null)]
    public void Verify_pin_maps_status_words(string sw, CardErrorKind kind, int? remaining)
    {
        var transport = new ScriptedTransport(("*", sw));
        var card = new CosmoXCard(transport) { Channel = SecureChannelVectorTests.FreshChannel() };

        var e = Assert.Throws<CardException>(() => card.VerifyPin("1234"));

        Assert.Equal(kind, e.Kind);
        Assert.Equal(remaining, e.RemainingAttempts);
        Assert.Equal(Convert.ToUInt16(sw, 16), e.StatusWord);
        // 6988 drops the session; the others keep it in sync for the next command.
        Assert.Equal(kind != CardErrorKind.SmOutOfSync, card.HasSecureChannel);
    }

    [Theory]
    [InlineData("123")]
    [InlineData("123456789")]
    [InlineData("12ă4")]
    public void Verify_pin_rejects_bad_formats_without_touching_the_card(string pin)
    {
        var transport = new ScriptedTransport();
        var card = new CosmoXCard(transport) { Channel = SecureChannelVectorTests.FreshChannel() };
        var e = Assert.Throws<CardException>(() => card.VerifyPin(pin));
        Assert.Equal(CardErrorKind.InvalidPinFormat, e.Kind);
        transport.AssertDone();
    }

    [Fact]
    public void Sign_sends_mse_set_then_internal_authenticate()
    {
        var sm = Root.GetProperty("sm").GetProperty("wrap").EnumerateArray().ToList();
        var mse = sm.Single(c => c.GetProperty("name").GetString() == "MSE SET sign template").GetProperty("wrapped").GetString()!;
        var sim = new SimulatedSmCard(Bytes("sm", "sess_enc"), Bytes("sm", "sess_mac"), Bytes("sm", "ssc_initial"))
        {
            InternalAuthenticate = digestInfo => SHA256.HashData(digestInfo).Concat(new byte[480]).ToArray(),
        };
        var card = new CosmoXCard(sim) { Channel = SecureChannelVectorTests.FreshChannel() };
        var digestInfo = Bytes("digest_info", "digest_info");

        var signature = card.Sign(digestInfo);

        Assert.Equal(512, signature.Length);
        Assert.Equal(SHA256.HashData(digestInfo), signature[..32]);
        Assert.Equal(mse, Hex.Encode(sim.Commands[0]));
        Assert.Equal(0x88, sim.Commands[1][1]);
        Assert.True(sim.GetResponseCount > 0, "a 512-byte SM response must come back through GET RESPONSE");
    }

    [Fact]
    public void Read_certificate_returns_the_full_outer_sequence_and_survives_chunks_ending_in_00_or_80()
    {
        // DER-shaped EF content: 30 82 LLLL 30 82 ..., 1799 bytes like the reference card, with the bytes
        // at the 128-byte chunk boundaries forced to 00 / 80 (the Swift double-unpad would truncate them).
        var file = new byte[1799];
        RandomNumberGenerator.Fill(file);
        file[0] = 0x30; file[1] = 0x82; file[2] = (1799 - 4) >> 8; file[3] = (1799 - 4) & 0xFF;
        file[4] = 0x30; file[5] = 0x82;
        file[15] = 0x00;            // end of the 16-byte header read
        file[4 + 128 - 1] = 0x00;   // end of chunk 1
        file[4 + 256 - 2] = 0x80;   // "80 00" tail at the end of chunk 2
        file[4 + 256 - 1] = 0x00;
        file[4 + 384 - 1] = 0x80;   // end of chunk 3

        var sim = new SimulatedSmCard(Bytes("sm", "sess_enc"), Bytes("sm", "sess_mac"), Bytes("sm", "ssc_initial"))
        {
            EfContent = file,
        };
        var card = new CosmoXCard(sim) { Channel = SecureChannelVectorTests.FreshChannel() };

        var der = card.ReadCertificate();

        Assert.Equal(file, der);
        // SELECT MF, SELECT ADF (P2=04), SELECT EF 0001, then READ BINARY 0/16 and 4/128 chunks.
        Assert.Equal("A4000C", Hex.Encode(sim.Commands[0].AsSpan(1, 3)));
        Assert.Equal("A40404", Hex.Encode(sim.Commands[1].AsSpan(1, 3)));
        Assert.Equal("A40204", Hex.Encode(sim.Commands[2].AsSpan(1, 3)));
        Assert.Equal((0, 16), sim.Reads[0]);
        Assert.Equal((4, 128), sim.Reads[1]);
        Assert.Equal((4 + 14 * 128, 1795 - 14 * 128), sim.Reads[^1]);
        Assert.Equal(1 + 15, sim.Reads.Count);
    }

    [Fact]
    public void Read_certificate_rejects_a_file_that_is_not_a_sequence()
    {
        var sim = new SimulatedSmCard(Bytes("sm", "sess_enc"), Bytes("sm", "sess_mac"), Bytes("sm", "ssc_initial"))
        {
            EfContent = Enumerable.Repeat((byte)0xFF, 64).ToArray(),
        };
        var card = new CosmoXCard(sim) { Channel = SecureChannelVectorTests.FreshChannel() };
        var e = Assert.Throws<CardException>(() => card.ReadCertificate());
        Assert.Equal(CardErrorKind.UnexpectedResponse, e.Kind);
    }

    [Fact]
    public void Sm_transmit_without_authentication_fails_cleanly()
    {
        var card = new CosmoXCard(new ScriptedTransport());
        var e = Assert.Throws<CardException>(card.SelectMF);
        Assert.Equal(CardErrorKind.SmOutOfSync, e.Kind);
    }

    [Fact]
    public void Certificate_summary_reads_cn_and_sha1()
    {
        using var rsa = RSA.Create(2048);
        var request = new CertificateRequest("CN=ION POPESCU, C=MD", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));
        var der = cert.Export(X509ContentType.Cert);

        var summary = CertificateSummary.FromDer(der);

        Assert.Equal("ION POPESCU", summary.CommonName);
        Assert.Equal(Hex.Encode(SHA1.HashData(der)), summary.Sha1);
        Assert.Equal(40, summary.Sha1.Length);
    }

    [Fact]
    public void Certificate_summary_reads_surname_and_given_name_with_diacritics()
    {
        using var rsa = RSA.Create(2048);
        var subject = new X500DistinguishedNameBuilder();
        subject.AddCountryOrRegion("MD");
        subject.Add("2.5.4.4", "Mîndru", UniversalTagNumber.UTF8String);   // SN
        subject.Add("2.5.4.42", "Ștefan", UniversalTagNumber.UTF8String);  // GN
        subject.AddCommonName("Ștefan Mîndru");
        var request = new CertificateRequest(subject.Build(), rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddYears(1));

        var summary = CertificateSummary.FromDer(cert.Export(X509ContentType.Cert));

        Assert.Equal("Mîndru", summary.Surname);
        Assert.Equal("Ștefan", summary.GivenName);
        Assert.Equal(("Mîndru", "Ștefan"), summary.NameParts());
    }

    [Theory]
    [InlineData("POPESCU ION", "POPESCU", "ION")]
    [InlineData("Rusu Ana Maria", "Rusu", "Ana Maria")]
    [InlineData("RUSU", "RUSU", "")]
    public void Name_parts_fall_back_to_the_common_name(string commonName, string surname, string given)
    {
        var summary = new CertificateSummary
        {
            CommonName = commonName, Subject = $"CN={commonName}", Issuer = "CN=MDQSign", SerialNumber = "01",
            NotBefore = DateTimeOffset.UnixEpoch, NotAfter = DateTimeOffset.UnixEpoch, Sha1 = "00", Der = [],
        };
        Assert.Equal((surname, given), summary.NameParts());
    }

    [Fact]
    public void Default_output_path_never_overwrites()
    {
        var dir = Directory.CreateTempSubdirectory("moldsign-test-");
        try
        {
            var input = Path.Combine(dir.FullName, "contract.pdf");
            File.WriteAllText(input, "x");
            var first = SigningService.DefaultOutputPath(input);
            Assert.Equal(Path.Combine(dir.FullName, "contract-semnat.pdf"), first);
            File.WriteAllText(first, "y");
            Assert.Equal(Path.Combine(dir.FullName, "contract-semnat (2).pdf"), SigningService.DefaultOutputPath(input));
        }
        finally
        {
            dir.Delete(recursive: true);
        }
    }
}
