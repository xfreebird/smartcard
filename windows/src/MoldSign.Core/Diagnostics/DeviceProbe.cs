using System.Globalization;

namespace MoldSign.Core;

/// <summary>
/// A report about the device in the reader for people who help us support more devices. For ACS CryptoMate64,
/// report only the masked ATR and family without sending commands or cycling power. Port of the
/// Swift <c>DeviceProbe</c>; <c>spec/diagnostics/vectors.json</c> holds what both must write.
/// <para>
/// The probe is read-only by construction. Every command passes <see cref="Allows"/>, which knows SELECT,
/// READ BINARY, GET RESPONSE and GET DATA and nothing else: no PIN command, no authentication, no signature, no
/// write. A device that refuses a command is recorded as it answered and is not asked again in another way.
/// What a device returns is printed through <see cref="Mask"/>: the layout stays, text and long values do not.
/// </para>
/// </summary>
public static class DeviceProbe
{
    public const int Version = 1;

    /// <summary>The whole probe sends at most this many commands.</summary>
    public const int CommandLimit = 120;

    /// <summary>
    /// Applications asked for by name. A five-byte name is a registered owner's prefix: a device that selects by
    /// prefix answers with the full name of its first application under that owner.
    /// </summary>
    public static IReadOnlyList<(string Id, string Aid)> Applications { get; } =
    [
        ("pkcs15", "A000000063504B43532D3135"),
        ("piv", "A000000308000010000100"),
        ("openpgp", "D27600012401"),
        ("gids", "A000000397425446590201"),
        ("idprime", "A000000018800000000662"),
        ("isd", "A000000151000000"),
        ("iasecc", "A000000077030C60000000FE00000500"),
        ("owner-gemalto", "A000000018"),
        ("owner-microsoft", "A000000397"),
        ("owner-pkcs15", "A000000063"),
        ("owner-globalplatform", "A000000151"),
    ];

    /// <summary>
    /// GET DATA objects that describe a device: the ePass2003 token information, the chip's production data,
    /// the card data of GlobalPlatform, an applet version.
    /// </summary>
    public static IReadOnlyList<string> DataObjects { get; } =
        ["00CA018600", "80CA018600", "00CA9F7F00", "80CA9F7F00", "00CA006600", "00CADF3000"];

    /// <summary>True for the commands the probe may send. Everything else never reaches a device.</summary>
    public static bool Allows(ReadOnlySpan<byte> apdu)
    {
        if (apdu.Length is < 5 or > 22) return false;
        var cla = apdu[0];
        var ins = apdu[1];
        if (cla == 0x00 && ins == 0xA4)
        {
            // SELECT by file identifier or by name, with or without the answer.
            if (apdu[2] is not (0x00 or 0x04) || apdu[3] is not (0x00 or 0x0C)) return false;
            int length = apdu[4];
            if (apdu[2] == 0 ? length != 2 : length is < 1 or > 16) return false;
            return (apdu.Length == 5 + length || apdu.Length == 6 + length);
        }
        if ((cla == 0x00 && ins is 0xB0 or 0xC0 or 0xCA) || (cla == 0x80 && ins == 0xCA)) return apdu.Length == 5;
        return false;
    }

    /// <summary>Runs the probe and returns the report: plain text, one fact per line.</summary>
    public static string Run(ICardTransport transport)
    {
        ArgumentNullException.ThrowIfNull(transport);
        var session = new Session(transport);
        // Keep each READ bound to the file selected by this probe, then release before reconnecting.
        TokenFamily? family;
        transport.BeginExclusive(required: true);
        try
        {
            var atr = transport.Atr is { Length: > 0 } bytes ? bytes : null;
            family = TokenRecognizer.Family(atr);
            session.Lines.Add("eSemnBun device probe " + Version.ToString(CultureInfo.InvariantCulture));
            session.Lines.Add("atr " + (atr is null ? "-" : Hex.Encode(TokenRecognizer.DiagnosticAtr(atr))));
            session.Lines.Add("family " + (family?.Id() ?? "-"));
            if (family != TokenFamily.CryptoMate64)
            {
                session.ReadDataObjects();
                session.ReadFileSystem();
                session.SelectApplications();
            }
            session.Summarize(atr, family);
        }
        finally { transport.EndExclusive(); }
        session.Lines.Add("# end");
        session.Lines.Add("commands " + session.Sent.ToString(CultureInfo.InvariantCulture));
        session.Lines.Add("power-cycle " + (family != TokenFamily.CryptoMate64 && transport.PowerCycle() ? "yes" : "no"));
        DiagnosticLog.Shared.Record("device.probe", ("family", DiagnosticValue.Code(family?.Id() ?? "unknown")),
            ("result", DiagnosticValue.Code(session.Result)), ("commands", DiagnosticValue.Int(session.Sent)));
        return string.Join("\n", session.Lines) + "\n";
    }

