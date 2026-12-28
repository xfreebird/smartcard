using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.Pkcs;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Real RSA with synthetic certificates. Neither PC/SC nor a network connection is used.</summary>
public sealed partial class LegacySigningTests
{
    internal const string EidReader = "Fixture reader 1";
    private const string EidAtr = "3BDF96008131FE4580738421E0574D44415F415350810F78";

    private static string Fingerprint(TestIdentity identity) => Convert.ToHexString(SHA256.HashData(identity.Certificate));

    internal static LegacySigningService Service(TestIdentity identity, FakePki pki, Func<ICardTransport> connect,
        Func<TokenFamily, ISafeNetClientProvider>? provider = null) =>
        new(_ => connect(), pki.Trust, identity.Chain[0], identity.Chain[1], provider);

    // Check exactly the bytes excluded by /ByteRange independently of the production PDF reader.
    internal static void VerifyPdf(byte[] original, byte[] signed, TestIdentity signer)
    {
        Assert.Equal(original, signed[..original.Length]);
        var text = Encoding.Latin1.GetString(signed);
        var range = Assert.Single(Regex.Matches(text, @"/ByteRange \[0 (\d+) (\d+) (\d+) \]"));
        int Number(int i) => int.Parse(range.Groups[i].Value, System.Globalization.CultureInfo.InvariantCulture);
        var start = Number(1);
        var end = Number(2);
        Assert.Equal(signed.Length, end + Number(3));
        Assert.Equal("/Contents<", text[(start - 9)..(start + 1)]);
        Assert.Equal('>', text[end - 1]);
        var encoded = Convert.FromHexString(text.AsSpan(start + 1, end - start - 2));
        AsnDecoder.ReadEncodedValue(encoded, AsnEncodingRules.DER, out _, out _, out var consumed);
        Assert.False(encoded.AsSpan(consumed).ContainsAnyExcept((byte)0));
        byte[] content = [.. signed.AsSpan(0, start), .. signed.AsSpan(end)];
        SignedCms Read()
        {
            var result = new SignedCms(new ContentInfo(content), detached: true);
            result.Decode(encoded[..consumed]);
            return result;
        }

        var cms = Read();
        cms.CheckSignature(verifySignatureOnly: true);
        var info = Assert.Single(cms.SignerInfos.Cast<SignerInfo>());
        Assert.Equal(signer.Certificate, info.Certificate!.RawData);
        Assert.Equal(SigningAsn.Sha256Oid, info.DigestAlgorithm.Value);
        Assert.Contains(info.SignedAttributes.Cast<CryptographicAttributeObject>(), a => a.Oid.Value == "1.2.840.113549.1.9.16.2.47");
        var timestamp = Assert.Single(info.UnsignedAttributes.Cast<CryptographicAttributeObject>());
        Assert.Equal(SigningAsn.TimestampOid, timestamp.Oid.Value);
        var token = new SignedCms();
        token.Decode(timestamp.Values[0].RawData);
        token.CheckSignature(verifySignatureOnly: true);
        Assert.True(Rfc3161TimestampTokenInfo.TryDecode(token.ContentInfo.Content, out var tst, out var read));
        Assert.Equal(token.ContentInfo.Content.Length, read);
        Assert.Equal(SigningAsn.Sha256Oid, tst.HashAlgorithmId.Value);
        Assert.Equal(SHA256.HashData(info.GetSignature()), tst.GetMessageHash().ToArray());

        content[original.Length / 2] ^= 1;
        Assert.Throws<CryptographicException>(() => Read().CheckSignature(verifySignatureOnly: true));
    }

    internal sealed class Eid(TestIdentity signer) : ICardTransport
    {
        private readonly CosmoXCardTests.ScriptedTransport _authentication = new(CosmoXCardTests.AuthenticationScript());
        private int _remaining = CosmoXCardTests.AuthenticationScript().Length;
        private readonly CosmoXCardTests.SimulatedSmCard _card = CreateCard(signer);

        private static CosmoXCardTests.SimulatedSmCard CreateCard(TestIdentity identity)
        {
            var (enc, mac, ssc) = CosmoXCardTests.SessionAfterAuthentication();
            return new(enc, mac, ssc) { EfContent = identity.Certificate, InternalAuthenticate = identity.Sign };
        }

        public string ReaderName => EidReader;
        public byte[] Atr => Hex.Decode(EidAtr);
        internal void ReplaceLeaf(byte[] certificate) => _card.ExtraFiles[CosmoXCard.CertificateFileId] = certificate;
        public int PinAttempts => _card.Commands.Count(c => c[1] == 0x20);
        public byte[] Transmit(byte[] command) =>
            _remaining-- > 0 ? _authentication.Transmit(command) : _card.Transmit(command);
        public void Dispose() { _authentication.Dispose(); _card.Dispose(); }
    }

