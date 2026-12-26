using Org.BouncyCastle.Pkix;
using Org.BouncyCastle.X509;
using Org.BouncyCastle.Security.Certificates;

namespace MoldSign.Core;

// CLR 4 lacks X509Chain.CustomRootTrust and DisableCertificateDownloads. Validate the
// supplied path against only the embedded trust anchor, without installing it, consulting
// the user's certificate stores or resolving AIA URLs supplied by a token.
internal static class PinnedPath
{
    internal static bool Validate(byte[] certificate, byte[] issuer, byte[] root)
    {
        try
        {
            var parser = new X509CertificateParser();
            var leaf = parser.ReadCertificate(certificate);
            var intermediate = parser.ReadCertificate(issuer);
            var anchor = parser.ReadCertificate(root);
            anchor.CheckValidity();
            if (!leaf.GetEncoded().AsSpan().SequenceEqual(certificate) ||
                !intermediate.GetEncoded().AsSpan().SequenceEqual(issuer) ||
                !anchor.GetEncoded().AsSpan().SequenceEqual(root)) return false;

            var path = new PkixCertPath(new[] { leaf, intermediate });
            var parameters = new PkixParameters(new HashSet<TrustAnchor> { new(anchor, null) })
            {
                IsRevocationEnabled = false
            };
            new PkixCertPathValidator().Validate(path, parameters);
            return true;
        }
        catch (Exception e) when (e is PkixCertPathValidatorException or CertificateException or IOException or ArgumentException)
        {
            return false;
        }
    }
}
