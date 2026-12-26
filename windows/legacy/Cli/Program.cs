using System.Text;
using MoldSign.Cli;

try
{
    Console.OutputEncoding = new UTF8Encoding(false);
    Console.InputEncoding = new UTF8Encoding(false);
}
catch (IOException) { }
return CliApp.Run(args, CliHost.FromConsole());