    [Fact]
    public void Eid_signs_one_new_file_after_one_approval_without_touching_a_client()
    {
        using var identity = new TestIdentity(keyBits: 4096);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var original = MinimalPdf();
        var input = files.Write("input.pdf", original);
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var cards = new List<Eid>();
        var service = Service(identity, pki, () =>
        {
            var card = new Eid(identity);
            cards.Add(card);
            return card;
        }, _ => throw new InvalidOperationException("Unexpected installed client"));
        service.ExperimentalTokens = service.SafeNetClientEnabled = service.CryptoMateClientEnabled = true;
        var selected = Assert.Single(service.Certificates(EidReader));
        Assert.Null(selected.Family);
        Assert.Equal(Fingerprint(identity), selected.Sha256);
        var approvals = 0;
        service.SignFile(input, output, selected, live =>
        {
            approvals++;
            Assert.Equal(EidReader, live.Reader);
            Assert.Equal(selected.Sha256, live.Sha256);
            Assert.Equal(0, cards.Sum(c => c.PinAttempts));
            return new string('0', 4);
        });
        Assert.Equal(1, approvals);
        Assert.Equal(1, cards.Sum(c => c.PinAttempts));
        Assert.Equal(1, identity.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
        Assert.Equal(original, File.ReadAllBytes(input));
        VerifyPdf(original, File.ReadAllBytes(output), identity);
    }

    [Fact]
    public void Eid_replacement_does_not_receive_a_PIN()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        var live = identity;
        Eid? connected = null;
        var service = Service(identity, pki, () => connected = new Eid(live));
        var selected = Assert.Single(service.Certificates(EidReader));
        live = identity.Second!;
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() =>
            service.SignPdf(MinimalPdf(), selected, _ => throw new InvalidOperationException("Unexpected consent"))).Kind);
        Assert.Equal(0, connected!.PinAttempts);

        live = identity;
        var changed = Assert.Throws<CardException>(() => service.SignPdf(MinimalPdf(), selected, _ =>
        {
            connected.ReplaceLeaf(identity.Second!.Certificate);
            return new string('0', 4);
        }));
        Assert.Equal(CardErrorKind.CardChanged, changed.Kind);
        Assert.Equal(0, connected.PinAttempts + identity.Second!.SignCalls + identity.SignCalls + pki.TimestampRequests);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void EPass_renewal_uses_the_exact_selected_key_and_the_vector_PIN(bool tdea)
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var vector = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "epass2003.json")));
        var tokens = new List<SimulatedEPass2003>();
        var service = Service(identity, pki, () =>
        {
            var token = new SimulatedEPass2003(identity, tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128);
            tokens.Add(token);
            return token;
        });
        service.ExperimentalTokens = true;
        var choices = service.Certificates(SimulatedEPass2003.Name);
        Assert.Equal(2, choices.Count);
        var selected = Assert.Single(choices, c => c.Sha256 == Fingerprint(identity.Second!));
        Assert.Equal(TokenFamily.EPass2003, selected.Family);
        var pdf = MinimalPdf(existingAcro: true);
        var signed = service.SignPdf(pdf, selected, live =>
        {
            Assert.Equal(selected.Sha256, live.Sha256);
            Assert.False(tokens[^1].Exclusive);
            return vector.RootElement.GetProperty("syntheticPIN").GetString();
        });
        VerifyPdf(pdf, signed, identity.Second!);
        Assert.Equal((ushort)0xA040, tokens[^1].SelectedHandle);
        Assert.Equal(1, tokens.Sum(t => t.PinAttempts));
        Assert.Equal(0, identity.SignCalls + tokens.Sum(t => t.PowerCycles));
        Assert.Equal(1, identity.Second!.SignCalls);
        Assert.Equal(1, pki.TimestampRequests);
    }

    [Fact]
    public void IDPrime_rechecks_the_selected_role_and_signs_with_all_three_profiles()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        foreach (var profile in Enum.GetValues<IDPrimeProfile>())
        {
            SimulatedIDPrime? token = null;
            var service = Service(identity, pki, () => token = new SimulatedIDPrime(identity, profile) { UsesT0 = true });
            service.ExperimentalTokens = true;
            var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name), c => c.Sha256 == Fingerprint(identity.Second!));
            var dedicated = profile == IDPrimeProfile.Md940;
            Assert.Equal(dedicated, selected.UsesSignaturePin);
            Assert.Equal(0, token!.PinAttempts);
            var pdf = MinimalPdf();
            var signed = service.SignPdf(pdf, selected, live =>
            {
                Assert.Equal(selected.Sha256, live.Sha256);
                Assert.Equal(dedicated, live.UsesSignaturePin);
                Assert.False(token.Exclusive);
                return dedicated ? SimulatedIDPrime.SignaturePin : SimulatedIDPrime.UserPin;
            });
            VerifyPdf(pdf, signed, identity.Second!);
            Assert.Equal(1, token.PinAttempts);
            Assert.Equal((byte)(dedicated ? 0x83 : 0x11), token.PinReference);
            Assert.True(token.Case4Continuations > 0);
        }
        Assert.Equal(0, identity.SignCalls);
        Assert.Equal(3, identity.Second!.SignCalls);
        Assert.Equal(3, pki.TimestampRequests);
    }
}
