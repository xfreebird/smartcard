using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using MoldSign.Core;

namespace MoldSign.Desktop.Mcp;

/// <summary>A client's suggestion for the stamp editor. Only the pages and the geometry come from the client.</summary>
public sealed class AppMcpStamp : IEquatable<AppMcpStamp>
{
    private const int MaxItems = 64, MaxPages = 512, MaxText = 1024;
    private static readonly PdfStampRect Defaults = new PdfStampPlacement().Place;

    private enum Scope { Last, All, Chosen }
    private readonly Scope _scope;
    // Zero-based, sorted. Long: a client can name page 9223372036854775807, which no document has.
    private readonly long[] _pages;
    private readonly PdfStampRect _shared;
    private readonly SortedDictionary<long, PdfStampRect> _own;

    private AppMcpStamp(Scope scope, long[] pages, PdfStampRect shared, SortedDictionary<long, PdfStampRect> own) =>
        (_scope, _pages, _shared, _own) = (scope, pages, shared, own);

    internal static JsonObject Schema()
    {
        static JsonObject Horizontal() => new() { ["type"] = "number", ["minimum"] = 0, ["maximum"] = 0.9 };
        static JsonObject Vertical() => new() { ["type"] = "number", ["minimum"] = 0, ["exclusiveMaximum"] = 1 };
        static JsonObject Wide() => new() { ["type"] = "number", ["minimum"] = 0.1, ["maximum"] = 1 };
        static JsonObject With(JsonObject schema, double value) { schema["default"] = value; return schema; }
        return new JsonObject
        {
            ["type"] = "object",
            ["additionalProperties"] = false,
            ["description"] = "Suggest a visible stamp for user review and editing. Use fractions of the displayed page from the top left. x + width must be at most 1. Height adjusts to fit.",
            ["properties"] = new JsonObject
            {
                ["pages"] = new JsonObject
                {
                    ["type"] = "string", ["default"] = "last", ["maxLength"] = MaxText,
                    ["description"] = $"last, all, or up to {MaxItems} one-based entries such as 1,3-5. Select up to {MaxPages} pages without repeats.",
                },
                ["x"] = With(Horizontal(), Defaults.X),
                ["y"] = With(Vertical(), Defaults.Y),
                ["width"] = With(Wide(), Defaults.Width),
                ["placements"] = new JsonObject
                {
                    ["type"] = "array", ["maxItems"] = MaxItems,
                    ["description"] = "Override the shared position and width once per selected page.",
                    ["items"] = new JsonObject
                    {
                        ["type"] = "object",
                        ["properties"] = new JsonObject
                        {
                            ["page"] = new JsonObject { ["type"] = "integer", ["minimum"] = 1 },
                            ["x"] = Horizontal(), ["y"] = Vertical(), ["width"] = Wide(),
                        },
                        ["required"] = new JsonArray("page", "x", "y", "width"),
                        ["additionalProperties"] = false,
                    },
                },
            },
        };
    }

    /// <summary>Null when the object has another field, a value of another type or one out of its bounds.</summary>
    public static AppMcpStamp? Parse(JsonElement suggestion)
    {
        if (AppMcpJson.Fields(suggestion) is not { } fields ||
            fields.Keys.Any(key => key is not ("pages" or "x" or "y" or "width" or "placements"))) return null;
        var text = "last";
        if (fields.TryGetValue("pages", out var pages))
        {
            if (pages.ValueKind != JsonValueKind.String) return null;
            text = pages.GetString()!;
        }
        if (ParsePages(text) is not { } chosen || Rect(fields) is not { } shared) return null;

        var own = new SortedDictionary<long, PdfStampRect>();
        if (fields.TryGetValue("placements", out var items))
        {
            if (items.ValueKind != JsonValueKind.Array || items.GetArrayLength() > MaxItems) return null;
            foreach (var item in items.EnumerateArray())
            {
                if (AppMcpJson.Fields(item) is not { Count: 4 } entry || !entry.ContainsKey("x") || !entry.ContainsKey("y") ||
                    !entry.ContainsKey("width") || !entry.TryGetValue("page", out var number) ||
                    AppMcpJson.Integer(number) is not { } page || page < 1 || Rect(entry) is not { } place ||
                    !own.TryAdd(page - 1, place)) return null;
            }
        }
        return new AppMcpStamp(chosen.Scope, chosen.Pages, shared, own);
    }

