using System.Runtime.InteropServices;
using System.Text;
using MoldSign.Desktop.Mcp;

namespace MoldSign.Core.Tests;

internal static partial class AppMcpTestFolder
{
    /// <summary>A new folder whose path has no link in it: macOS's own temporary path has one.</summary>
    internal static string Create()
    {
        var root = Path.GetTempPath();
        if (OperatingSystem.IsMacOS() && root.StartsWith("/var/", StringComparison.Ordinal)) root = "/private" + root;
        return Directory.CreateDirectory(Path.Combine(root, "app-mcp-" + Guid.NewGuid().ToString("N"))).FullName;
    }

    internal static void Delete(string folder)
    {
        // A job that ends may hold the folder a moment longer.
        for (var tries = 0; ; tries++)
        {
            try { Directory.Delete(folder, recursive: true); return; }
            catch (IOException) when (tries < 100) { Thread.Sleep(20); }
        }
    }

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    internal static extern bool CreateHardLinkW(string link, string existing, nint security);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, ExactSpelling = true, SetLastError = true)]
    internal static extern uint GetShortPathNameW(string path, [Out] char[] result, uint length);
}

public sealed class AppMcpFolderTests : IDisposable
{
    private static readonly byte[] Pdf = "%PDF-1.7\nsynthetic input\n%%EOF\n"u8.ToArray();
    private static readonly byte[] Signed = "%PDF-1.7\nsynthetic output\n%%EOF\n"u8.ToArray();
    private readonly string _root = AppMcpTestFolder.Create();
    private readonly List<AppMcpFolder> _open = [];

    private string At(string name) => Path.Combine(_root, name);

    private AppMcpFolder Open(string? path = null)
    {
        var folder = new AppMcpFolder(AppMcpFolder.Select(path ?? _root));
        _open.Add(folder);
        return folder;
    }

    public void Dispose()
    {
        foreach (var folder in _open) folder.Dispose();
        AppMcpTestFolder.Delete(_root);
    }

