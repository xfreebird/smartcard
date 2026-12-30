namespace MoldSign.Core;

/// <summary>
/// USB signing tokens recognized by ATR (Phase TOK, experimental). Port of the Swift
/// <c>TokenRecognition.swift</c>; the table mirrors <c>spec/tokens/token-families.json</c>, whose ATRs come from the
/// token modules of MoldSign Desktop Suite 2.4.12. The family mask alone never authorizes an operation.
/// The signing drivers separately check supported product profiles and the card's public files.
/// </summary>
public enum TokenFamily
{
    EPass2003,
    SafeNetJava,
    IdPrime,
    CryptoMate64,
}

public static class TokenFamilies
{
    /// <summary>The family with this identifier, or null when this version does not know it.</summary>
    public static TokenFamily? FromId(string? id)
    {
        foreach (var family in new[] { TokenFamily.EPass2003, TokenFamily.SafeNetJava, TokenFamily.IdPrime, TokenFamily.CryptoMate64 })
            if (family.Id() == id) return family;
        return null;
    }

    /// <summary>Identifier used by the spec file.</summary>
    public static string Id(this TokenFamily family) => family switch
    {
        TokenFamily.EPass2003 => "epass2003",
        TokenFamily.SafeNetJava => "safenet-etoken-java",
        TokenFamily.IdPrime => "idprime",
        TokenFamily.CryptoMate64 => "cryptomate64",
        _ => throw new ArgumentOutOfRangeException(nameof(family)),
    };

    /// <summary>Product name for the UI (not translated).</summary>
    public static string DisplayName(this TokenFamily family) => family switch
    {
        TokenFamily.EPass2003 => "Feitian ePass2003",
        TokenFamily.SafeNetJava => "SafeNet eToken",
        TokenFamily.IdPrime => "SafeNet IDPrime",
        TokenFamily.CryptoMate64 => "ACS CryptoMate64",
        _ => throw new ArgumentOutOfRangeException(nameof(family)),
    };
}

/// <summary>A candidate of the same length matches when <c>(candidate &amp; mask) == (atr &amp; mask)</c> byte by byte.</summary>
public sealed class AtrPattern(string atrHex, string maskHex)
{
    private readonly byte[] _atr = Hex.Decode(atrHex);
    private readonly byte[] _mask = Hex.Decode(maskHex);

    public ReadOnlySpan<byte> Atr => _atr;
    public ReadOnlySpan<byte> Mask => _mask;

    public bool Matches(ReadOnlySpan<byte> candidate)
    {
        if (candidate.Length != _atr.Length || _mask.Length != _atr.Length) return false;
        for (var i = 0; i < candidate.Length; i++)
        {
            if ((candidate[i] & _mask[i]) != (_atr[i] & _mask[i])) return false;
        }
        return true;
    }
}

public static class TokenRecognizer
{
    /// <summary>Validate before enabling the token consent dialog's Sign button. No PIN is retained.</summary>
    public static bool IsValidEPass2003Pin(string pin) => EPass2003Card.IsValidPin(pin);
    public static bool IsValidIDPrimePin(string pin) =>
        pin is { Length: >= 4 and <= 16 } && pin.All(char.IsAsciiDigit);
    public static bool IsValidSafeNetClientPin(string pin) => IsValidClientPin(pin);
    public static bool IsValidCryptoMatePin(string pin) => IsValidClientPin(pin);
    private static bool IsValidClientPin(string pin) =>
        pin is { Length: >= 4 and <= 64 } && pin.All(c => c is >= ' ' and <= '~');

    public static bool SupportsSigning(byte[]? atr) => EPass2003Card.Matches(atr) || IDPrimeCard.Matches(atr);

    public static void ValidateSigningDigestInfo(byte[] digestInfo, bool sha256Only) =>
        UsbTokenTrust.ValidateDigestInfo(digestInfo, sha256Only);

