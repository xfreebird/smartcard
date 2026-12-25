using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

/// <summary>
/// One ePass2003 selection and at most one login. The caller owns the transport. Windows can reset a card
/// after five idle seconds, so discovery and signing use separate transactions with a fresh identity check.
/// </summary>
internal sealed class EPass2003Card
{
    private static readonly byte[] s_atr = Hex.Decode("3B9F958131FE9F006646530540081871DF000000000053");
    private static readonly byte[] s_application = Hex.Decode("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF");
    private readonly ICardTransport _transport;
    private readonly IReadOnlyList<EPass2003Objects> _identities;
    private readonly byte[] _issuer;
    private readonly byte[] _root;
    private int _consumed;

    internal static bool Matches(byte[]? atr) => atr.AsSpan().SequenceEqual(s_atr);
    internal static bool IsValidPin(string pin) =>
        pin is { Length: >= 4 and <= 16 } && pin.All(c => c is >= ' ' and <= '~');

    internal IReadOnlyList<byte[]> Certificates => _identities.Select(identity => identity.Certificate).ToArray();

    internal byte[] Certificate => _identities.Count == 1 ? _identities[0].Certificate :
        throw new CardException(CardErrorKind.CardChanged, "Select an ePass2003 signing certificate.");

    internal EPass2003Card(ICardTransport transport, bool enabled)
        : this(transport, enabled, ChainCertificates.MdqSign, ChainCertificates.MdTrustCa) { }

