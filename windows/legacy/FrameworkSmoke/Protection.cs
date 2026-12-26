using System.Security.Cryptography;
using MoldSign.Core.Protection;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Security;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static void CheckProtection()
    {
        var directory = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N")));
        try
        {
            var source = Path.Combine(directory.FullName, "fixture.bin");
            var plain = Enumerable.Range(0, 257).Select(i => (byte)i).ToArray();
            ProtectedFileIO.SaveNew(source, plain);
            try
            {
                ProtectedFileIO.SaveNew(source, [1, 2, 3]);
                Require(false, "exclusive output creation");
            }
            catch (IOException) { }
            Require(ProtectedFileIO.Read(source).SequenceEqual(plain), "preserved original");

            var password = "Șț🔐-" + Guid.NewGuid().ToString("N");
            foreach (var bits in new[] { 128, 256 })
            {
                var target = Path.Combine(directory.FullName, bits + PasswordFileProtection.Suffix);
                var envelope = LegacyFileProtection.Encrypt(source, password, bits);
                ProtectedFileIO.SaveNew(target, envelope);
                Require(!LegacyFileProtection.IsRecipientEnvelope(target), "password envelope");
                var restored = LegacyFileProtection.Decrypt(target, password);
                Require(restored.SequenceEqual(plain), "AES round trip");
                LegacyFileProtection.Clear(restored);
                Require(restored.All(b => b == 0), "plaintext cleanup");

                // CBC can yield valid padding even for a wrong password. Only an exact byte match counts.
                try
                {
                    var wrong = LegacyFileProtection.Decrypt(target, password + "x");
                    try { Require(!wrong.SequenceEqual(plain), "wrong password"); }
                    finally { LegacyFileProtection.Clear(wrong); }
                }
                catch (CryptographicException) { }

                // Damage the fixed algorithm marker. This must fail independently of CBC padding.
                envelope[32] ^= 1;
                try
                {
                    PasswordFileProtection.Decrypt(envelope, password);
                    Require(false, "damaged password header");
                }
                catch (ArgumentException) { }
            }

            // The signer fixture is signing-only. Require explicit public-key compatibility at both ends.
            var fixture = Issue(11, "Recipient", false);
            var path = Path.Combine(directory.FullName, "recipient.cer");
            ProtectedFileIO.SaveNew(path, fixture.Cert.GetEncoded());
            try
            {
                using var unexpected = LegacyFileProtection.LoadRecipient(path, CertificateRecipientPolicy.EncryptionCertificate);
                Require(false, "recipient key usage");
            }
            catch (CryptographicException) { }
            const CertificateRecipientPolicy policy = CertificateRecipientPolicy.CardPublicKey;
            using var recipient = LegacyFileProtection.LoadRecipient(path, policy);
            using var rsa = RSA.Create();
            rsa.ImportParameters(DotNetUtilities.ToRSAParameters((RsaPrivateCrtKeyParameters)fixture.Key.Private));
            var cms = LegacyFileProtection.Encrypt(source, recipient, policy);
            Require(CertificateFileProtection.IsRecipientEnvelope(cms), "CMS envelope");
            var opened = CertificateFileProtection.Decrypt(cms, recipient,
                wrapped => rsa.Decrypt(wrapped, RSAEncryptionPadding.Pkcs1), policy);
            try { Require(opened.SequenceEqual(plain), "RSA recipient round trip"); }
            finally { LegacyFileProtection.Clear(opened); }
        }
        finally { directory.Delete(recursive: true); }
    }
}
