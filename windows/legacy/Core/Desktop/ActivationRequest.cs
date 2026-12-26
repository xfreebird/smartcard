using System.Text;

namespace MoldSign.Core;

public enum ActivationAction { Show, Autostart, Sign, Verify, Documents, Browser, Settings, Card }

/// <summary>Desktop navigation and document selection only. There is no operation that approves a signature.</summary>
public sealed class ActivationRequest
{
    public const int MaxFiles = 64;
    private const int MaxPathLength = 259;
    public const int MaxMessageBytes = 2 * (16 + MaxFiles * (MaxPathLength + 1));
    private static readonly UnicodeEncoding Unicode = new(false, false, true);
    private readonly string _command;

    private ActivationRequest(ActivationAction action, string command, string[] files)
    {
        Action = action;
        _command = command;
        Files = Array.AsReadOnly(files);
    }

    public ActivationAction Action { get; }
    public IReadOnlyList<string> Files { get; }

    /// <summary>Arguments exclude the executable name. Reject the entire selection if any argument is invalid.</summary>
    public static ActivationRequest? Parse(IReadOnlyList<string> arguments)
    {
        if (arguments.Count > MaxFiles + 1) return null;
        var command = arguments.Count == 0 ? "--show" : arguments[0];
        if (command is not { Length: > 0 and <= 16 }) return null;
        var action = command.ToLowerInvariant() switch
        {
            "--show" => ActivationAction.Show,
            "--autostart" => ActivationAction.Autostart,
            "--sign" => ActivationAction.Sign,
            "--verify" => ActivationAction.Verify,
            "--documents" => ActivationAction.Documents,
            "--browser" => ActivationAction.Browser,
            "--settings" => ActivationAction.Settings,
            "--card" => ActivationAction.Card,
            _ => (ActivationAction?)null
        };
        if (action == null || (arguments.Count > 1 && action is not (ActivationAction.Sign or ActivationAction.Verify)))
            return null;
        var files = arguments.Skip(1).ToArray();
        foreach (var file in files)
        {
            if (!IsFilePath(file)) return null;
            if (action == ActivationAction.Verify && !file.EndsWith(".pdf", StringComparison.OrdinalIgnoreCase) &&
                !file.EndsWith(".xml", StringComparison.OrdinalIgnoreCase)) return null;
        }
        return new ActivationRequest(action.Value, command, files);
    }

    // One bounded message in one pipe write. Newlines are forbidden in Windows file names.
    // Nothing here performs shell parsing, expands variables or opens a file.
    public byte[] Encode() => Unicode.GetBytes(string.Join("\n", new[] { _command }.Concat(Files)));

    public static ActivationRequest? Decode(byte[] bytes, int count)
    {
        if (count <= 0 || count > MaxMessageBytes || count > bytes.Length || (count & 1) != 0) return null;
        try
        {
            var request = Parse(Unicode.GetString(bytes, 0, count).Split('\n'));
            return request?.Action == ActivationAction.Autostart ? null : request;
        }
        catch (DecoderFallbackException) { return null; }
    }

    // Apply Windows rules even on the portable test host. Reject relative paths, UNC,
    // device namespaces, DOS devices, alternate streams and ambiguous Win32 normalization.
    private static bool IsFilePath(string path)
    {
        if (path is not { Length: >= 4 and <= MaxPathLength } ||
            path[0] is not (>= 'A' and <= 'Z' or >= 'a' and <= 'z') || path[1] != ':' || path[2] != '\\')
            return false;
        try { _ = Unicode.GetByteCount(path); }
        catch (EncoderFallbackException) { return false; }
        foreach (var part in path.Substring(3).Split('\\'))
        {
            if (part.Length == 0 || part[part.Length - 1] is '.' or ' ' ||
                part.Any(c => char.IsControl(c) || char.GetUnicodeCategory(c) == System.Globalization.UnicodeCategory.Format ||
                    c is '<' or '>' or ':' or '"' or '/' or '|' or '?' or '*'))
                return false;
            var stem = part.Split('.')[0].TrimEnd(' ').ToUpperInvariant();
            if (stem is "CON" or "PRN" or "AUX" or "NUL" or "CONIN$" or "CONOUT$" or "CLOCK$") return false;
            if (stem.Length == 4 && (stem.Substring(0, 3) is "COM" or "LPT") &&
                stem[3] is >= '0' and <= '9' or '¹' or '²' or '³') return false;
        }
        return true;
    }
}