    // The simulator supplies a complete synthetic chain. Every path checks the issuer and root.
    internal EPass2003Card(ICardTransport transport, bool enabled, byte[] issuer, byte[] root)
    {
        if (!enabled || !Matches(transport.Atr))
            throw new CardException(CardErrorKind.UnsupportedToken, "ePass2003 disabled or unsupported.");
        _transport = transport;
        _issuer = (byte[])issuer.Clone();
        _root = (byte[])root.Clone();
        IReadOnlyList<EPass2003Objects> objects;
        transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(transport);
            objects = ReadObjects(channel);
        }
        finally { transport.EndExclusive(); }
        _identities = objects.Where(identity => IsEligible(identity.Certificate)).ToArray();
        if (_identities.Count == 0) throw InvalidIdentity();
    }

    /// <summary>Offline chain and validity check against the pinned MDQSign path. No online revocation claim.</summary>
    private bool IsEligible(byte[] certificate)
    {
        try
        {
            using var root = SigningAsn.Certificate(_root);
            using var issuer = SigningAsn.Certificate(_issuer);
            using var leaf = SigningAsn.Certificate(certificate);
            using var chain = new X509Chain();
            chain.ChainPolicy.TrustMode = X509ChainTrustMode.CustomRootTrust;
            chain.ChainPolicy.CustomTrustStore.Add(root);
            chain.ChainPolicy.ExtraStore.Add(issuer);
            chain.ChainPolicy.DisableCertificateDownloads = true;
            chain.ChainPolicy.RevocationMode = X509RevocationMode.NoCheck;
            var now = DateTime.UtcNow;
            if (now < leaf.NotBefore.ToUniversalTime() || now > leaf.NotAfter.ToUniversalTime() ||
                leaf.Extensions.OfType<X509BasicConstraintsExtension>().Any(x => x.CertificateAuthority))
                return false;
            if (chain.Build(leaf) && chain.ChainElements.Count == 3 &&
                chain.ChainElements[1].Certificate.RawDataMemory.Span.SequenceEqual(_issuer) &&
                chain.ChainElements[2].Certificate.RawDataMemory.Span.SequenceEqual(_root)) return true;
            // A foreign credential can coexist with ours. A failed check for our own issuer is fatal.
            if (!leaf.IssuerName.RawData.AsSpan().SequenceEqual(issuer.SubjectName.RawData)) return false;
        }
        catch (CryptographicException) { /* Do not expose certificate details. */ }
        throw InvalidIdentity();
    }

    private static IReadOnlyList<EPass2003Objects> ReadObjects(EPass2003Channel channel)
    {
        var df = channel.Send(0xA4, 0, 0, [0x20, 3], le: 0);
        if (!df.AsSpan().SequenceEqual(s_application))
            throw new CardException(CardErrorKind.UnsupportedToken, "Unsupported ePass2003 application.");

        byte[] Read(ushort fid, int size)
        {
            if (size is < 1 or > 4096) throw Invalid();
            byte[] file = [(byte)(fid >> 8), (byte)fid];
            var fci = channel.Send(0xA4, 0, 0, file, le: 0);
            byte[] expected = [0x6F, 0x16, 0x80, 2, (byte)(size >> 8), (byte)size, 0x82, 2, 1, 0,
                0x83, 2, .. file, 0x86, 8, 0x90, 0x96, 0xFF, 0x96, 0xFF, 0xFF, 0xFF, 0xFF];
            if (!fci.AsSpan().SequenceEqual(expected)) throw Invalid();
            var result = new byte[size];
            for (var offset = 0; offset < size;)
            {
                var count = Math.Min(0x738, size - offset);
                var chunk = channel.Send(0xB0, (byte)(offset >> 8), (byte)offset, le: (ushort)count);
                if (chunk.Length != count) throw Invalid();
                chunk.CopyTo(result, offset);
                offset += count;
            }
            return result;
        }
        return EPass2003Objects.LoadAll(Read(0x6F01, 1500), Read);
    }

    internal static void ValidateDigestInfo(byte[] digestInfo)
    {
        if (PhoneSignerDigestPolicy.Algorithm(digestInfo) is null)
            throw new CardException(CardErrorKind.Format, "Expected a SHA-256 or SHA-1 DigestInfo.");
    }

    /// <summary>Keep raw RSA private to this driver. Assemble only EMSA-PKCS1-v1_5 signature blocks.</summary>
    internal static byte[] SignatureBlock(byte[] digestInfo)
    {
        ValidateDigestInfo(digestInfo);
        var block = new byte[256];
        block[1] = 1;
        block.AsSpan(2, 253 - digestInfo.Length).Fill(0xFF);
        digestInfo.CopyTo(block, block.Length - digestInfo.Length);
        return block;
    }

    internal byte[] Sign(byte[] digestInfo, string pin, byte[] expectedCertificate)
    {
        if (Interlocked.Exchange(ref _consumed, 1) != 0 || expectedCertificate is not { Length: > 0 and <= 4096 })
            throw Changed();
        var expected = (byte[])expectedCertificate.Clone();
        var selected = _identities.SingleOrDefault(identity => identity.Matches(expected)) ?? throw Changed();
        if (!IsValidPin(pin)) throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid ePass2003 PIN format.");
        var info = (byte[])digestInfo.Clone();
        var block = SignatureBlock(info);
        _transport.BeginExclusive(required: true);
        try
        {
            using var channel = new EPass2003Channel(_transport);
            // Re-read during this transaction. A matching leaf moved to a different key is a card change.
            var live = ReadObjects(channel).SingleOrDefault(selected.SameBinding) ?? throw Changed();
            if (!IsEligible(expected)) throw Changed();
            Authenticate(channel, pin);
            byte[] mse = [0x80, 1, 0x84, 0x81, 2, (byte)(live.PrivateHandle >> 8), (byte)live.PrivateHandle];
            if (channel.Send(0x22, 0x41, 0xB8, mse).Length != 0) throw Invalid();
            var signature = channel.Send(0x2A, 0x80, 0x86, block, le: 0);
            if (signature.Length != 256 || !PhoneSignerDigestPolicy.Verify(signature, info, expected))
                throw new CardException(CardErrorKind.UnexpectedResponse, "ePass2003 signature did not verify.");
            return signature;
        }
        finally { _transport.EndExclusive(unpower: true); }
    }

    private static void Authenticate(EPass2003Channel channel, string pin)
    {
        var challenge = channel.Send(0x84, 0, 0, le: 8);
        var answer = EPass2003Crypto.Answer(challenge, pin);
        try
        {
            if (channel.Send(0x82, 1, 0x81, answer).Length != 0) throw Invalid();
        }
        catch (CardException e) when (e.Kind == CardErrorKind.UnexpectedStatus &&
                                      e.StatusWord is 0x6983 or >= 0x63C0 and <= 0x63CF)
        {
            throw CardException.FromStatusWord(e.StatusWord.Value, "ePass2003");
        }
        catch (Exception)
        {
            throw new CardException(CardErrorKind.CardNotResponding,
                "ePass2003 PIN outcome unknown. Stop and check the token before another attempt.");
        }
        finally { CryptographicOperations.ZeroMemory(answer); }
    }

    private static CardException InvalidIdentity() =>
        new(CardErrorKind.UnexpectedResponse, "Expected a valid MDQSign ePass2003 certificate.");

    private static CardException Changed() =>
        new(CardErrorKind.CardChanged, "The selected ePass2003 changed or this signing session has ended.");

    private static CardException Invalid() =>
        new(CardErrorKind.UnexpectedResponse, "Unexpected ePass2003 response.");
}
