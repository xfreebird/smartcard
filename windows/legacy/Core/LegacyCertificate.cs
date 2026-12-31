using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;

namespace MoldSign.Core;

/// <summary>One immutable choice. The display name, list position and fingerprint prefix never route a PIN.</summary>
public sealed class LegacyCertificate
{
    private readonly byte[] _der;
    private readonly byte[] _atr;
    private Func<IUsbSigningToken?, bool> _sameDevice;
    private readonly Lazy<LegacyCardDetails> _details;

    internal LegacyCertificate(string reader, byte[] atr, byte[] der, IUsbSigningToken? token)
    {
        _atr = (byte[])atr.Clone();
        _der = (byte[])der.Clone();
        _details = new Lazy<LegacyCardDetails>(() => LegacyCardDetails.FromDer(_der));
        Reader = reader;
        Family = token?.Family;
        UsesSignaturePin = token is IDPrimeCard idPrime && idPrime.UsesSignaturePin(_der);
        _sameDevice = token switch
        {
            null => candidate => candidate is null,
            EPass2003Card ePass => ePass.Bind(_der),
            IDPrimeCard prime => prime.Bind(_der),
            InstalledClientToken client => client.Bind(),
            _ => throw new InvalidOperationException()
        };
        Sha256 = Hex.Encode(SHA256.HashData(_der));
        using var cert = SigningAsn.Certificate(_der);
        Holder = cert.GetNameInfo(X509NameType.SimpleName, false);
        Issuer = cert.GetNameInfo(X509NameType.SimpleName, true);
        NotBefore = cert.NotBefore;
        NotAfter = cert.NotAfter;
    }

    public string Reader { get; }
    public TokenFamily? Family { get; private set; }
    public bool UsesSignaturePin { get; private set; }
    public bool UsesMpassSacPin { get; private set; }
    public bool UsesProviderPin => UsesMpassSacPin || Family is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64;
    public string Sha256 { get; }
    public string Holder { get; }
    public string? Organization => Details.Organization;
    public string? OrganizationName => Details.OrganizationName;
    public string SigningHolder => string.Join(" · ", new[] { Holder, OrganizationName }.Where(x => !string.IsNullOrEmpty(x)));
    public string Issuer { get; }
    public DateTime NotBefore { get; }
    public DateTime NotAfter { get; }
    public LegacyCardDetails Details => _details.Value;

    internal bool SameDevice(IUsbSigningToken? token) => _sameDevice(token);
    internal bool MatchesAtr(byte[]? atr) => _atr.AsSpan().SequenceEqual(atr);
    internal bool MatchesDer(byte[] der) => _der.AsSpan().SequenceEqual(der);
    internal byte[] CopyDer() => (byte[])_der.Clone();
    /// <summary>A USB token in a paired phone, for its picture only. The phone signs, never a reader here.</summary>
    public static LegacyCertificate OnPhone(byte[] der, TokenFamily family) => Saved(der, family, false);
    /// <summary>The certificate of a saved PIN, without a device: it names an account and never signs.</summary>
    internal static LegacyCertificate Saved(byte[] der, TokenFamily? family, bool signaturePin) => new("", [], der, null)
    {
        Family = family, UsesSignaturePin = signaturePin, _sameDevice = _ => false
    };

    internal LegacyCertificate ForMpassCredential()
    {
        if (Family != TokenFamily.IdPrime || UsesSignaturePin || TokenRecognizer.IDPrimeProfileFor(_atr) != IDPrimeProfile.Md940)
            throw new CardException(CardErrorKind.UnsupportedToken, "Select an md940 user-key certificate.");
        var copy = (LegacyCertificate)MemberwiseClone();
        copy.UsesMpassSacPin = true;
        return copy;
    }

    public bool IsValidPin(string pin) => Family switch
    {
        null => pin is { Length: >= 4 and <= 8 } && pin.All(c => c is >= '0' and <= '9'),
        TokenFamily.EPass2003 => TokenRecognizer.IsValidEPass2003Pin(pin),
        TokenFamily.IdPrime => TokenRecognizer.IsValidIDPrimePin(pin),
        TokenFamily.SafeNetJava => TokenRecognizer.IsValidSafeNetClientPin(pin),
        TokenFamily.CryptoMate64 => TokenRecognizer.IsValidCryptoMatePin(pin),
        _ => false
    };
}
