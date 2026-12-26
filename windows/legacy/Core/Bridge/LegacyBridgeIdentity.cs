using Org.BouncyCastle.Asn1;
using Org.BouncyCastle.Asn1.X509;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Pkcs;
using Org.BouncyCastle.Tls;
using Org.BouncyCastle.Tls.Crypto;
using Org.BouncyCastle.Tls.Crypto.Impl.BC;

namespace MoldSign.Core;

// The vendor PFX uses PBES2/AES. Read it directly into the TLS server, without
// importing keys into a Windows store or configuring an HTTP.sys binding.
internal sealed class LegacyBridgeIdentity
{
    internal const string Host = "localhost.cts.md";
    private readonly RsaPrivateCrtKeyParameters _key;
    private readonly byte[][] _chain;
    private readonly DateTime _validFrom, _expires;
    internal bool IsCurrent
    {
        get
        {
            var now = DateTime.UtcNow;
            return now >= _validFrom && now < _expires;
        }
    }

    internal LegacyBridgeIdentity(string path, string password)
    {
        using var source = File.OpenRead(path);
        if (source.Length is <= 0 or > 1024 * 1024) throw Invalid();
        var pfx = new Pkcs12StoreBuilder().Build();
        var characters = password.ToCharArray();
        try { pfx.Load(source, characters); }
        finally { Array.Clear(characters, 0, characters.Length); }
        var alias = pfx.Aliases.Single(pfx.IsKeyEntry);
        if (pfx.GetKey(alias).Key is not RsaPrivateCrtKeyParameters key) throw Invalid();
        var chain = pfx.GetCertificateChain(alias);
        if (chain is not { Length: > 0 and <= 10 }) throw Invalid();
        var leaf = chain[0].Certificate;
        leaf.CheckValidity(DateTime.UtcNow);
        if (leaf.GetPublicKey() is not RsaKeyParameters rsa || !key.Modulus.Equals(rsa.Modulus) ||
            !key.PublicExponent.Equals(rsa.Exponent) || rsa.Modulus.BitLength < 2048 ||
            leaf.GetSubjectAlternativeNameExtension()?.GetNames().Any(name =>
                name.TagNo == GeneralName.DnsName && name.Name is DerIA5String dns &&
                string.Equals(dns.GetString(), Host, StringComparison.OrdinalIgnoreCase)) != true)
            throw Invalid();
        _key = key;
        _validFrom = leaf.NotBefore.ToUniversalTime();
        _expires = leaf.NotAfter.ToUniversalTime();
        _chain = chain.Select(entry => entry.Certificate.GetEncoded()).ToArray();
    }

    private static InvalidDataException Invalid() => new("Invalid localhost.cts.md HTTPS identity.");

    internal Stream Accept(Stream network)
    {
        if (!IsCurrent) throw Invalid();
        var protocol = new TlsServerProtocol(network);
        protocol.Accept(new Server(this));
        return protocol.Stream;
    }

    private sealed class Server(LegacyBridgeIdentity identity) : DefaultTlsServer(new BcTlsCrypto())
    {
        protected override ProtocolVersion[] GetSupportedVersions() => ProtocolVersion.TLSv12.Only();
        protected override int[] GetSupportedCipherSuites() =>
            [CipherSuite.TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256, CipherSuite.TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384];

        protected override TlsCredentialedSigner GetRsaSignerCredentials()
        {
            var algorithm = SignatureAndHashAlgorithm.GetInstance(HashAlgorithm.sha256, SignatureAlgorithm.rsa);
            if (m_context.SecurityParameters.ClientSigAlgs?.Contains(algorithm) != true)
                throw new TlsFatalAlert(AlertDescription.handshake_failure);
            var crypto = (BcTlsCrypto)Crypto;
            var chain = new Org.BouncyCastle.Tls.Certificate(
                identity._chain.Select(der => crypto.CreateCertificate(der)).ToArray());
            return new BcDefaultTlsCredentialedSigner(new TlsCryptoParameters(m_context), crypto,
                identity._key, chain, algorithm);
        }
    }
}
