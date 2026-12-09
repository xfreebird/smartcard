using System.Text.Json;

namespace MoldSign.Desktop;

public sealed record BrowserBookmark(string Id, string Title, string Url, string Icon);

/// <summary>Personal bookmarks for the desktop browser. The embedded shared manifest seeds a fresh profile.</summary>
public sealed class BrowserBookmarks
{
    public static readonly IReadOnlyList<string> PersonalIcons = ["globe", "bookmark", "document", "person", "building", "star"];
    private static readonly JsonSerializerOptions Json = new() { PropertyNameCaseInsensitive = true };
    private static readonly IReadOnlyList<BrowserBookmark> Defaults = ReadDefaults();
    private readonly string? _path;
    private List<BrowserBookmark> _items;
    public IReadOnlyList<BrowserBookmark> Items => _items;
    public static bool IsSiteIcon(string icon) => Defaults.Any(b => b.Icon == icon);

    public BrowserBookmarks(string? path)
    {
        _path = path;
        _items = path is not null && File.Exists(path)
            ? JsonSerializer.Deserialize<List<BrowserBookmark>>(File.ReadAllText(path), Json)
                ?? throw new InvalidDataException("Invalid bookmarks")
            : Defaults.ToList();
        if (_items.Any(b => b is null || string.IsNullOrWhiteSpace(b.Id) || string.IsNullOrWhiteSpace(b.Title)
            || ParseAddress(b.Url) is null || (!PersonalIcons.Contains(b.Icon) && !IsSiteIcon(b.Icon)))
            || _items.Select(b => b.Id).Distinct().Count() != _items.Count)
            throw new InvalidDataException("Invalid bookmarks");
        _items = _items.Select(b => b with { Url = ParseAddress(b.Url)!.AbsoluteUri }).ToList();
    }

    private static IReadOnlyList<BrowserBookmark> ReadDefaults()
    {
        using var stream = typeof(BrowserBookmarks).Assembly.GetManifestResourceStream("BrowserServices.json")
            ?? throw new InvalidDataException("Missing browser services");
        return JsonSerializer.Deserialize<List<BrowserBookmark>>(stream, Json) ?? throw new InvalidDataException("Invalid browser services");
    }

    public static Uri? ParseAddress(string? value)
    {
        var input = value?.Trim();
        if (string.IsNullOrEmpty(input) || input.Any(char.IsWhiteSpace) || input.Contains('\\')) return null;
        if (!input.Contains("://", StringComparison.Ordinal))
        {
            // A scheme such as file: or javascript: is never an implicit HTTPS address.
            if (input.StartsWith('/')) return null;
            if (Uri.TryCreate(input, UriKind.Absolute, out var parsed))
            {
                // A bare DNS name with a port also parses as a URI with an arbitrary scheme.
                var colon = input.IndexOf(':');
                var port = colon < 0 ? "" : input[(colon + 1)..].Split('/', '?', '#')[0];
                if ((!parsed.Scheme.Contains('.') && parsed.Scheme != "localhost") || !ushort.TryParse(port, out _))
                    return null;
            }
            input = "https://" + input;
        }
        return Uri.TryCreate(input, UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https"
            && uri.Host.Length > 0 && uri.UserInfo.Length == 0 && !uri.IsUnc ? uri : null;
    }

    public BrowserBookmark? Find(Uri uri) => _items.FirstOrDefault(b => ParseAddress(b.Url)?.AbsoluteUri == uri.AbsoluteUri);

    public bool Save(string? id, string title, Uri url, string icon)
    {
        if (string.IsNullOrWhiteSpace(title) || ParseAddress(url.OriginalString) is null
            || (!PersonalIcons.Contains(icon) && !IsSiteIcon(icon))) throw new ArgumentException("Invalid bookmark");
        if (_items.Any(b => b.Id != id && ParseAddress(b.Url)?.AbsoluteUri == url.AbsoluteUri)) return false;
        var updated = _items.ToList();
        var bookmark = new BrowserBookmark(id ?? Guid.NewGuid().ToString("N"), title.Trim(), url.AbsoluteUri, icon);
        if (id is null) updated.Add(bookmark);
        else
        {
            int index = updated.FindIndex(b => b.Id == id);
            if (index < 0) throw new InvalidOperationException("Bookmark no longer exists");
            updated[index] = bookmark;
        }
        Persist(updated);
        return true;
    }

    public void Remove(string id) => Persist(_items.Where(b => b.Id != id).ToList());

    private void Persist(List<BrowserBookmark> updated)
    {
        if (_path is not null)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(_path)!);
            string temporary = _path + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try
            {
                File.WriteAllText(temporary, JsonSerializer.Serialize(updated));
                File.Move(temporary, _path, overwrite: true);
            }
            finally { File.Delete(temporary); }
        }
        _items = updated;
    }
}
