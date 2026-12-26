namespace MoldSign.Core;

internal static class LegacyProbeFormat
{
    internal static string StatusHex(int status) => (status & 0xffff).ToString("X4", System.Globalization.CultureInfo.InvariantCulture);
}
