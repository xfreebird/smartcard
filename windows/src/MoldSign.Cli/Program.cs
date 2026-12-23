using System.Text;
using MoldSign.Cli;

if (OperatingSystem.IsWindows())
{
    // Console and redirected streams carry Romanian diacritics (ă, î, ș, ț).
    try
    {
        Console.OutputEncoding = new UTF8Encoding(false);
        Console.InputEncoding = new UTF8Encoding(false);
    }
    catch (IOException)
    {
        // No console attached (redirected): keep the default.
    }
}

return CliApp.Run(args, CliHost.FromConsole());
