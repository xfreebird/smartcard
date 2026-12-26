using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

public sealed partial class LegacySigningService
{
    /// <summary>
    /// Optional desktop PIN store. CLI and phone signing leave this unset. A CLI PIN change attaches one that
    /// can only revoke.
    /// </summary>
    public LegacyPinVault? PinVault { get; set; }

    private byte[] ConfirmPinSignature(LegacyCertificate certificate, string pin, byte[] digestInfo, byte[] signature)
    {
        var vault = PinVault;
        if (vault == null || !LegacyPinVault.IsEligible(certificate)) return signature;
        var algorithm = PhoneSignerDigestPolicy.Algorithm(digestInfo)
            ?? throw new CardException(CardErrorKind.Format, "Invalid signing digest.");
        var length = algorithm == HashAlgorithmName.SHA256 ? 32 : 20;
        using var leaf = SigningAsn.Certificate(certificate.CopyDer());
        using var rsa = leaf.GetRSAPublicKey();
        var hash = digestInfo.Skip(digestInfo.Length - length).ToArray();
        if (rsa == null || !rsa.VerifyHash(hash, signature, algorithm, RSASignaturePadding.Pkcs1))
            throw new CardException(CardErrorKind.UnexpectedResponse, "The card signature did not match the selected certificate.");
        vault.Confirm(certificate, pin);
        return signature;
    }
}
