#if !LEGACY
using System.Net.Sockets;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;

namespace MoldSign.Core;

public static partial class RomanianHub
{
    public const string LoginPage = "https://hub.mai.gov.ro/site/login";
    public const string Host = "cei-auth-hub.mai.gov.ro";
    public static bool OffersLogin(string? address) => address is LoginPage or "https://hub.mai.gov.ro/site/about-cei"
        or "https://cei-auth-hub.mai.gov.ro/index.php/site/about-cei";
    public static bool AcceptsPin(string pin) => pin.Length is >= 4 and <= 12 && pin.All(char.IsAsciiDigit);

    public static bool IsDestination(string address) =>
        address.Length is > 0 and <= 32768 && address.All(c => c is >= '!' and <= '~' and not '\\') &&
        (address.StartsWith("https://hub.mai.gov.ro/", StringComparison.Ordinal) ||
         address.StartsWith("https://hub.mai.gov.ro:443/", StringComparison.Ordinal)) &&
        Uri.TryCreate(address, UriKind.Absolute, out var url) && url.AbsoluteUri == address;

    internal static Uri Redirect(ReadOnlySpan<byte> response)
    {
        if (response.Length > 32768 || !response.EndsWith("\r\n\r\n"u8) || response.ContainsAnyExceptInRange((byte)0, (byte)127))
            throw new InvalidDataException();
        var lines = Encoding.ASCII.GetString(response[..^4]).Split("\r\n");
        if (lines[0].Split(' ', StringSplitOptions.RemoveEmptyEntries) is not ["HTTP/1.1", "302" or "303", ..] ||
            lines.Skip(1).Any(line => line.Length == 0 || char.IsWhiteSpace(line[0]) || line.Contains('\n') || line.Contains('\r')))
            throw new InvalidDataException();
        var targets = lines.Skip(1).Where(line => line.StartsWith("Location:", StringComparison.OrdinalIgnoreCase)).ToArray();
        if (targets.Length != 1 || !IsDestination(targets[0][9..].Trim(' ', '\t'))) throw new InvalidDataException();
        return new Uri(targets[0][9..].Trim(' ', '\t'));
    }

    internal static void ValidateClient(byte[] der)
    {
        using var client = X509CertificateLoader.LoadCertificate(der);
        using var issuer = X509CertificateLoader.LoadCertificate(RomanianTrust.Subordinate);
        using var root = X509CertificateLoader.LoadCertificate(RomanianTrust.Root);
        using var chain = new X509Chain();
        var policy = chain.ChainPolicy;
        policy.TrustMode = X509ChainTrustMode.CustomRootTrust;
        policy.CustomTrustStore.Add(root);
        policy.ExtraStore.Add(issuer);
        policy.DisableCertificateDownloads = true;
        policy.RevocationMode = X509RevocationMode.NoCheck;
        policy.ApplicationPolicy.Add(new Oid("1.3.6.1.5.5.7.3.2"));
        if (!RomanianTrust.IsTrusted(der) || !chain.Build(client) ||
            !client.Extensions.OfType<X509EnhancedKeyUsageExtension>().Any(ext =>
                ext.EnhancedKeyUsages.Cast<Oid>().Any(oid => oid.Value == "1.3.6.1.5.5.7.3.2")))
            throw new CryptographicException();
    }

    private sealed class ExchangeState(Func<byte[], byte[]> sign)
    {
        internal readonly List<X509Certificate2> Chain = [];
        internal Exception? Failure;
        internal byte[] Sign(byte[] digest) => sign(digest);
        internal void Clear()
        {
            foreach (var cert in Chain) cert.Dispose();
            Chain.Clear();
        }
    }

