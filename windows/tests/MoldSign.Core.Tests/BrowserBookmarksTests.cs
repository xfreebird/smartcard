using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

public class BrowserBookmarksTests
{
    [Theory]
    [InlineData("localhost:8080/demo", "https://localhost:8080/demo")]
    [InlineData("intranet.example:8080/demo", "https://intranet.example:8080/demo")]
    [InlineData("mpass.gov.md", "https://mpass.gov.md/")]
    [InlineData("  https://example.test/path?a=b#here  ", "https://example.test/path?a=b#here")]
    [InlineData("http://127.0.0.1:8042/page", "http://127.0.0.1:8042/page")]
    [InlineData("javascript:hello", null)]
    [InlineData("file:///C:/test.txt", null)]
    [InlineData("https://user:pass@example.test", null)]
    [InlineData("https://exa mple.test/", null)]
    [InlineData("C:\\temp\\file.txt", null)]
    [InlineData("//host/path", null)]
    public void AddressAcceptsOnlyNavigableWebSites(string input, string? expected)
        => Assert.Equal(expected, BrowserBookmarks.ParseAddress(input)?.AbsoluteUri);

    [Fact]
    public void MpassHasItsBundledIconAndDefaultsCanBeEditedOrRemoved()
    {
        var directory = Directory.CreateTempSubdirectory();
        try
        {
            string path = Path.Combine(directory.FullName, "bookmarks.json");
            var store = new BrowserBookmarks(path);
            var mpass = Assert.Single(store.Items, b => b.Title == "MPass");
            Assert.Equal("https://mpass.gov.md/", new Uri(mpass.Url).AbsoluteUri);
            Assert.True(BrowserBookmarks.IsSiteIcon(mpass.Icon));
            Assert.True(store.Save(mpass.Id, "Local title", new Uri(mpass.Url), mpass.Icon));
            Assert.True(store.Save(null, "Another site", new Uri("https://example.test/#one"), "star"));
            Assert.False(store.Save(null, "Duplicate", new Uri("https://EXAMPLE.test/#one"), "globe"));
            Assert.True(store.Save(null, "Second route", new Uri("https://example.test/#two"), "globe"));
            var reloaded = new BrowserBookmarks(path);
            Assert.Equal("Local title", reloaded.Find(new Uri(mpass.Url))?.Title);
            Assert.Equal("star", reloaded.Find(new Uri("https://example.test/#one"))?.Icon);
            foreach (var mark in reloaded.Items.ToArray()) reloaded.Remove(mark.Id);
            Assert.Empty(new BrowserBookmarks(path).Items);
        }
        finally { directory.Delete(true); }
    }
}
