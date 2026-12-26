using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;

namespace MoldSign.Desktop;

// Same catalog and wire names as the desktop browser. CLR 4 supplies the JSON
// reader without another runtime or an embedded browser dependency.
[DataContract]
public sealed record BrowserBookmark(
    [property: DataMember(Name = "id", IsRequired = true)] string Id,
    [property: DataMember(Name = "title", IsRequired = true)] string Title,
    [property: DataMember(Name = "url", IsRequired = true)] string Url,
    [property: DataMember(Name = "icon", IsRequired = true)] string Icon);

public sealed class BrowserBookmarks
{
    public static readonly IReadOnlyList<string> PersonalIcons = ["globe", "bookmark", "document", "person", "building", "star"];
    private static readonly IReadOnlyList<BrowserBookmark> Defaults = LoadCatalog();
    private readonly string? _path;
    private List<BrowserBookmark> _items;
    public IReadOnlyList<BrowserBookmark> Items => _items;
    public static bool IsSiteIcon(string icon) => Defaults.Any(item => item.Icon == icon);

    public BrowserBookmarks(string? path)
    {
        _path = path is null ? null : Path.GetFullPath(path);
        if (_path is null || !File.Exists(_path))
        {
            _items = Defaults.ToList();
            return;
        }
        using var file = File.OpenRead(_path);
        _items = Read(file);
        if (_items.Any(item => !PersonalIcons.Contains(item.Icon) && !IsSiteIcon(item.Icon)))
            throw new InvalidDataException("Unknown bookmark icon.");
    }

    private static List<BrowserBookmark> LoadCatalog()
    {
        using var stream = typeof(BrowserBookmarks).Assembly.GetManifestResourceStream("BrowserServices.json")
            ?? throw new InvalidDataException("Missing browser services.");
        return Read(stream);
    }

    private static List<BrowserBookmark> Read(Stream stream)
    {
        if (stream.Length > 4 * 1024 * 1024 ||
            new DataContractJsonSerializer(typeof(List<BrowserBookmark>)).ReadObject(stream) is not List<BrowserBookmark> items ||
            items.Count > 512)
            throw new InvalidDataException("Invalid bookmarks.");
        var ids = new HashSet<string>(StringComparer.Ordinal);
        var addresses = new HashSet<string>(StringComparer.Ordinal);
        for (var i = 0; i < items.Count; i++)
        {
            var item = items[i];
            if (item is null || string.IsNullOrWhiteSpace(item.Id) || !ids.Add(item.Id) ||
                !ValidTitle(item.Title) || string.IsNullOrWhiteSpace(item.Icon) ||
                ParseAddress(item.Url) is not { } address || !addresses.Add(address.AbsoluteUri))
                throw new InvalidDataException("Invalid bookmark.");
            items[i] = item with { Url = address.AbsoluteUri };
        }
        return items;
    }

    // Only the canonical HTTP(S) URI reaches the Windows URL handler. Never pass a
    // file name, command line, embedded credentials or an arbitrary protocol to the shell.
    public static Uri? ParseAddress(string? value)
    {
        var input = value?.Trim();
        if (input is null || input.Length is 0 or > 2048 || input.Any(c =>
            char.IsControl(c) || char.IsWhiteSpace(c) || c is '\\' or '"')) return null;
        if (!input.StartsWith("https://", StringComparison.OrdinalIgnoreCase) &&
            !input.StartsWith("http://", StringComparison.OrdinalIgnoreCase))
        {
            if (input[0] == '/') return null;
            var hostPort = input.Split('/', '?', '#')[0];
            var colon = hostPort.LastIndexOf(':');
            // An unqualified scheme must not become a host. Accept DNS names
            // with a numeric port and the same localhost shortcut as WinUI.
            if (colon >= 0)
            {
                var host = hostPort.Substring(0, colon);
                if ((host.IndexOf('.') < 0 && !host.Equals("localhost", StringComparison.OrdinalIgnoreCase)) ||
                    !ushort.TryParse(hostPort.Substring(colon + 1), out _)) return null;
            }
            input = "https://" + input;
        }
        var authority = input.Substring(input.IndexOf("://", StringComparison.Ordinal) + 3).Split('/', '?', '#')[0];
        if (authority.Length == 0 || authority.IndexOf('@') >= 0) return null;
        return Uri.TryCreate(input, UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https" &&
            uri.Host.Length > 0 && uri.UserInfo.Length == 0 && !uri.IsUnc && uri.AbsoluteUri.Length <= 2048 ? uri : null;
    }

    private static bool ValidTitle(string title) =>
        !string.IsNullOrWhiteSpace(title) && title.Length <= 128 && !title.Any(char.IsControl);

    public BrowserBookmark? Find(Uri address) => _items.FirstOrDefault(item => item.Url == address.AbsoluteUri);

    public bool Save(string? id, string title, Uri url, string icon)
    {
        if (!ValidTitle(title) || ParseAddress(url.OriginalString) is not { } address ||
            (!PersonalIcons.Contains(icon) && !IsSiteIcon(icon))) throw new ArgumentException("Invalid bookmark.");
        if (_items.Any(item => item.Id != id && item.Url == address.AbsoluteUri)) return false;
        var next = _items.ToList();
        var bookmark = new BrowserBookmark(id ?? Guid.NewGuid().ToString("N"), title.Trim(), address.AbsoluteUri, icon);
        if (id is null) next.Add(bookmark);
        else
        {
            var index = next.FindIndex(item => item.Id == id);
            if (index < 0) throw new InvalidOperationException("Bookmark unavailable.");
            next[index] = bookmark;
        }
        Persist(next);
        return true;
    }

    public void Remove(string id) => Persist(_items.Where(item => item.Id != id).ToList());

    private void Persist(List<BrowserBookmark> updated)
    {
        if (updated.Count > 512) throw new InvalidDataException("Bookmark limit reached.");
        if (_path is not null)
        {
            var folder = Path.GetDirectoryName(_path)!;
            Directory.CreateDirectory(folder);
            var temporary = Path.Combine(folder, Path.GetRandomFileName());
            var created = false;
            try
            {
                using (var stream = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    created = true;
                    new DataContractJsonSerializer(typeof(List<BrowserBookmark>)).WriteObject(stream, updated);
                    stream.Flush(flushToDisk: true);
                }
                if (File.Exists(_path)) File.Replace(temporary, _path, null);
                else File.Move(temporary, _path);
                created = false;
            }
            finally { if (created) File.Delete(temporary); }
        }
        _items = updated;
    }
}
