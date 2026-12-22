using System.Text;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>The diagnostic log's switch in the Windows app and the app's line on a device report (spec/diagnostics.md).</summary>
public sealed class AppDiagnosticsTests : IDisposable
{
    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-diagnostics-").FullName;
    private readonly DiagnosticLog _log = new();
    private string LogFile => Path.Combine(_folder, "diagnostics", AppDiagnostics.FileName);

    public void Dispose()
    {
        _log.Stop();
        Directory.Delete(_folder, recursive: true);
    }

    private AppDiagnostics Diagnostics(string language = "ru-RU") =>
        new(LogFile, "0.2.20+87b323337a2b", new Version(10, 0, 26100, 4351), () => language, _log);

    private string[] Lines() => Encoding.UTF8.GetString(Diagnostics().Read()).Split('\n', StringSplitOptions.RemoveEmptyEntries);

    [Fact]
    public void Turning_the_log_on_starts_the_file_with_the_app_the_system_and_the_language()
    {
        var diagnostics = Diagnostics();
        Assert.False(diagnostics.HasContent);
        Assert.Empty(diagnostics.Read());
        Assert.True(diagnostics.SetEnabled(true));
        Assert.True(_log.IsEnabled);
        Assert.True(diagnostics.HasContent);
        var line = Assert.Single(Lines());
        Assert.EndsWith("\"e\":\"log.start\",\"schema\":1,\"app\":\"eSemnBun\",\"version\":\"0.2.20+87b323337a2b\",\"platform\":\"Windows-10.0.26100\",\"language\":\"ru\"}", line, StringComparison.Ordinal);
    }

    [Fact]
    public void Turning_the_log_off_stops_writing_and_keeps_the_file()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        Assert.True(diagnostics.SetEnabled(false));
        Assert.False(_log.IsEnabled);
        diagnostics.ShownError(new IOException("ignored"));
        Assert.Single(Lines());
        Assert.True(diagnostics.HasContent);
    }

    [Fact]
    public void Deleting_removes_the_file_and_a_log_that_is_on_starts_a_new_one()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        diagnostics.ShownError(new CardException(CardErrorKind.NoCard, "no card"));
        Assert.Equal(2, Lines().Length);
        diagnostics.Delete(enabled: true);
        Assert.Contains("\"e\":\"log.start\"", Assert.Single(Lines()), StringComparison.Ordinal);
        Assert.True(_log.IsEnabled);

        diagnostics.SetEnabled(false);
        diagnostics.Delete(enabled: false);
        Assert.False(File.Exists(LogFile));
        Assert.False(diagnostics.HasContent);
        Assert.False(_log.IsEnabled);
    }

    [Fact]
    public void An_error_the_person_saw_is_logged_as_its_code_and_nothing_else()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        diagnostics.ShownError(new CardException(CardErrorKind.Format, PdfSigningFailure.Encrypted));
        diagnostics.ShownError(new CardException(CardErrorKind.WrongPin, "PIN wrong, 2 left", 0x63C2, 2));
        diagnostics.ShownError(new IOException(@"C:\Users\Ion Popescu\Documents\contract secret.pdf is in use"));
        var lines = Lines();
        Assert.Equal(4, lines.Length);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"pdf.encrypted\"}", lines[1], StringComparison.Ordinal);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"card.wrong-pin.2\"}", lines[2], StringComparison.Ordinal);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"other.IOException\"}", lines[3], StringComparison.Ordinal);
        var whole = string.Join("\n", lines);
        Assert.DoesNotContain("Popescu", whole, StringComparison.Ordinal);
        Assert.DoesNotContain("contract", whole, StringComparison.Ordinal);
        Assert.DoesNotContain("protected", whole, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("ro-RO", "ro")]
    [InlineData("EN-us", "en")]
    [InlineData("", "ro")]
    public void The_language_is_its_two_letters(string name, string expected)
    {
        Diagnostics(name).SetEnabled(true);
        Assert.Contains($"\"language\":\"{expected}\"}}", Assert.Single(Lines()), StringComparison.Ordinal);
    }

    [Fact]
    public void A_device_report_starts_with_the_apps_line()
    {
        var diagnostics = Diagnostics();
        Assert.Equal("app eSemnBun 0.2.20+87b323337a2b Windows-10.0.26100", diagnostics.AppLine);
        Assert.Equal("app eSemnBun 0.2.20+87b323337a2b Windows-10.0.26100\nreader ACS-ACR39U\natr 3B", diagnostics.Report("reader ACS-ACR39U\natr 3B"));
        // A version that is not a code is not written as it stands.
        Assert.Equal("app eSemnBun invalid Windows-10.0.0",
            new AppDiagnostics(LogFile, "0.2 beta (Ion)", new Version(10, 0), () => "ro", _log).AppLine);
    }

    [Fact]
    public void A_file_that_cannot_be_written_leaves_the_log_off()
    {
        // The folder's name is taken by a file: the log cannot be created there.
        File.WriteAllText(Path.Combine(_folder, "diagnostics"), "");
        var diagnostics = Diagnostics();
        Assert.False(diagnostics.SetEnabled(true));
        Assert.False(_log.IsEnabled);
        Assert.False(diagnostics.HasContent);
    }
}
