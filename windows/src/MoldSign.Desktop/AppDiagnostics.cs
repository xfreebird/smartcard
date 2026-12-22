using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>
/// The diagnostic log's switch and file in the app, and the app's line on a device report (spec/diagnostics.md).
/// Off until the person turns it on in Settings; the file stays on this computer until they save a copy.
/// </summary>
public sealed class AppDiagnostics(string file, string version, Version system, Func<string> language, DiagnosticLog? log = null)
{
    public const string FileName = "esemnbun-diagnostics.jsonl";
    public const string ReportFileName = "esemnbun-device-report.txt";

    private readonly DiagnosticLog _log = log ?? DiagnosticLog.Shared;

    public string File => file;

    /// <summary><c>Windows-&lt;major.minor.build&gt;</c>.</summary>
    public string Platform { get; } = string.Create(CultureInfo.InvariantCulture, $"Windows-{system.Major}.{system.Minor}.{Math.Max(system.Build, 0)}");

    /// <summary>True when there is a log to save or delete.</summary>
    public bool HasContent
    {
        get
        {
            // Asked of the open file: a folder's record of a file that is being written can be behind.
            try
            {
                using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
                return stream.Length > 0;
            }
            catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return false; }
        }
    }

    /// <summary>Starts or stops the log; false when it was asked to start and the file cannot be written.</summary>
    public bool SetEnabled(bool enabled)
    {
        if (enabled) return Start();
        _log.Stop();
        return true;
    }

    /// <summary>Removes the file. A log that is on starts a new one.</summary>
    public void Delete(bool enabled)
    {
        _log.Delete(file);
        if (enabled) Start();
    }

    /// <summary>The log as it is now, for a copy the person saves; empty when there is none.</summary>
    public byte[] Read()
    {
        try
        {
            // The log keeps its file open for writing and lets others read.
            using var stream = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            using var copy = new MemoryStream();
            stream.CopyTo(copy);
            return copy.ToArray();
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { return []; }
    }

    /// <summary>The first line of a device report: <c>app eSemnBun &lt;version&gt; &lt;platform&gt;</c>.</summary>
    public string AppLine => "app eSemnBun " + DiagnosticLog.Clean(version) + " " + DiagnosticLog.Clean(Platform);

    /// <summary>A device report (<see cref="SigningService.ProbeDevice"/>) under the app's line.</summary>
    public string Report(string probe)
    {
        ArgumentNullException.ThrowIfNull(probe);
        return AppLine + "\n" + probe;
    }

    /// <summary>
    /// An error the person was shown, as its code only: no message, no file name (spec/diagnostics.md §1).
    /// Nothing is written while the log is off.
    /// </summary>
    public void ShownError(Exception error)
    {
        ArgumentNullException.ThrowIfNull(error);
        _log.Record("ui.error", ("error", DiagnosticValue.Code(DiagnosticLog.CodeFor(error))));
    }

    private bool Start()
    {
        var name = language();
        return _log.Start(file, "eSemnBun", version, Platform, name.Length >= 2 ? name[..2].ToLowerInvariant() : "ro");
    }
}