    [Fact]
    public void The_selection_is_one_physical_folder()
    {
        File.WriteAllBytes(At("a.pdf"), Pdf);
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(At("a.pdf")));
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(At("missing")));
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select("relative"));
        var child = At("child");
        Directory.CreateDirectory(child);
        var selection = AppMcpFolder.Select(child);
        Assert.ThrowsAny<IOException>(() => new AppMcpFolder(selection with { Identity = "other" }));
        using (new AppMcpFolder(selection)) { }
        // Another folder at the same path is not the one that was chosen.
        Directory.Move(child, At("moved"));
        Thread.Sleep(20);
        Directory.CreateDirectory(child);
        Assert.ThrowsAny<IOException>(() => new AppMcpFolder(selection));
    }

    [Fact]
    public void Links_are_refused()
    {
        var target = At("target");
        Directory.CreateDirectory(Path.Combine(target, "child"));
        File.WriteAllBytes(At("a.pdf"), Pdf);
        try
        {
            Directory.CreateSymbolicLink(At("link"), target);
            File.CreateSymbolicLink(At("link.pdf"), At("a.pdf"));
        }
        // Windows lets only administrators and developers make them.
        catch (Exception error) when (OperatingSystem.IsWindows() && error is IOException or UnauthorizedAccessException) { return; }
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(At("link")));
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(Path.Combine(At("link"), "child")));
        Assert.ThrowsAny<IOException>(() => Open().ReadPdf("link.pdf"));
    }

    [Fact]
    public void Exact_names_only()
    {
        var folder = Open();
        const string name = "Înțelegere 100%25.PdF";
        File.WriteAllBytes(At(name), Pdf);
        Assert.Equal(Pdf, folder.ReadPdf(name));
        Assert.ThrowsAny<IOException>(() => folder.ReadPdf(name.ToLowerInvariant()));
        Assert.ThrowsAny<IOException>(() => folder.ReadPdf("Înțelegere 100%.PdF"));
        foreach (var mark in "\u061C\u200E\u200F\u202A\u202B\u202C\u202D\u202E\u2066\u2067\u2068\u2069")
            Assert.False(AppMcpFolder.IsPdfName($"file{mark}fdp.pdf"));
        foreach (var invalid in new[]
                 {
                     "", ".pdf", ".hidden.pdf", "a.txt", "a.pdf.txt", "a.pdf ", "a.pdf.", "a.pdf/../b.pdf", "../a.pdf", "/a.pdf", "a/b.pdf",
                     "a\\b.pdf", "a:b.pdf", "a.txt:b.pdf", "a*.pdf", "a?.pdf", "a\".pdf", "a|b.pdf", "a<b.pdf", "a\0.pdf", "a\nb.pdf", "a\ud800.pdf",
                     "CON.pdf", "nul.pdf", "Com1.old.pdf", "LPT9 .pdf", "COM¹.pdf", new string('a', 252) + ".pdf",
                 })
        {
            Assert.False(AppMcpFolder.IsPdfName(invalid), invalid);
            Assert.ThrowsAny<IOException>(() => folder.ReadPdf(invalid));
            Assert.ThrowsAny<IOException>(() => folder.SaveSignedPdf(Signed, invalid, Guid.NewGuid()));
        }
        foreach (var valid in new[] { "a.pdf", "Contract 1.v2.PDF", "console.pdf", "com10.pdf", new string('a', 251) + ".pdf" })
            Assert.True(AppMcpFolder.IsPdfName(valid), valid);
    }

    [Fact]
    public void Other_content_folders_and_large_files_are_refused()
    {
        var folder = Open();
        File.WriteAllText(At("text.pdf"), "a text file");
        File.WriteAllBytes(At("empty.pdf"), []);
        Directory.CreateDirectory(At("folder.pdf"));
        using (var large = File.Create(At("large.pdf"))) { large.Write(Pdf); large.SetLength(AppMcpFolder.InputLimit + 1); }
        foreach (var name in new[] { "text.pdf", "empty.pdf", "folder.pdf", "large.pdf", "missing.pdf" })
            Assert.ThrowsAny<Exception>(() => folder.ReadPdf(name));
        Assert.ThrowsAny<IOException>(() => folder.SaveSignedPdf("a text file"u8.ToArray(), "text.pdf", Guid.NewGuid()));
        using (var limit = File.Create(At("limit.pdf"))) { limit.Write(Pdf); limit.SetLength(AppMcpFolder.InputLimit); }
        Assert.Equal(AppMcpFolder.InputLimit, folder.ReadPdf("limit.pdf").Length);
    }

    [Fact]
    public void The_output_never_replaces_a_file_and_leaves_no_temporary_one()
    {
        var folder = Open();
        Assert.True(folder.CanSave);
        var id = Guid.NewGuid();
        var name = folder.SaveSignedPdf(Signed, "a.pdf", id);
        Assert.Equal($"a-semnat-{id.ToString().ToUpperInvariant()}.pdf", name);
        Assert.Equal(Signed, File.ReadAllBytes(At(name)));
        Assert.ThrowsAny<IOException>(() => folder.SaveSignedPdf(Pdf, "a.pdf", id));
        Assert.Equal(Signed, File.ReadAllBytes(At(name)));
        Assert.StartsWith("document-semnat-", folder.SaveSignedPdf(Signed, new string('b', 230) + ".pdf", id), StringComparison.Ordinal);
        Assert.Equal(2, Directory.GetFileSystemEntries(_root).Length);
    }

    // The tests below are about Windows itself and do nothing elsewhere.

    [Fact]
    public void Windows_hidden_hard_linked_and_short_names_are_refused()
    {
        if (!OperatingSystem.IsWindows()) return;
        var folder = Open();
        File.WriteAllBytes(At("hidden.pdf"), Pdf);
        File.SetAttributes(At("hidden.pdf"), FileAttributes.Hidden);
        Assert.ThrowsAny<IOException>(() => folder.ReadPdf("hidden.pdf"));
        File.WriteAllBytes(At("first.pdf"), Pdf);
        Assert.True(AppMcpTestFolder.CreateHardLinkW(At("second.pdf"), At("first.pdf"), 0));
        Assert.ThrowsAny<IOException>(() => folder.ReadPdf("first.pdf"));
        File.WriteAllBytes(At("a long file name.pdf"), Pdf);
        var result = new char[1024];
        var length = AppMcpTestFolder.GetShortPathNameW(At("a long file name.pdf"), result, (uint)result.Length);
        var shortName = Path.GetFileName(new string(result, 0, (int)length));
        if (shortName != "a long file name.pdf") Assert.ThrowsAny<IOException>(() => folder.ReadPdf(shortName));
        Assert.Equal(Pdf, folder.ReadPdf("a long file name.pdf"));
    }

    [Fact]
    public void Windows_junctions_and_network_paths_are_refused()
    {
        if (!OperatingSystem.IsWindows()) return;
        Directory.CreateDirectory(At("target"));
        using (var command = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("cmd.exe",
                   ["/c", "mklink", "/J", At("junction"), At("target")]) { CreateNoWindow = true })!)
        {
            command.WaitForExit();
            Assert.Equal(0, command.ExitCode);
        }
        Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(At("junction")));
        foreach (var path in new[] { @"\\localhost\C$\Windows", @"\\?\C:\Windows", @"\\.\C:\Windows" })
            Assert.ThrowsAny<IOException>(() => AppMcpFolder.Select(path));
        Directory.Delete(At("junction"));
    }

    [Fact]
    public void Windows_keeps_the_folder_and_its_parents_in_place_while_open()
    {
        if (!OperatingSystem.IsWindows()) return;
        var chosen = Path.Combine(At("parent"), "chosen");
        Directory.CreateDirectory(chosen);
        File.WriteAllBytes(Path.Combine(chosen, "a.pdf"), Pdf);
        var folder = new AppMcpFolder(AppMcpFolder.Select(chosen));
        Assert.ThrowsAny<IOException>(() => Directory.Move(chosen, At("elsewhere")));
        Assert.ThrowsAny<IOException>(() => Directory.Move(At("parent"), At("elsewhere")));
        // Files in it can still be changed, by the person and by the app.
        File.Move(Path.Combine(chosen, "a.pdf"), Path.Combine(chosen, "b.pdf"));
        Assert.Equal(Pdf, folder.ReadPdf("b.pdf"));
        folder.SaveSignedPdf(Signed, "b.pdf", Guid.NewGuid());
        folder.Dispose();
        Directory.Move(At("parent"), At("elsewhere"));
    }

    [Fact]
    public void Windows_output_is_private_to_the_user()
    {
        if (!OperatingSystem.IsWindows()) return;
        var name = Open().SaveSignedPdf(Signed, "a.pdf", Guid.NewGuid());
        var security = new FileInfo(At(name)).GetAccessControl();
        Assert.True(security.AreAccessRulesProtected);
        var user = System.Security.Principal.WindowsIdentity.GetCurrent().User!.Value;
        var allowed = new List<string>();
        foreach (System.Security.AccessControl.FileSystemAccessRule rule in
                 security.GetAccessRules(true, true, typeof(System.Security.Principal.SecurityIdentifier))) allowed.Add(rule.IdentityReference.Value);
        Assert.Equal(new[] { user, "S-1-5-18", "S-1-5-32-544" }.Order(), allowed.Order());
    }

    [Fact]
    public void Windows_folder_without_write_permission_can_be_read()
    {
        if (!OperatingSystem.IsWindows()) return;
        File.WriteAllBytes(At("a.pdf"), Pdf);
        var user = System.Security.Principal.WindowsIdentity.GetCurrent().User!;
        var directory = new DirectoryInfo(_root);
        var security = directory.GetAccessControl();
        var deny = new System.Security.AccessControl.FileSystemAccessRule(user, System.Security.AccessControl.FileSystemRights.CreateFiles,
            System.Security.AccessControl.AccessControlType.Deny);
        security.AddAccessRule(deny);
        directory.SetAccessControl(security);
        try
        {
            var folder = Open();
            Assert.False(folder.CanSave);
            Assert.Equal(Pdf, folder.ReadPdf("a.pdf"));
            Assert.ThrowsAny<Exception>(() => folder.SaveSignedPdf(Signed, "a.pdf", Guid.NewGuid()));
        }
        finally { security.RemoveAccessRule(deny); directory.SetAccessControl(security); }
    }
}