    private sealed record Answer(byte[] Data, int Status);

    private sealed class Session(ICardTransport transport)
    {
        public List<string> Lines { get; } = [];
        public int Sent { get; private set; }
        private readonly List<string> _applications = [];
        private string? _stopReason;
        private bool Stopped => _stopReason is not null;
        private bool _incomplete;
        public string Result => _stopReason ?? (_incomplete ? "incomplete" : "complete");

        // Summarize only previously observed statuses, never response data or reader-supplied names.
        public void Summarize(byte[]? atr, TokenFamily? family)
        {
            var match = atr is null ? "unavailable" : "unknown";
            if (family is not null && atr is not null)
            {
                var pattern = TokenRecognizer.Patterns.First(p => p.Family == family && p.Pattern.Matches(atr)).Pattern;
                match = pattern.Mask.ContainsAnyExcept((byte)0xFF) ? "masked" : "exact";
            }
            Lines.Add("# summary");
            Lines.Add("atr-match " + match);
            Lines.Add("token-signing " + (TokenRecognizer.SupportsSigning(atr) ? "experimental" : family is null ? "not-tested" : "unsupported"));
            Lines.Add("applications " + (_applications.Count == 0 ? "-" : string.Join(",", _applications)));
            Lines.Add("result " + Result);
        }

        /// <summary>One command and its answer. null when the probe has stopped.</summary>
        private Answer? Exchange(byte[] apdu)
        {
            if (Stopped) return null;
            if (!Allows(apdu)) return Stop("refused");
            if (Sent >= CommandLimit) return Stop("limit");
            Sent++;
            Lines.Add("> " + Hex.Encode(apdu));
            byte[]? answer;
            try { answer = transport.Transmit(apdu); }
            catch (Exception e) when (e is CardException or IOException or InvalidOperationException) { answer = null; }
            if (answer is null || answer.Length < 2) return Stop("no-answer");
            var status = answer[^2] << 8 | answer[^1];
            var data = answer[..^2];
            Lines.Add("< " + DiagnosticLog.StatusHex(status) + " [" + data.Length.ToString(CultureInfo.InvariantCulture) + "]");
            return new Answer(data, status);
        }

        private Answer? Stop(string reason)
        {
            Lines.Add("! " + reason.Replace('-', ' '));
            _stopReason = reason;
            return null;
        }

        /// <summary>A command with what ISO 7816-4 asks next: the corrected length (6Cxx), the rest (61xx).</summary>
        private Answer? Command(byte[] apdu)
        {
            if (Exchange(apdu) is not { } answer) return null;
            if (answer.Status >> 8 == 0x6C && apdu.Length == 5)
            {
                if (Exchange([.. apdu.AsSpan(0, 4), (byte)(answer.Status & 0xFF)]) is not { } again) return null;
                answer = again;
            }
            var rounds = 0;
            while (answer.Status >> 8 == 0x61 && rounds < 8)
            {
                if (Exchange([0x00, 0xC0, 0x00, 0x00, (byte)(answer.Status & 0xFF)]) is not { } more) return null;
                answer = new Answer([.. answer.Data, .. more.Data], more.Status);
                rounds++;
            }
            if (answer.Status >> 8 == 0x61) _incomplete = true;
            return answer;
        }

        private static bool Selected(int status) => status == 0x9000 || status >> 8 == 0x62;

        public void ReadDataObjects()
        {
            Lines.Add("# data objects");
            foreach (var item in DataObjects)
            {
                if (Command(Hex.Decode(item)) is not { } answer) return;
                if (answer.Data.Length == 0) continue;
                // Token information and production data can contain serials, even in untagged replies.
                Lines.Add(item.EndsWith("9F7F00", StringComparison.Ordinal) || item.EndsWith("018600", StringComparison.Ordinal)
                    ? "= raw[" + answer.Data.Length.ToString(CultureInfo.InvariantCulture) + "]*"
                    : "= " + Mask(answer.Data, Mode.Control));
            }
        }

        /// <summary>
        /// SELECT by file identifier: first with the file's description, then without it for a device that
        /// refuses the first form. A file that is not there (6A82) is not asked for twice.
        /// </summary>
        private bool Select(ReadOnlySpan<byte> file)
        {
            if (Command([0x00, 0xA4, 0x00, 0x00, 0x02, .. file, 0x00]) is not { } answer) return false;
            if (answer.Data.Length > 0) Lines.Add("= " + Mask(answer.Data, Mode.Control));
            if (Selected(answer.Status)) return true;
            if (answer.Status == 0x6A82) return false;
            return Command([0x00, 0xA4, 0x00, 0x0C, 0x02, .. file]) is { } plain && Selected(plain.Status);
        }