    [LibraryImport("eSemnBun.Hub.dll", EntryPoint = "esb_hub_login")]
    [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory)]
    private static unsafe partial nuint Login(byte* leaf, nuint size, byte* issuer, nuint issuerSize, nint context,
        delegate* unmanaged[Cdecl]<nint, byte*, nuint, int, int> trust,
        delegate* unmanaged[Cdecl]<nint, byte*, nuint, byte*, nuint> sign, byte* headers, nuint capacity, int fd,
        byte* anchor, nuint anchorSize);

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static unsafe int Trust(nint context, byte* bytes, nuint size, int last)
    {
        var state = (ExchangeState)GCHandle.FromIntPtr(context).Target!;
        try
        {
            if (last == 0)
            {
                state.Chain.Add(X509CertificateLoader.LoadCertificate(new ReadOnlySpan<byte>(bytes, checked((int)size))));
                return 1;
            }
            using var chain = new X509Chain();
            chain.ChainPolicy.ApplicationPolicy.Add(new Oid("1.3.6.1.5.5.7.3.1"));
            chain.ChainPolicy.UrlRetrievalTimeout = TimeSpan.FromSeconds(5);
            foreach (var cert in state.Chain.Skip(1)) chain.ChainPolicy.ExtraStore.Add(cert);
            return state.Chain[0].MatchesHostname(Host, allowCommonName: false) && chain.Build(state.Chain[0]) ? 1 : 0;
        }
        catch { return 0; }
        finally { if (last != 0) state.Clear(); }
    }

    [UnmanagedCallersOnly(CallConvs = [typeof(CallConvCdecl)])]
    private static unsafe nuint Sign(nint context, byte* bytes, nuint size, byte* output)
    {
        var state = (ExchangeState)GCHandle.FromIntPtr(context).Target!;
        try
        {
            if (size != 48) return 0;
            var signature = state.Sign(new ReadOnlySpan<byte>(bytes, 48).ToArray());
            signature.CopyTo(new Span<byte>(output, 104));
            return (nuint)signature.Length;
        }
        catch (Exception error) { state.Failure = error; return 0; }
    }

    internal static unsafe Uri Exchange(byte[] leaf, Func<byte[], byte[]> sign, CancellationToken cancellation)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        deadline.CancelAfter(TimeSpan.FromSeconds(45));
        using var socket = new Socket(SocketType.Stream, ProtocolType.Tcp) { SendTimeout = 15000, ReceiveTimeout = 15000 };
        socket.ConnectAsync(Host, 443, deadline.Token).AsTask().GetAwaiter().GetResult();
        using var abort = deadline.Token.Register(() => { try { socket.Shutdown(SocketShutdown.Both); } catch (SocketException) { } });
        var state = new ExchangeState(digest => { deadline.Token.ThrowIfCancellationRequested(); return sign(digest); });
        var handle = GCHandle.Alloc(state);
        try
        {
            var issuer = RomanianTrust.Subordinate;
            var headers = new byte[32768];
            fixed (byte* client = leaf, sub = issuer, output = headers)
            {
                var count = Login(client, (nuint)leaf.Length, sub, (nuint)issuer.Length, GCHandle.ToIntPtr(handle),
                    &Trust, &Sign, output, (nuint)headers.Length, socket.Handle.ToInt32(), null, 0);
                if (state.Failure != null) throw state.Failure;
                deadline.Token.ThrowIfCancellationRequested();
                return Redirect(headers.AsSpan(0, checked((int)count)));
            }
        }
        finally { state.Clear(); handle.Free(); }
    }
}

public sealed partial class SigningService
{
    private T WithHubReader<T>(string reader, Func<RomanianCEICard, T> body)
    {
        lock (s_cardLock)
        {
            using var transport = _connect(reader);
            if (!transport.IsLocalReader || reader.Length == 0 || transport.ReaderName != reader ||
                RomanianCEIProfile.IsMoldovan(transport.Atr)) throw new CardException(CardErrorKind.CardChanged, "CEI required");
            return body(new RomanianCEICard(transport));
        }
    }

    public CertificateSummary ReadHubIdentity(string reader) => WithHubReader(reader, card =>
    {
        var identity = card.ReadCertificate(authentication: true);
        RomanianHub.ValidateClient(identity.Der);
        return identity;
    });

    public Uri LoginToHub(string reader, CertificateSummary approved, string pin, CancellationToken cancellation)
    {
        if (!RomanianHub.AcceptsPin(pin)) throw new ArgumentException(nameof(pin));
        RomanianHub.ValidateClient(approved.Der);
        cancellation.ThrowIfCancellationRequested();
        return RomanianHub.Exchange(approved.Der, digest => WithHubReader(reader,
            card => card.AuthenticateHub(digest, approved, pin, cancellation)), cancellation);
    }
}
#endif