    private static readonly (IDPrimeProfile Profile, AtrPattern Pattern)[] s_idPrimeProfiles =
    [
        (IDPrimeProfile.Md930, new AtrPattern("3B7F00000080318065B0846160FB120FFD829000",
                                             "FFFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (IDPrimeProfile.Md930, new AtrPattern("3B7F00000080318065B0846160FB120FFE829000",
                                             "FFFF00FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (IDPrimeProfile.Md930Plus, new AtrPattern("3BFF0000008131004380318065B08400000012017882900000",
                                             "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
        (IDPrimeProfile.Md940, new AtrPattern("3B7F00000080318065B085000000120FFE829000",
                                             "FFFF00FFFFFFFFFFFFFFFF000000FFFFFFFFFFFF")),
        (IDPrimeProfile.Md940, new AtrPattern("3BFF0000008131004380318065B085000000120FFE82900000",
                                             "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
        (IDPrimeProfile.Md940, new AtrPattern("3BFF0000008131004380318065B08500000012017882900000",
                                             "FFFF00FFFFFFFF00FFFFFFFFFFFFFF000000FFFFFFFFFFFF00")),
    ];

    internal static IDPrimeProfile? IDPrimeProfileFor(byte[]? atr)
    {
        if (atr is null) return null;
        foreach (var (profile, pattern) in s_idPrimeProfiles)
        {
            if (!pattern.Matches(atr)) continue;
            // The 840 overlaps both 940 layouts. It has a different key map.
            if (profile == IDPrimeProfile.Md940 && atr.AsSpan(atr.Length == 20 ? 11 : 15, 3) is [3, 0, 0xEF])
                return null;
            return profile;
        }
        return null;
    }

    private const string Exact14 = "FFFFFFFFFFFFFFFFFFFFFFFFFFFF";

    /// <summary>Keep in sync with the spec file (TokenRecognitionTests compares them).</summary>
    public static IReadOnlyList<(TokenFamily Family, AtrPattern Pattern)> Patterns { get; } =
    [
        (TokenFamily.EPass2003, new AtrPattern("3B9F958131FE9F006646530500000071DF000000000000",
                                               "FFFFFFFFFFFFFFFFFFFFFFFF000000FFFFFFFFFFFFFF00")),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD518008131FE7D8073C82110F4", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD5180081313A7D8073C8211030", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD518008131FE7D68BF81AA4547", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD5180081313A7D68BF81AA4583", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD518008131FE7DDE2D8E7400F7", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD5180081313A7DDE2D8E740033", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD518008131FE7D9DAB4639D661", Exact14)),
        (TokenFamily.SafeNetJava, new AtrPattern("3BD5180081313A7D9DAB4639D6A5", Exact14)),
        (TokenFamily.IdPrime, new AtrPattern("3BFF9600008131FE4380318065B00000000012917882900069",
                                             "FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFF")),
        (TokenFamily.IdPrime, new AtrPattern("3BFF0000008131004380318065B00000000012021082900000",
                                             "FFFF00FFFFFFFF00FFFFFFFFFFFF00000000FFFFFFFFFFFF00")),
        .. s_idPrimeProfiles.Select(p => (TokenFamily.IdPrime, p.Pattern)),
        (TokenFamily.CryptoMate64, new AtrPattern("3BBE9600004105200000000000000000009000",
                                                 "FFFF00FFFFFFFFFFFF000000000000FFFFFFFF")),
    ];

    // IDPrime and CryptoMate ATRs can include device identifiers. Keep ePass COS unchanged.
    internal static byte[] DiagnosticAtr(byte[] atr)
    {
        foreach (var (family, pattern) in Patterns)
        {
            if (family is not (TokenFamily.IdPrime or TokenFamily.CryptoMate64) || !pattern.Matches(atr)) continue;
            var masked = (byte[])atr.Clone();
            for (var i = 0; i < masked.Length; i++) masked[i] &= pattern.Mask[i];
            return masked;
        }
        return atr;
    }

    /// <summary>The token family for this ATR, or null (an eID card, another card, or no ATR).</summary>
    public static TokenFamily? Family(byte[]? atr)
    {
        if (atr is null || atr.Length == 0) return null;
        foreach (var (family, pattern) in Patterns)
        {
            if (pattern.Matches(atr)) return family;
        }
        return null;
    }
}