        /// <summary>The selected file's content, at most 1024 bytes, printed once through the mask.</summary>
        private byte[] Read()
        {
            var content = new List<byte>();
            while (content.Count < 1024)
            {
                if (Command([0x00, 0xB0, (byte)(content.Count >> 8), (byte)(content.Count & 0xFF), 0x80]) is not { } answer) break;
                if (answer.Status != 0x9000 && answer.Status >> 8 != 0x62) break;
                content.AddRange(answer.Data);
                if (answer.Data.Length < 0x80) break;
            }
            var bytes = content.ToArray();
            if (bytes.Length > 0) Lines.Add("= " + Mask(bytes, Mode.Content));
            return bytes;
        }

        /// <summary>
        /// The master file, the application list, and the PKCS#15 directory with every directory file its object
        /// directory names. Certificates, keys and data objects themselves are not read.
        /// </summary>
        public void ReadFileSystem()
        {
            Lines.Add("# files");
            byte[] master = [0x3F, 0x00], directory = [0x50, 0x15];
            if (!Select(master)) return;
            if (Select([0x2F, 0x00])) Read();
            if (Stopped || !Select(master) || !Select(directory)) return;
            IReadOnlyList<byte[]> paths = [];
            if (Select([0x50, 0x31])) paths = Paths(Read());
            if (!Stopped && Select(master) && Select(directory) && Select([0x50, 0x32])) Read();
            var seen = new HashSet<string> { "3F0050155031", "3F0050155032" };
            foreach (var path in paths.Take(12))
            {
                if (Stopped) break;
                byte[] absolute = path.Length >= 2 && path[0] == 0x3F && path[1] == 0x00 ? path : [.. master, .. directory, .. path];
                if (absolute.Length is < 4 or > 10 || !seen.Add(Hex.Encode(absolute))) continue;
                var reached = true;
                for (var index = 0; index < absolute.Length && reached; index += 2)
                    reached = Select(absolute.AsSpan(index, 2));
                if (reached) Read();
            }
        }

        public void SelectApplications()
        {
            Lines.Add("# applications");
            foreach (var (id, aid) in Applications)
            {
                var name = Hex.Decode(aid);
                if (Command([0x00, 0xA4, 0x04, 0x00, (byte)name.Length, .. name, 0x00]) is not { } answer) return;
                _applications.Add(id + ":" + DiagnosticLog.StatusHex(answer.Status));
                if (answer.Data.Length > 0) Lines.Add("= " + Mask(answer.Data, Mode.Control));
            }
        }
    }

    // MARK: - Mask

    public enum Mode
    {
        /// <summary>What SELECT and GET DATA return: descriptions of files and of the device.</summary>
        Control,
        /// <summary>What a file holds.</summary>
        Content,
    }

    /// <summary><c>Children</c> is null for a primitive value, or a constructed one that is not made of well-formed objects.</summary>
    private sealed record Node(byte[] Tag, byte[] Value, List<Node>? Children);

    /// <summary>
    /// The layout of <paramref name="data"/> with values kept only where they cannot name a person.
    /// <para>
    /// <c>tag[length]=HEX</c> is a kept value, <c>tag[length]*</c> a hidden one, <c>tag[length]{…}</c> a constructed
    /// one, <c>pad[n]</c> filler at the end of a file. Text of any kind is always hidden. In a file's content a value
    /// is kept only when it is a flag, a small number, an object identifier, a short path or an application name. In
    /// a description the values of a file's or the device's own tags stay when they are short; the tags that carry a
    /// holder's data (application class) do not. A kept value that spells five letters in a row is hidden all the
    /// same. Bytes that are not BER-TLV are counted (<c>opaque[n]</c>) for a file and shown up to 64 bytes
    /// (<c>raw[n]=…</c>) for a description.
    /// </para>
    /// </summary>
    public static string Mask(ReadOnlySpan<byte> data, Mode mode)
    {
        var bytes = data.ToArray();
        var count = bytes.Length.ToString(CultureInfo.InvariantCulture);
        if (Parse(bytes, 0, bytes.Length, 0, true) is not { } parsed)
        {
            if (mode == Mode.Content) return "opaque[" + count + "]";
            var shown = bytes.AsSpan(0, Math.Min(64, bytes.Length));
            if (SpellsText(shown, 5)) return "raw[" + count + "]*";
            return "raw[" + count + "]=" + Hex.Encode(shown) + (bytes.Length > 64 ? "+" : "");
        }
        var parts = parsed.Nodes.Select(node => Text(node, mode)).ToList();
        if (parsed.Padding > 0) parts.Add("pad[" + parsed.Padding.ToString(CultureInfo.InvariantCulture) + "]");
        return string.Join(" ", parts);
    }