    /// <summary>
    /// The suggestion for a document with this many pages. Null when it names a page the document does not have: fitting
    /// it could silently drop a page the client asked the person to review. The height follows the artwork on each page
    /// (<see cref="PdfStampPlacement.PreservesArtworkAspectRatio"/>).
    /// </summary>
    public PdfStampPlacement? Placement(int pageCount)
    {
        if (pageCount <= 0 || _own.Keys.Any(page => page >= pageCount)) return null;
        var placement = new PdfStampPlacement(PagePlaces: _own.ToDictionary(entry => (int)entry.Key, entry => entry.Value))
        {
            Place = _shared, PreservesArtworkAspectRatio = true,
        };
        switch (_scope)
        {
            case Scope.All:
                return pageCount > MaxPages ? null : placement with { AllPages = true };
            case Scope.Last:
                return _own.Keys.Any(page => page != pageCount - 1) ? null : placement.Selecting([pageCount - 1]);
            default:
                return _pages[^1] >= pageCount || _own.Keys.Any(page => Array.BinarySearch(_pages, page) < 0) ? null
                    : placement.Selecting(_pages.Select(page => (int)page));
        }
    }

    private static PdfStampRect? Rect(Dictionary<string, JsonElement> fields)
    {
        double? Value(string key, double fallback) => fields.TryGetValue(key, out var value) ? AppMcpJson.Number(value) : fallback;
        if (Value("x", Defaults.X) is not { } x || Value("y", Defaults.Y) is not { } y || Value("width", Defaults.Width) is not { } width ||
            width is < 0.1 or > 1 || x < 0 || x + width > 1 || y is < 0 or >= 1) return null;
        return new PdfStampRect(x, y, width, Math.Min(Defaults.Height, 1 - y));
    }

    private static (Scope Scope, long[] Pages)? ParsePages(string text)
    {
        if (text == "last") return (Scope.Last, []);
        if (text == "all") return (Scope.All, []);
        if (Encoding.UTF8.GetByteCount(text) > MaxText) return null;
        var items = text.Split(',');
        if (items.Length > MaxItems) return null;
        var pages = new SortedSet<long>();
        foreach (var item in items)
        {
            var ends = item.Split('-');
            if (ends.Length > 2 || Page(ends[0]) is not { } start || Page(ends[^1]) is not { } end || end < start ||
                // Bounded before the range is written out, also when an end is the largest number there is.
                end - start >= MaxPages - pages.Count) return null;
            for (var offset = 0L; offset <= end - start; offset++)
                if (!pages.Add(start - 1 + offset)) return null;
        }
        return (Scope.Chosen, [.. pages]);
    }

    private static long? Page(string text)
    {
        var digits = text.Trim(' ', '\t');
        return digits.Length > 0 && digits.All(char.IsAsciiDigit) && long.TryParse(digits, System.Globalization.NumberStyles.None,
            System.Globalization.CultureInfo.InvariantCulture, out var page) && page > 0 ? page : null;
    }

    public bool Equals(AppMcpStamp? other) => other is not null && _scope == other._scope && _pages.SequenceEqual(other._pages) &&
        _shared == other._shared && _own.SequenceEqual(other._own);
    public override bool Equals(object? obj) => Equals(obj as AppMcpStamp);
#if NETFRAMEWORK
    public override int GetHashCode() => (_scope, _pages.Length, _shared, _own.Count).GetHashCode();
#else
    public override int GetHashCode() => HashCode.Combine(_scope, _pages.Length, _shared, _own.Count);
#endif
}

internal static class AppMcpJson
{
    /// <summary>The members of an object, or null for any other value.</summary>
    internal static Dictionary<string, JsonElement>? Fields(JsonElement value) => value.ValueKind != JsonValueKind.Object ? null
        : value.EnumerateObject().ToDictionary(member => member.Name, member => member.Value, StringComparer.Ordinal);

    internal static double? Number(JsonElement value) =>
        value.ValueKind == JsonValueKind.Number && value.TryGetDouble(out var number) && double.IsFinite(number) ? number : null;

    /// <summary>A whole number, also when it is written like <c>2.0</c>.</summary>
    internal static long? Integer(JsonElement value)
    {
        if (value.ValueKind != JsonValueKind.Number) return null;
        if (value.TryGetInt64(out var whole)) return whole;
        return Number(value) is { } number && Math.Abs(number) <= 9007199254740992 && double.IsInteger(number) ? (long)number : null;
    }
}
