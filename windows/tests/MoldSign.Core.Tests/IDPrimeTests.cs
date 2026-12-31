using System.Security.Cryptography;
using System.Text.Json;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class IDPrimeTests
{
    internal const string UserPin = SimulatedIDPrime.UserPin, SignaturePin = SimulatedIDPrime.SignaturePin;
    private const string Reader = SimulatedIDPrime.Name;
    private static byte[] Info => DigestInfo.Sha256("synthetic IDPrime test"u8);

    internal static SigningService Service(Func<SimulatedIDPrime> connect, TestIdentity identity, FakePki pki) =>
        new(connect, pki.Trust)
        {
            ExperimentalTokens = true,
            RequiredIDPrimeReader = Reader,
            OpenIDPrime = (transport, enabled) => new IDPrimeCard(transport, enabled, identity.Chain[0], identity.Chain[1]),
        };

    private static IDPrimeCard Open(SimulatedIDPrime token, TestIdentity identity) =>
        new(token, true, identity.Chain[0], identity.Chain[1]);

    [Fact]
    public void Shared_vector_discovers_the_compressed_certificate_and_matches_the_signing_commands()
    {
        var path = Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "idprime.json");
        using var json = JsonDocument.Parse(File.ReadAllBytes(path));
        byte[] Bytes(string key) => Hex.Decode(json.RootElement.GetProperty(key).GetString()!);
        var files = json.RootElement.GetProperty("files").EnumerateObject()
            .ToDictionary(f => Convert.ToUInt16(f.Name, 16), f => Hex.Decode(f.Value.GetString()!));
        var profile = TokenRecognizer.IDPrimeProfileFor(Bytes("atr"));
        Assert.Equal(IDPrimeProfile.Md940, profile);
        var selected = Assert.Single(IDPrimeIdentity.Read(profile!.Value, files[0x0204], files[5], files[0x0101], f => files[f]));
        Assert.Equal(2, selected.Slot);
        Assert.Equal(0x83, selected.PinReference);
        Assert.Equal(Bytes("certificate"), selected.Der);
        var info = Bytes("digestInfo");
        Assert.Equal(Bytes("select"), IDPrimeCard.SelectApplication);
        Assert.Equal(Bytes("mse"), IDPrimeCard.SetSigningKey(selected.KeyReference));
        Assert.Equal(Bytes("hash"), IDPrimeCard.SetDigest(info[^32..]));
        Assert.Equal(Bytes("compute"), IDPrimeCard.ComputeSignature);
        Assert.True(PhoneSignerDigestPolicy.Verify(Bytes("signature"), info, selected.Der));
    }

    [Fact]
    public void Every_profile_signs_with_each_selected_key_and_the_correct_pin_role()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        foreach (var profile in Enum.GetValues<IDPrimeProfile>())
        foreach (var signer in new[] { identity, identity.Second! })
        {
            var dedicated = profile == IDPrimeProfile.Md940 && signer == identity.Second;
            using var token = new SimulatedIDPrime(identity, profile);
            var service = Service(() => token, identity, pki);
            var selected = CertificateSummary.FromDer(signer.Certificate);
            var (signature, summary) = service.SignDigestInfo(Info, request =>
            {
                Assert.Equal(selected.Der, request.Certificate.Der);
                Assert.Equal(dedicated, request.Certificate.UsesSignaturePin);
                Assert.True(request.Certificate.IsUsbToken && request.Certificate.IsIDPrime);
                Assert.False(request.Certificate.IsEPass2003);
                Assert.False(token.Exclusive);
                Assert.Equal(0, token.PinAttempts);
                return ConsentResult.WithPin(dedicated ? SignaturePin : UserPin);
            }, reader: Reader, expectedCertificateSha256: selected.Sha256);
            Assert.Equal(selected.Sha256, summary.Sha256);
            Assert.Equal(1, token.PinAttempts);
            Assert.Equal(2, token.Transactions);
            Assert.Equal(1, token.Unpowers);
            Assert.Equal(1, token.Continuations);
            Assert.True(token.Disposed);
            Assert.True(signer.Key.VerifyHash(Info[^32..], signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        }
        Assert.Equal(3, identity.SignCalls);
        Assert.Equal(3, identity.Second!.SignCalls);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Case_four_framing_follows_the_negotiated_protocol_for_select_and_hash(bool t0)
    {
        using var identity = new TestIdentity();
        foreach (var profile in new[] { IDPrimeProfile.Md930, IDPrimeProfile.Md940 })
        {
            using var token = new SimulatedIDPrime(identity, profile) { UsesT0 = t0 };
            if (profile == IDPrimeProfile.Md940) token.Atr = Hex.Decode("3B7F96000080318065B085A1B2C3120FFE829000");
            var signature = Open(token, identity).Sign(Info, UserPin, identity.Certificate);
            Assert.True(PhoneSignerDigestPolicy.Verify(signature, Info, identity.Certificate));
            var selects = profile == IDPrimeProfile.Md940 ? 4 : 3;
            Assert.Equal(t0 ? 2 * selects + 1 : 0, token.Case4Continuations);
            Assert.Equal(1, token.HashCommands);
            Assert.Equal(1, token.PinAttempts);
        }
    }

    [Fact]
    public void A_T0_length_error_after_verify_never_replays_the_hash_or_login()
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedIDPrime(identity, IDPrimeProfile.Md930) { UsesT0 = true, RejectHashLength = true };
        var card = Open(token, identity);
        Assert.Throws<CardException>(() => card.Sign(Info, UserPin, identity.Certificate));
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(1, token.HashCommands);
        Assert.Equal(0, identity.SignCalls);
        Assert.Equal(1, token.Unpowers);
    }

    [Theory]
    [InlineData(3072)]
    [InlineData(4096)]
    public void Larger_keys_sign_a_pdf_through_the_service_with_an_offline_timestamp(int bits)
    {
        using var identity = new TestIdentity(keyBits: bits);
        using var pki = new FakePki(identity);
        using var token = new SimulatedIDPrime(identity);
        var service = Service(() => token, identity, pki);
        var pdf = service.SignPdfBytes(MinimalPdf(), _ => ConsentResult.WithPin(UserPin), reader: Reader);
        var report = Assert.Single(Validator.ValidatePdf(pdf));
        Assert.True(report.ContentIntact && report.SignatureValid && report.TimestampImprintValid == true, report.Notes);
        Assert.Equal(bits / 1024 - 1, token.Continuations);
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(1, pki.TimestampRequests);
        using var original = new SimulatedIDPrime(identity, IDPrimeProfile.Md930);
        if (bits == 3072) Assert.Throws<CardException>(() => Open(original, identity));
        else Assert.Single(Open(original, identity).Certificates);
        Assert.Equal(0, original.PinAttempts);
        using var plus = new SimulatedIDPrime(identity, IDPrimeProfile.Md930Plus);
        Assert.Single(Open(plus, identity).Certificates);
    }

    [Fact]
    public void The_profile_reader_feature_and_trust_checks_precede_any_consent()
    {
        using var identity = new TestIdentity();
        using var disabled = new SimulatedIDPrime(identity);
        using var wrongReader = new SimulatedIDPrime(identity);
        using var unknown = new SimulatedIDPrime(identity) { Atr = Hex.Decode("3B7F96000080318065B0850300EF120FFE829000") };
        using var blocked = new SimulatedIDPrime(identity);
        var disabledService = new SigningService(() => disabled) { NativeTokensEnabled = false };
        var other = new SigningService(() => wrongReader) { ExperimentalTokens = true, RequiredIDPrimeReader = "Simulated" };
        var unsupported = new SigningService(() => unknown) { ExperimentalTokens = true };
        var nonSigning = new SigningService(() => blocked) { ExperimentalTokens = true };
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => disabledService.Certificate()).Kind);
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => other.Certificate()).Kind);
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => unsupported.Certificate()).Kind);
        Assert.Equal(CardErrorKind.UnsupportedToken, Assert.Throws<CardException>(() => nonSigning.EncryptionIdentities()).Kind);
        Assert.Equal(0, disabled.Commands + wrongReader.Commands + unknown.Commands + blocked.Commands);

        using var untrusted = new SimulatedIDPrime(identity);
        var realChain = new SigningService(() => untrusted) { ExperimentalTokens = true };
        Assert.Throws<CardException>(() => realChain.SignDigestInfo(Info, _ => throw new InvalidOperationException()));
        Assert.Equal(0, untrusted.PinAttempts);
        Assert.True(untrusted.Commands > 0);
        Assert.False(untrusted.Exclusive);
    }

    [Fact]
    public void Consent_requires_a_full_current_selection_and_SHA256()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        var sha1Info = Hex.Decode("3021300906052B0E03021A05000414" + new string('0', 40));
        var first = CertificateSummary.FromDer(pair.Certificate);
        foreach (var (fingerprint, digest) in new (string?, byte[])[]
        {
            (null, Info), (first.Sha256[..16], Info), (first.Sha256, sha1Info), (first.Sha256, new byte[32]),
        })
        {
            using var token = new SimulatedIDPrime(pair);
            var service = Service(() => token, pair, pki);
            var error = Assert.Throws<CardException>(() => service.SignDigestInfo(digest,
                _ => throw new InvalidOperationException("Unexpected consent"), reader: Reader,
                expectedCertificateSha1: first.Sha1, expectedCertificateSha256: fingerprint));
            Assert.Equal(digest.Length == Info.Length ? CardErrorKind.CardChanged : CardErrorKind.Format, error.Kind);
            Assert.Equal(0, token.PinAttempts);
        }
        using var expired = new TestIdentity(withSecond: true, expired: true);
        using var renewal = new SimulatedIDPrime(expired);
        var card = Open(renewal, expired);
        Assert.Equal(expired.Second!.Certificate, Assert.Single(card.Certificates));
        Assert.Throws<CardException>(() => card.Sign(Info, UserPin, expired.Certificate));
        Assert.Equal(0, renewal.PinAttempts);
    }

    [Fact]
    public void A_changed_key_or_pin_mapping_cannot_receive_a_pin_for_the_same_certificate()
    {
        using var identity = new TestIdentity();
        foreach (var field in new[] { 1, 7 })
        {
            using var token = new SimulatedIDPrime(identity);
            var card = Open(token, identity);
            token.Files[5][field] = field == 1 ? (byte)0x40 : (byte)3;
            var error = Assert.Throws<CardException>(() => card.Sign(Info, UserPin, identity.Certificate));
            Assert.Equal(CardErrorKind.CardChanged, error.Kind);
            Assert.Equal(0, token.PinAttempts);
            Assert.Equal(1, token.Unpowers);
        }
    }

    [Fact]
    public void A_same_profile_ATR_change_and_disabling_before_verify_stop_the_operation()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        foreach (var swap in new[] { true, false })
        {
            using var token = new SimulatedIDPrime(identity);
            var service = Service(() => token, identity, pki);
            service.Progress += (_, step) =>
            {
                if (step != SigningStep.Signing) return;
                if (swap)
                {
                    token.Atr[15] ^= 1;
                    token.Atr[^1] ^= 1;
                    Assert.True(TokenRecognizer.SupportsSigning(token.Atr));
                }
                else service.NativeTokensEnabled = false;
            };
            var error = Assert.Throws<CardException>(() => service.SignDigestInfo(Info,
                _ => ConsentResult.WithPin(UserPin), reader: Reader));
            Assert.Equal(swap ? CardErrorKind.CardChanged : CardErrorKind.UnsupportedToken, error.Kind);
            Assert.Equal(0, token.PinAttempts);
        }
    }

    [Fact]
    public void The_file_control_template_requires_one_size_and_an_unambiguous_file_identifier()
    {
        Assert.Equal(258, IDPrimeCard.FileLength(Hex.Decode("620481020102"), 0x0101));
        Assert.Equal(32, IDPrimeCard.FileLength(Hex.Decode("6F0783020101800120"), 0x0101));
        foreach (var invalid in new[] { "6200", "6F03800201", "6F06800101810101", "620780010383020204",
                                        "6F0B8302010183020101800104", "6F03800104FF" })
            Assert.Throws<CardException>(() => IDPrimeCard.FileLength(Hex.Decode(invalid), 0x0101));
    }

    [Fact]
    public void Invalid_or_ambiguous_metadata_never_reaches_login()
    {
        using var pair = new TestIdentity(withSecond: true);
        void Refuse(Action<Dictionary<ushort, byte[]>> change)
        {
            using var token = new SimulatedIDPrime(pair);
            change(token.Files);
            Assert.Throws<CardException>(() => Open(token, pair));
            Assert.Equal(0, token.PinAttempts);
            Assert.False(token.Exclusive);
        }
        Refuse(files => files[5][1] = files[5][9]); // repeated key
        Refuse(files => files[5][2] = files[5][10]); // repeated slot
        Refuse(files => files[5][7] = 2); // unsupported PIN
        Refuse(files => files[5][1] = 0xFF);
        Refuse(files => files[5] = files[5][..^1]);
        Refuse(files => files.Remove(5));
        Refuse(files => files[0x0204] = files[0x0204][..^1]);
        Refuse(files => files[0x0204][86 + 85] = 16); // container size disagrees with certificate
        Refuse(files => files[0x0101][0] = 20);
        Refuse(files => files[0x0101][8] = (byte)'x');
        Refuse(files => files[0x0101][2] = 4); // metadata alias
        Refuse(files => files[0x0101][23] = files[0x0101][2]); // duplicate EF
        Refuse(files => files[0x0101][4] ^= 1);
        Refuse(files => files[0x0241][^1] ^= 1); // zlib checksum
        Refuse(files => files[0x0241][3] = 0xFF); // oversized decompressed data
        Refuse(files => files[0x0241] = files[0x0241][..^1]);
        Refuse(files => files[0x0241] = [.. files[0x0241], 0]);
        Refuse(files =>
        {
            files[0x0241] = files[0x0240];
            files[0x0101][24] = files[0x0101][3];
            files[0x0101][25] = files[0x0101][4];
        });
    }

    [Fact]
    public void Empty_slots_and_unmapped_certificates_are_skipped_without_renumbering()
    {
        using var pair = new TestIdentity(withSecond: true);
        foreach (var deleted in new[] { true, false })
        {
            using var token = new SimulatedIDPrime(pair);
            if (deleted) token.Files[0x0204][86 + 80] = 0;
            else token.Files[5][8] = 0;
            var card = Open(token, pair);
            Assert.Equal(pair.Second!.Certificate, Assert.Single(card.Certificates));
            Assert.True(card.UsesSignaturePin(pair.Second.Certificate));
            Assert.Equal(0, token.PinAttempts);
        }
    }

    [Fact]
    public void Only_ascii_digits_are_valid_and_a_malformed_pin_is_refused_locally()
    {
        Assert.True(TokenRecognizer.IsValidIDPrimePin(new string('7', 16)));
        Assert.True(TokenRecognizer.IsValidIDPrimePin(UserPin));
        foreach (var invalid in new[] { "", "123", "123a", "123 ", "１２３４", new string('0', 17) })
            Assert.False(TokenRecognizer.IsValidIDPrimePin(invalid));
        using var identity = new TestIdentity();
        using var token = new SimulatedIDPrime(identity);
        var card = Open(token, identity);
        var error = Assert.Throws<CardException>(() => card.Sign(Info, "abcd", identity.Certificate));
        Assert.Equal(CardErrorKind.InvalidPinFormat, error.Kind);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(1, token.Transactions);
    }

    [Theory]
    [InlineData("wrong", CardErrorKind.WrongPin)]
    [InlineData("blocked", CardErrorKind.PinBlocked)]
    [InlineData("lost", CardErrorKind.CardNotResponding)]
    [InlineData("echo", CardErrorKind.UnexpectedResponse)]
    [InlineData("key", CardErrorKind.UnexpectedResponse)]
    [InlineData("signature", CardErrorKind.UnexpectedResponse)]
    public void Every_failure_stops_after_one_verify_and_drops_the_session(string fault, CardErrorKind expected)
    {
        using var identity = new TestIdentity();
        using var token = new SimulatedIDPrime(identity)
        {
            Blocked = fault == "blocked", LosePinAnswer = fault == "lost", BadEcho = fault == "echo",
            BadSignature = fault == "signature", RejectKey = fault == "key",
        };
        var card = Open(token, identity);
        var pin = fault == "wrong" ? SignaturePin : UserPin;
        var error = Assert.Throws<CardException>(() => card.Sign(Info, pin, identity.Certificate));
        Assert.Equal(expected, error.Kind);
        if (fault == "wrong") Assert.Equal(2, error.RemainingAttempts);
        if (fault == "lost") Assert.StartsWith("SafeNet PIN outcome unknown", error.Message);
        Assert.DoesNotContain(pin, error.Message);
        Assert.Throws<CardException>(() => card.Sign(Info, pin, identity.Certificate));
        Assert.Equal(1, token.PinAttempts);
        Assert.Equal(fault == "signature" ? 1 : 0, identity.SignCalls);
        Assert.Equal(1, token.Unpowers);
        Assert.False(token.Exclusive);
    }

    [Fact]
    public void Pin_warnings_are_separate_for_user_and_signature_roles()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        var service = Service(() => new SimulatedIDPrime(pair), pair, pki);
        service.UpdateReaderSlots([new(Reader, SlotState.Card, 1)]);
        var user = CertificateSummary.FromDer(pair.Certificate);
        var dedicated = CertificateSummary.FromDer(pair.Second!.Certificate);
        var error = Assert.Throws<CardException>(() => service.SignDigestInfo(Info, _ => ConsentResult.WithPin(UserPin),
            reader: Reader, expectedCertificateSha256: dedicated.Sha256));
        Assert.Equal(CardErrorKind.WrongPin, error.Kind);
        Assert.Null(service.TokenRemainingAttempts(Reader));
        Assert.Equal(2, service.TokenRemainingAttempts(Reader, true));
        service.SignDigestInfo(Info, request =>
        {
            Assert.Null(request.RemainingAttempts);
            return ConsentResult.WithPin(UserPin);
        }, reader: Reader, expectedCertificateSha256: user.Sha256);
        Assert.Equal(2, service.TokenRemainingAttempts(Reader, true));
        service.SignDigestInfo(Info, request =>
        {
            Assert.Equal(2, request.RemainingAttempts);
            return ConsentResult.WithPin(SignaturePin);
        }, reader: Reader, expectedCertificateSha256: dedicated.Sha256);
        Assert.Null(service.TokenRemainingAttempts(Reader, true));
    }
}
