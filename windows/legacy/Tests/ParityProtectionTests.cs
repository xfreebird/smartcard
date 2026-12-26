using System.Security.Cryptography;
using MoldSign.Core.Protection;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    private static byte[] ProtectionVector(string name) =>
        File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "encryption", name));

    [Theory]
    [InlineData(128)]
    [InlineData(192)]
    [InlineData(256)]
    public void Password_envelopes_read_vendor_vectors_and_save_only_to_new_files(int bits)
    {
        using var files = new TestFiles();
        const string password = "Test-șț-🔐-2026"; // Synthetic vector, never a command-line argument.
        var plain = ProtectionVector("plain-17.bin");
        var vendor = files.Write("vendor.p7m", ProtectionVector($"vendor-{bits}-17.symmetric.p7m"));
        Assert.False(LegacyFileProtection.IsRecipientEnvelope(vendor));
        Assert.Equal(plain, LegacyFileProtection.Decrypt(vendor, password));
        var source = files.Write("source.bin", plain);
        var output = source + PasswordFileProtection.Suffix;
        var envelope = LegacyFileProtection.Encrypt(source, password, bits);
        ProtectedFileIO.SaveNew(output, envelope);
        Assert.ThrowsAny<IOException>(() => ProtectedFileIO.SaveNew(output, [1]));
        var restored = LegacyFileProtection.Decrypt(output, password);
        Assert.Equal(plain, restored);
        LegacyFileProtection.Clear(restored);
        Assert.Equal(new byte[plain.Length], restored);
        envelope[32] ^= 1;
        var damaged = files.Write("damaged.p7m", envelope);
        Assert.Throws<ArgumentException>(() => LegacyFileProtection.Decrypt(damaged, password));
    }

    [Theory]
    [InlineData("3_KeyTripleDES_CBC")]
    [InlineData("DES_CBC")]
    [InlineData("RC2_CBC")]
    public void Older_vendor_password_envelopes_are_readable(string algorithm)
    {
        using var files = new TestFiles();
        var path = files.Write("vendor.p7m", ProtectionVector($"vendor-legacy-{algorithm}-17.p7m"));
        Assert.False(LegacyFileProtection.IsRecipientEnvelope(path));
        Assert.Equal(ProtectionVector("plain-17.bin"), LegacyFileProtection.Decrypt(path, "Legacy-Test-2026"));
    }

    [Fact]
    public void Recipient_encryption_requires_the_selected_key_policy()
    {
        using var files = new TestFiles();
        const CertificateRecipientPolicy strict = CertificateRecipientPolicy.EncryptionCertificate;
        var signing = files.Write("signing.der", ProtectionVector("test-signing-only.der"));
        Assert.Throws<CryptographicException>(() => LegacyFileProtection.LoadRecipient(signing, strict));
        using var compatibility = LegacyFileProtection.LoadRecipient(signing, CertificateRecipientPolicy.CardPublicKey);
        var plain = ProtectionVector("plain-17.bin");
        var source = files.Write("source.bin", plain);
        Assert.Throws<CryptographicException>(() => LegacyFileProtection.Encrypt(source, compatibility, strict));
        var path = files.Write("recipient.der", ProtectionVector("test-recipient.der"));
        using var recipient = LegacyFileProtection.LoadRecipient(path, strict);
        var cms = LegacyFileProtection.Encrypt(source, recipient, strict);
        Assert.True(CertificateFileProtection.IsRecipientEnvelope(cms));
        using var rsa = RSA.Create();
        rsa.ImportPkcs8PrivateKey(ProtectionVector("test-private-key.pk8"), out _);
        Assert.Equal(plain, CertificateFileProtection.Decrypt(cms, recipient,
            wrapped => rsa.Decrypt(wrapped, RSAEncryptionPadding.Pkcs1)));
    }

    // Same synthetic PKCS#15 objects as CardFileProtectionTests. Run the full authenticated
    // reader path so every operation starts with fresh card selection and a signing leaf check.
    private sealed class ProtectionEid : ICardTransport
    {
        private readonly CosmoXCardTests.ScriptedTransport _authentication = new(CosmoXCardTests.AuthenticationScript());
        private int _remaining = CosmoXCardTests.AuthenticationScript().Length;
        internal readonly CosmoXCardTests.SimulatedSmCard Card;

        internal ProtectionEid(TestIdentity signer, RSA recipient)
        {
            var (enc, mac, ssc) = CosmoXCardTests.SessionAfterAuthentication();
            Card = new(enc, mac, ssc)
            {
                EfContent = signer.Certificate,
                Decipher = wrapped => recipient.Decrypt(wrapped, RSAEncryptionPadding.Pkcs1)
            };
            static byte[] T(byte tag, params byte[][] contents)
            {
                var body = contents.SelectMany(bytes => bytes).ToArray();
                return [tag, checked((byte)body.Length), ..body];
            }
            Card.ExtraFiles[0x7001] = T(0x30, T(0x30, []), T(0x30, T(4, [1])),
                T(0xa1, T(0x30, T(3, [0, 8]), T(10, [2]), T(2, [4]), T(2, [8]), T(0x80, [3]))));
            Card.ExtraFiles[0x7002] = T(0x30, T(0x30, T(12, "Encryption key"u8.ToArray()), T(4, [1])),
                T(0x30, T(4, [2]), T(3, [6, 0x40]), T(2, [2])), T(0xa1, T(0x30, T(0x30, T(4, [])), T(2, [8, 0]))));
            Card.ExtraFiles[0x7005] = T(0x30, T(0x30, []), T(0x30, T(4, [2])),
                T(0xa1, T(0x30, T(0x30, T(4, [0, 2])))));
            Card.ExtraFiles[2] = ProtectionVector("test-recipient.der");
        }

        public string ReaderName => EidReader;
        public byte[] Atr => Hex.Decode(EidAtr);
        public byte[] Transmit(byte[] command) =>
            _remaining-- > 0 ? _authentication.Transmit(command) : Card.Transmit(command);
        public void Dispose() { _authentication.Dispose(); Card.Dispose(); }
    }

    [Fact]
    public void Eid_decryption_checks_live_key_and_policy_before_one_PIN_and_one_decipher()
    {
        using var files = new TestFiles();
        var input = files.Write("vendor.p7m", ProtectionVector("vendor-certificate.asymmetric.p7m"));
        Assert.True(LegacyFileProtection.IsRecipientEnvelope(input));
        using var recipient = RSA.Create();
        recipient.ImportPkcs8PrivateKey(ProtectionVector("test-private-key.pk8"), out _);
        using var signer = new TestIdentity(withSecond: true);
        using var pki = new FakePki(signer);
        var cards = new List<ProtectionEid>();
        var live = signer;
        Action<ProtectionEid>? configure = null;
        var service = Service(signer, pki, () =>
        {
            var card = new ProtectionEid(live, recipient);
            cards.Add(card);
            configure?.Invoke(card);
            return card;
        });
        int Commands(int ins) => cards.Sum(card => card.Card.Commands.Count(c => c[1] == ins));
        var selected = Assert.Single(service.Certificates(EidReader));
        var identity = Assert.Single(service.EncryptionIdentities(selected));
        Assert.Equal(Convert.ToHexString(SHA256.HashData(ProtectionVector("test-recipient.der"))), identity.Fingerprint);
        using var cert = LegacyFileProtection.LoadRecipient(identity);
        Assert.Equal(identity.Certificate, cert.RawData);
        var pin = new string('0', 4);
        var connectionsBeforeValidation = cards.Count;
        Assert.Equal(CardErrorKind.InvalidPinFormat, Assert.Throws<CardException>(() =>
            LegacyFileProtection.Decrypt(input, service, selected, identity, pin[..3])).Kind);
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => LegacyFileProtection.Decrypt(
            input, service, selected, identity, pin, CertificateRecipientPolicy.CardPublicKey)).Kind);
        Assert.Equal(connectionsBeforeValidation, cards.Count);
        byte[] Open() => LegacyFileProtection.Decrypt(input, service, selected, identity, pin);
        live = signer.Second!;
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => Open()).Kind);
        live = signer;
        configure = card => card.Card.ExtraFiles[0x7002] = [0];
        Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => Open()).Kind);
        Assert.Equal(0, Commands(0x20) + Commands(0x2a));
        configure = card => card.Card.VerifyStatus = 0x63c2;
        Assert.Equal(CardErrorKind.WrongPin, Assert.Throws<CardException>(() => Open()).Kind);
        Assert.Equal(1, Commands(0x20));
        Assert.Equal(0, Commands(0x2a));
        configure = null;
        Assert.Equal(ProtectionVector("plain-1024.bin"), Open());
        Assert.Equal(2, Commands(0x20));
        Assert.Equal(1, Commands(0x2a));
        Assert.Equal(0, signer.SignCalls + signer.Second!.SignCalls + pki.TimestampRequests);
    }

    [Fact]
    public void Encryption_identity_lookup_refuses_USB_signers_before_reconnecting()
    {
        using var signer = new TestIdentity(withSecond: true);
        using var pki = new FakePki(signer);
        var connections = 0;
        var service = Service(signer, pki, () => { connections++; return new SimulatedIDPrime(signer); });
        service.ExperimentalTokens = true;
        var selected = service.Certificates(SimulatedIDPrime.Name).First();
        Assert.Equal(CardErrorKind.UnsupportedToken,
            Assert.Throws<CardException>(() => service.EncryptionIdentities(selected)).Kind);
        Assert.Equal(1, connections);
    }
}
