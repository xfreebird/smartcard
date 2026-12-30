using System.Text;

namespace MoldSign.Desktop;

/// <summary>How a person reads a certificate's SHA-256: every digit, upper case, in groups of eight.</summary>
public static class CertificateFingerprint
{
    private const int Group = 8;

    public static string Full(string sha256)
    {
        if (sha256 is null) throw new ArgumentNullException(nameof(sha256));
        var text = new StringBuilder(sha256.Length + sha256.Length / Group);
        for (var i = 0; i < sha256.Length; i++)
        {
            if (i > 0 && i % Group == 0) text.Append(' ');
            text.Append(char.ToUpperInvariant(sha256[i]));
        }
        return text.ToString();
    }

    /// <summary>The same with its name in front.</summary>
    public static string Labelled(string sha256) => "SHA-256 " + Full(sha256);

    /// <summary>Two equal lines, for a button that shows the chosen certificate.</summary>
    public static string TwoLines(string sha256)
    {
        var full = Full(sha256);
        var middle = full.Length / 2;
        return middle > 0 && full[middle] == ' ' ? full.Substring(0, middle) + "\n" + full.Substring(middle + 1) : full;
    }

    /// <summary>Only for a menu line that would be cut otherwise.</summary>
    public static string Short(string sha256) => "SHA-256 " + sha256.Substring(0, Math.Min(16, sha256.Length)).ToUpperInvariant();
}
