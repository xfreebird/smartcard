using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core.Protection;

/// <summary>
/// Operations on one local input. The caller offers a separate save step and clears the result afterward.
/// Compatible CBC envelopes do not authenticate plaintext, even when decryption succeeds.
/// </summary>
public static class LegacyFileProtection
{
    public static byte[] Encrypt(string input, string password, int keyBits = 256) =>
        Read(input, bytes => PasswordFileProtection.Encrypt(bytes, password, keyBits));

    public static byte[] Decrypt(string input, string password) =>
        Read(input, bytes => PasswordFileProtection.Decrypt(bytes, password));

    public static bool IsRecipientEnvelope(string input) =>
        Read(input, bytes => CertificateFileProtection.IsRecipientEnvelope(bytes));

    public static X509Certificate2 LoadRecipient(string path, CertificateRecipientPolicy policy) =>
        Read(path, bytes => Recipient(bytes, policy));

    public static X509Certificate2 LoadRecipient(CardEncryptionIdentity identity) =>
        Recipient(identity.Certificate, identity.RecipientPolicy);

    private static X509Certificate2 Recipient(byte[] der, CertificateRecipientPolicy policy)
    {
        if (der.Length is 0 or > 65536) throw new CryptographicException("Unsupported recipient certificate.");
        var certificate = SigningAsn.Certificate(der);
        try
        {
            CertificateFileProtection.ValidateRecipient(certificate, policy);
            return certificate;
        }
        catch
        {
            certificate.Dispose();
            throw;
        }
    }

    public static byte[] Encrypt(string input, X509Certificate2 recipient, CertificateRecipientPolicy policy) =>
        Read(input, bytes => CertificateFileProtection.Encrypt(bytes, recipient, policy));

    public static bool IsValidPin(CardEncryptionIdentity identity, string pin) =>
        pin.Length >= identity.Key.Minimum && pin.Length <= identity.Key.Maximum && pin.All(c => c is >= '0' and <= '9');

    /// <summary>Use only a PIN explicitly supplied for this decryption and recipient.</summary>
    public static byte[] Decrypt(string input, LegacySigningService service, LegacyCertificate selected,
        CardEncryptionIdentity identity, string pin,
        CertificateRecipientPolicy policy = CertificateRecipientPolicy.EncryptionCertificate)
    {
        if (identity.RecipientPolicy != policy)
            throw new CardException(CardErrorKind.CardChanged, "Select the recipient again.");
        if (!IsValidPin(identity, pin))
            throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid PIN length or encoding.");
        return Read(input, bytes => service.DecryptEnvelope(bytes, selected, identity, pin));
    }

    private static T Read<T>(string input, Func<byte[], T> operation)
    {
        var bytes = ProtectedFileIO.Read(input);
        try { return operation(bytes); }
        finally { Clear(bytes); }
    }

    public static void Clear(byte[]? bytes)
    {
        if (bytes is not null) CryptographicOperations.ZeroMemory(bytes);
    }
}
