using System.Security.Cryptography;
using MoldSign.Core.Protection;

namespace MoldSign.Core;

public sealed partial class LegacySigningService
{
    /// <summary>PIN-free discovery of public encryption identities for this eID.</summary>
    public IReadOnlyList<CardEncryptionIdentity> EncryptionIdentities(LegacyCertificate selected,
        CertificateRecipientPolicy policy = CertificateRecipientPolicy.EncryptionCertificate) =>
        WithEncryptionCard(selected, card => CardFileProtection.Identities(card, policy));

    internal byte[] DecryptEnvelope(byte[] envelope, LegacyCertificate selected, CardEncryptionIdentity identity, string pin)
    {
        if (!CertificateFileProtection.IsRecipientEnvelope(envelope))
            throw new CryptographicException("Expected a recipient envelope.");
        // The shared driver matches the envelope, then re-reads the decipher key, PIN role
        // and exact SHA-256 certificate before issuing its only VERIFY and DECIPHER.
        return WithEncryptionCard(selected, card => CardFileProtection.Decrypt(card, envelope, identity, pin));
    }

    private T WithEncryptionCard<T>(LegacyCertificate selected, Func<CosmoXCard, T> operation)
    {
        ArgumentNullException.ThrowIfNull(selected);
        // A signing token or installed client must not be opened for eID file protection.
        if (selected.Family is not null || !selected.MatchesAtr(EidAtr)) throw Unsupported();
        return WithReader(selected.Reader, selected, (choices, card, token) =>
        {
            if (card is null || token is not null || choices.Count != 1 ||
                !choices[0].MatchesDer(selected.CopyDer())) throw Changed();
            return operation(card);
        });
    }
}
