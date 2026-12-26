#if NETFRAMEWORK
using MoldSign.Core;
#endif
using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace MoldSign.Desktop.Mcp;

/// <summary>A local program allowed to call the app. The bearer token is returned once by <see cref="Issue"/>;
/// this record, which the app saves, has only its SHA-256.</summary>
public sealed class AppMcpClient
{
    public const int MaxNameLength = 50;
    private readonly byte[] _tokenHash;

    public Guid Id { get; }
    public string Name { get; }

    private AppMcpClient(Guid id, string name, byte[] tokenHash)
    {
        Name = ValidatedName(name) ?? throw new FormatException("Invalid client name");
        if (tokenHash.Length != SHA256.HashSizeInBytes) throw new FormatException("Invalid token hash");
        Id = id;
        _tokenHash = tokenHash;
    }

    /// <summary>The name without spaces at its ends, or null when it is empty, too long or could be displayed as another one.</summary>
    public static string? ValidatedName(string raw)
    {
        ArgumentNullException.ThrowIfNull(raw);
        if (AppMcpText.HasForbiddenScalar(raw)) return null;
        var name = raw.Trim();
        return new StringInfo(name).LengthInTextElements is >= 1 and <= MaxNameLength &&
               name.EnumerateRunes().Any(rune => !Rune.IsWhiteSpace(rune) && !AppMcpText.IsIgnorable(rune)) ? name : null;
    }

    public static (AppMcpClient Client, string Token) Issue(string name)
    {
        var token = Convert.ToHexStringLower(RandomNumberGenerator.GetBytes(32));
        return (new AppMcpClient(Guid.NewGuid(), name, SHA256.HashData(Encoding.ASCII.GetBytes(token))), token);
    }

    internal static bool IsToken(string token) => token.Length == 64 && token.All(char.IsAsciiHexDigitLower);

    public bool Accepts(string token)
    {
        ArgumentNullException.ThrowIfNull(token);
        return IsToken(token) && CryptographicOperations.FixedTimeEquals(SHA256.HashData(Encoding.ASCII.GetBytes(token)), _tokenHash);
    }

    internal JsonObject ToJson() => new()
    {
        ["id"] = Id.ToString("D"), ["name"] = Name, ["tokenHash"] = Convert.ToBase64String(_tokenHash),
    };

    /// <summary>Throws <see cref="FormatException"/> or <see cref="InvalidOperationException"/> for a record this app did not write.</summary>
    internal static AppMcpClient FromJson(JsonElement saved)
    {
        if (saved.ValueKind != JsonValueKind.Object || !saved.TryGetProperty("id", out var id) ||
            !saved.TryGetProperty("name", out var name) || !saved.TryGetProperty("tokenHash", out var hash))
            throw new FormatException("Incomplete client");
        return new AppMcpClient(Guid.ParseExact(id.GetString() ?? "", "D"), name.GetString() ?? "",
                                Convert.FromBase64String(hash.GetString() ?? ""));
    }
}

internal static class AppMcpText
{
    /// <summary>Controls, line breaks, text-direction marks and other invisible format characters, and half characters.</summary>
    internal static bool HasForbiddenScalar(string text)
    {
        for (var index = 0; index < text.Length;)
        {
            if (!Rune.TryGetRuneAt(text, index, out var rune)) return true;
            if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator) return true;
            index += rune.Utf16SequenceLength;
        }
        return false;
    }

    // Unicode Default_Ignorable_Code_Point, without the format characters refused above.
    internal static bool IsIgnorable(Rune rune) => rune.Value is 0x034F or 0x115F or 0x1160 or 0x17B4 or 0x17B5 or
        (>= 0x180B and <= 0x180F) or (>= 0x2060 and <= 0x206F) or 0x3164 or (>= 0xFE00 and <= 0xFE0F) or 0xFFA0 or
        (>= 0xFFF0 and <= 0xFFF8) or (>= 0xE0000 and <= 0xE0FFF);
}