    private static string Text(Node node, Mode mode)
    {
        var head = Hex.Encode(node.Tag) + "[" + node.Value.Length.ToString(CultureInfo.InvariantCulture) + "]";
        if (node.Children is { } children) return head + "{" + string.Join(" ", children.Select(child => Text(child, mode))) + "}";
        return Keeps(node, mode) ? head + "=" + Hex.Encode(node.Value) : head + "*";
    }

    private static bool Keeps(Node node, Mode mode)
    {
        var count = node.Value.Length;
        int first = node.Tag[0];
        int? single = node.Tag.Length == 1 ? first : null;
        // An application's name is never text about a person, whatever its bytes spell ("PKCS-15").
        if (single is 0x4F or 0x84) return count <= 16;
        bool kept;
        if (mode == Mode.Control)
        {
            kept = (first & 0xC0) switch
            {
                0x00 => single is 0x01 or 0x02 or 0x03 or 0x04 or 0x05 or 0x06 or 0x0A && count <= 16,
                0x40 => single == 0x51 && count <= 8,   // a path; names, dates and numbers of a holder live here
                0x80 => count <= 16,                     // what describes a file or the device
                _ => count <= 8,                         // a maker's own short values: versions, flags
            };
        }
        else
        {
            if (single is not { } tag) return false;
            kept = tag switch
            {
                0x01 or 0x02 or 0x03 or 0x05 or 0x0A => count <= 4,
                0x06 => count <= 32,
                0x04 or 0x51 => count <= 8,
                _ => (tag & 0xE0) == 0x80 && count <= 2,
            };
        }
        if (single == 0x06) return kept;
        return kept && !SpellsText(node.Value, mode == Mode.Content ? 3 : 5);
    }

    /// <summary>
    /// Letters or spaces in a row: a value that may be a word is hidden even where its tag is kept. Three are
    /// enough in a file's content, five in a description (versions and names of chips are short codes).
    /// </summary>
    internal static bool SpellsText(ReadOnlySpan<byte> bytes, int letters)
    {
        var run = 0;
        foreach (var b in bytes)
        {
            run = b is >= 0x41 and <= 0x5A or >= 0x61 and <= 0x7A or 0x20 ? run + 1 : 0;
            if (run >= letters) return true;
        }
        return false;
    }

    private static (List<Node> Nodes, int Padding)? Parse(byte[] bytes, int start, int end, int depth, bool padding)
    {
        var nodes = new List<Node>();
        var position = start;
        while (position < end)
        {
            var first = bytes[position];
            if (first is 0x00 or 0xFF)
            {
                if (!padding) return null;
                for (var index = position; index < end; index++)
                    if (bytes[index] != first) return null;
                return (nodes, end - position);
            }
            var tagStart = position;
            position++;
            if ((first & 0x1F) == 0x1F)
            {
                do
                {
                    if (position >= end || position - tagStart >= 3) return null;
                    position++;
                } while ((bytes[position - 1] & 0x80) != 0);
            }
            var tag = bytes[tagStart..position];
            if (position >= end) return null;
            int length = bytes[position];
            position++;
            if (length == 0x81)
            {
                if (position >= end) return null;
                length = bytes[position];
                position++;
            }
            else if (length == 0x82)
            {
                if (position + 1 >= end) return null;
                length = bytes[position] << 8 | bytes[position + 1];
                position += 2;
            }
            else if (length >= 0x80)
            {
                return null;
            }
            if (length > end - position) return null;
            var valueStart = position;
            position += length;
            List<Node>? children = null;
            if ((first & 0x20) != 0 && depth < 8) children = Parse(bytes, valueStart, position, depth + 1, false)?.Nodes;
            nodes.Add(new Node(tag, bytes[valueStart..position], children));
        }
        return (nodes, 0);
    }

    /// <summary>Paths named by a PKCS#15 object directory: every OCTET STRING of 2, 4, 6 or 8 bytes in it.</summary>
    internal static IReadOnlyList<byte[]> Paths(byte[] content)
    {
        if (Parse(content, 0, content.Length, 0, true) is not { } parsed) return [];
        var found = new List<byte[]>();
        void Walk(List<Node> nodes)
        {
            foreach (var node in nodes)
            {
                if (node.Children is { } children) Walk(children);
                else if (node.Tag is [0x04] && node.Value.Length is >= 2 and <= 8 && node.Value.Length % 2 == 0 &&
                         !found.Any(other => other.AsSpan().SequenceEqual(node.Value)))
                    found.Add(node.Value);
            }
        }
        Walk(parsed.Nodes);
        return found;
    }
}
