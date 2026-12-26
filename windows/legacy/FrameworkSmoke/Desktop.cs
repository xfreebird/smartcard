using System.Windows;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // Manual offline integration check. No fixture code or switch is included in eSemnBun.exe.
    private static byte[] Desktop(LegacySigningService service, byte[] pdf)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
        var folder = Directory.CreateDirectory(Path.Combine(Path.GetTempPath(), Path.GetRandomFileName()));
        var input = Path.Combine(folder.FullName, "Test.pdf");
        var output = Path.Combine(folder.FullName, "Test-semnat.pdf");
        using (var stream = new FileStream(input, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            stream.Write(pdf, 0, pdf.Length);
        Console.WriteLine("Offline fixture only. In Settings > Diagnostics enable experimental USB and SafeNet.");
        Console.WriteLine("Return to Sign, choose the fixture signer, type the test word 'demo' and close after saving.");
        Console.WriteLine("Synthetic input: " + input);
        var window = new MainWindow(service, () => [new SmartCardReaderInfo(Reader.Name, true)])
        {
            Title = "eSemnBun  ·  TEST OFFLINE  ·  Folosește doar valoarea fictivă „demo”"
        };
        window.SetDocument(input);
        app.Run(window);
        Require(File.ReadAllBytes(input).SequenceEqual(pdf), "unchanged input");
        return File.ReadAllBytes(output);
    }
}
