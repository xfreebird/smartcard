using System.Runtime.InteropServices;

namespace MoldSign.Core;

// The modern reader monitor is outside the legacy executable.
public sealed record ReaderStatus(string Name, bool CardPresent, bool Mute = false, int EventCount = 0);

internal static class LegacyReaders
{
    internal static List<string> ExactMatch(List<string> readers, string? wanted)
    {
        if (string.IsNullOrWhiteSpace(wanted) || wanted!.IndexOf('\0') >= 0 ||
            readers.Count(name => string.Equals(name, wanted, StringComparison.Ordinal)) != 1)
            throw new CardException(CardErrorKind.NoReader, "The selected reader is unavailable.");
        return [wanted];
    }
}

// CLR 4 cannot use the .NET LibraryImport generator. Reuse the core's constants,
// layouts and transport logic. Unicode multi-strings must stay UTF-16 on x86 and x64.
internal static partial class WinSCardNative
{
    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardEstablishContext(uint scope, nint reserved1, nint reserved2, out nint context);

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardReleaseContext(nint context);

    [DllImport(Lib, EntryPoint = "SCardListReadersW", CharSet = CharSet.Unicode, ExactSpelling = true)]
    public static extern int SCardListReaders(nint context, string? groups, [Out] char[]? readers, ref uint length);

    [DllImport(Lib, EntryPoint = "SCardConnectW", CharSet = CharSet.Unicode, ExactSpelling = true)]
    public static extern int SCardConnect(nint context, string reader, uint shareMode, uint protocols,
        out nint card, out uint activeProtocol);

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardReconnect(nint card, uint shareMode, uint protocols, uint initialization,
        out uint activeProtocol);

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardDisconnect(nint card, uint disposition);

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardBeginTransaction(nint card);

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardEndTransaction(nint card, uint disposition);

    [DllImport(Lib, EntryPoint = "SCardGetStatusChangeW", ExactSpelling = true)]
    public static extern int SCardGetStatusChange(nint context, uint timeout,
        [In, Out] ScardReaderState[] states, uint count);

    [DllImport(Lib, CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SCardStatusW(nint card, [Out] char[] names, ref uint nameLength,
        out uint state, out uint protocol, [Out] byte[] atr, ref uint atrLength);

    private const uint SCARD_SPECIFIC = 6; // winsmcrd.h, not the SCardGetStatusChange flags
    private const int MaxAtrLength = 32; // SCardStatusW, in bytes

    // Read the connected handle once, without relying on optional reader attributes.
    // An insufficient buffer, removal or reset ends the attempt.
    internal static byte[] ConnectedAtr(nint card, string reader, uint activeProtocol)
    {
        var names = new char[1024];
        var atr = new byte[MaxAtrLength];
        var nameLength = (uint)names.Length;
        var atrLength = (uint)atr.Length;
        var result = SCardStatusW(card, names, ref nameLength, out var state, out var protocol, atr, ref atrLength);
        return CheckedAtr(reader, activeProtocol, result, names, nameLength, state, protocol, atr, atrLength);
    }

    internal static byte[] CheckedAtr(string reader, uint activeProtocol, int result, char[] names,
        uint nameLength, uint state, uint protocol, byte[] atr, uint atrLength)
    {
        if (result != SCARD_S_SUCCESS) throw WinSCardTransport.Map(unchecked((uint)result), "SCardStatusW");
        if (nameLength < 2 || nameLength > names.Length || names[(int)nameLength - 1] != '\0' ||
            atrLength is < 2 or > MaxAtrLength || atrLength > atr.Length)
            throw new CardException(CardErrorKind.CardNotResponding, "Invalid PC/SC card status.");

        // The names are a UTF-16 multi-string of aliases for this same reader.
        // Only SCARD_SPECIFIC guarantees a meaningful negotiated protocol.
        var aliases = new string(names, 0, (int)nameLength).TrimEnd('\0').Split('\0');
        if (state != SCARD_SPECIFIC || protocol != activeProtocol || protocol is not (SCARD_PROTOCOL_T0 or SCARD_PROTOCOL_T1) ||
            aliases.Any(string.IsNullOrEmpty) || aliases.Count(name => name.Equals(reader, StringComparison.Ordinal)) != 1)
            throw new CardException(CardErrorKind.CardChanged, "The connected reader or protocol changed.");
        return atr.AsSpan(0, (int)atrLength).ToArray();
    }

    // PC/SC's send PCI is two DWORDs regardless of process architecture. Pass
    // the negotiated T=0/T=1 structure by reference for the duration of the call.
    private static readonly uint PciLength = (uint)Marshal.SizeOf<ScardIoRequest>();

    public static ScardIoRequest PciFor(uint protocol) =>
        protocol is SCARD_PROTOCOL_T0 or SCARD_PROTOCOL_T1
            ? new ScardIoRequest { dwProtocol = protocol, cbPciLength = PciLength }
            : throw new CardException(CardErrorKind.CardNotResponding, "Unknown PC/SC protocol.");

    [DllImport(Lib, ExactSpelling = true)]
    public static extern int SCardTransmit(nint card, in ScardIoRequest sendPci, byte[] send, uint sendLength,
        nint receivePci, [Out] byte[] receive, ref uint receiveLength);
}
