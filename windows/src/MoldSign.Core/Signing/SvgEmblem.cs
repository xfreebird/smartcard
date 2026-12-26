using System.Globalization;
using System.Text;

namespace MoldSign.Core;

/// <summary>
/// Turns a simple SVG drawing into PDF drawing operators for the picture on the signature stamp.
/// Port of Swift <c>SVGEmblem</c>; spec/pdf/stamp-vectors.json holds what every core must print.
///
/// Supported: <c>svg</c>, <c>g</c>, <c>path</c> (every path command, arcs included), <c>rect</c>, <c>circle</c>,
/// <c>ellipse</c>, <c>line</c>, <c>polyline</c>, <c>polygon</c>; <c>fill</c>, <c>stroke</c>, <c>stroke-width</c>,
/// <c>fill-rule</c>, line caps and joins, <c>transform</c>, given as attributes, in <c>style="…"</c> or by a
/// <c>&lt;style&gt;</c> block with class, element or id selectors.
/// Not supported, and refused instead of drawn wrong: text, embedded images, <c>use</c>, gradients and
/// patterns, clipping, masks and filters. Opacity is ignored (the shape is drawn solid) unless it is zero.
/// The parser is its own: it reads no external entities and resolves no references, so a hostile file can only fail.
/// </summary>
internal static class SvgEmblem
{
    /// <summary>Drawing operators for a box of <c>Width</c> x <c>Height</c> units with the origin at the bottom left.</summary>
    internal sealed record Form(string Content, double Width, double Height);

    internal const int MaximumInput = 512 * 1024;
    internal const int MaximumOutput = 2 * 1024 * 1024;
    private const int MaximumElements = 50_000;
    private const int MaximumDepth = 64;
    private const int MaximumPathSteps = 400_000;

    internal static CardException Failure() => new(CardErrorKind.Format, PdfSigningFailure.Emblem);

    private static readonly Lock s_cacheLock = new();
    private static Form? s_coatOfArms;
    private static readonly UTF8Encoding s_strictUtf8 = new(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true);

    /// <summary>The form for <paramref name="emblem"/>; null for no picture and for a logo, which is an image (<see cref="RasterEmblem"/>).</summary>
    internal static Form? FormFor(PdfStampEmblem emblem)
    {
        if (emblem.Kind is PdfStampEmblemKind.None or PdfStampEmblemKind.Raster) return null;
        if (emblem.SvgBytes is { } svg) return Convert(svg);
        lock (s_cacheLock) return s_coatOfArms ??= Convert(StampPdf.Resource("coat-of-arms.svg"));
    }

    internal static Form Convert(ReadOnlySpan<byte> svg)
    {
        if (svg.Length > MaximumInput) throw Failure();
        var bytes = svg.ToArray();
        try { s_strictUtf8.GetCharCount(bytes); }
        catch (DecoderFallbackException) { throw Failure(); }
        var root = Xml.Parse(bytes);
        if (root.Name != "svg") throw Failure();
        var box = Numbers(root.Attributes.GetValueOrDefault("viewBox", ""));
        if (box.Count != 4)
        {
            if (Length(root.Attributes.GetValueOrDefault("width")) is not { } width ||
                Length(root.Attributes.GetValueOrDefault("height")) is not { } height) throw Failure();
            box = [0, 0, width, height];
        }
        if (!(box[2] > 0) || !(box[3] > 0) || !box.All(value => double.IsFinite(value) && Math.Abs(value) < 1e7)) throw Failure();
        var renderer = new Renderer(Rules(root));
        renderer.Out.Append("1 0 0 -1 ").Append(Fmt(-box[0])).Append(' ').Append(Fmt(box[1] + box[3])).Append(" cm\n");
        renderer.Draw(root, new Style(), 0, isRoot: true);
        if (renderer.Shapes <= 0) throw Failure();
        return new Form(renderer.Out.ToString(), box[2], box[3]);
    }

    // MARK: - Numbers

    /// <summary>
    /// Whether a number read from a file is this whole number, however it was written ("4", "4.0", "+4.00", "0.4e1").
    /// Asked of whole numbers, where "the same" has one meaning: the value has no fraction and is that number.
    /// No tolerance: 4.0000001 is not 4. A value that is not finite is no whole number.
    /// </summary>
    internal static bool IsWhole(double value, long whole) =>
        double.IsInteger(value) && value >= -TwoToThe63rd && value < TwoToThe63rd && (long)value == whole;

    private const double TwoToThe63rd = 9223372036854775808.0;   // the first number past the whole numbers compared here

    /// <summary>
    /// At most <paramref name="decimals"/> decimals, no trailing zeros, never "-0". Written with integer arithmetic
    /// after one rounding step (floor(|value| * 10^decimals + 0.5)) so that every port prints the same digits.
    /// </summary>
    internal static string Fmt(double value, int decimals = 3)
    {
        if (!double.IsFinite(value) || !(Math.Abs(value) < 1e9)) return "0";
        long unit = 1;
        for (var index = 0; index < decimals; index++) unit *= 10;
        var total = (long)Math.Floor(Math.Abs(value) * unit + 0.5);
        if (total == 0) return "0";
        var text = (total / unit).ToString(CultureInfo.InvariantCulture);
        var fraction = total % unit;
        if (fraction != 0)
            text += "." + fraction.ToString(CultureInfo.InvariantCulture).PadLeft(decimals, '0').TrimEnd('0');
        return value < 0 ? "-" + text : text;
    }

    /// <summary>Every number in <paramref name="text"/>, as SVG writes them: "1.5.5" is 1.5 and .5, "10-5" is 10 and -5.</summary>
    internal static List<double> Numbers(string text)
    {
        var scanner = new NumberScanner(Encoding.UTF8.GetBytes(text));
        var numbers = new List<double>();
        while (scanner.Number() is { } value) numbers.Add(value);
        return numbers;
    }

    /// <summary>A length in user units; <c>px</c> or no unit as written, physical units at 96 per inch.</summary>
    internal static double? Length(string? text)
    {
        if (text is null) return null;
        var scanner = new NumberScanner(Encoding.UTF8.GetBytes(text));
        if (scanner.Number() is not { } value) return null;
        return TrimSpaces(Encoding.UTF8.GetString(scanner.Bytes, scanner.Position, scanner.Bytes.Length - scanner.Position)) switch
        {
            "" or "px" => value,
            "pt" => value * 96 / 72,
            "mm" => value * 96 / 25.4,
            "cm" => value * 96 / 2.54,
            "in" => value * 96,
            _ => null,
        };
    }

    // Swift's `.whitespaces`: the space separators and the tab, not the line ends.
    private static bool IsSpace(char value) => value == '\t' || CharUnicodeInfo.GetUnicodeCategory(value) == UnicodeCategory.SpaceSeparator;

    internal static string TrimSpaces(string text)
    {
        int start = 0, end = text.Length;
        while (start < end && IsSpace(text[start])) start++;
        while (end > start && IsSpace(text[end - 1])) end--;
        return text[start..end];
    }

    // Swift's `min` and `max`: with a value that is not a number, or two zeros of different sign, the first one stays.
    private static double Max(double first, double second) => second >= first ? second : first;
    private static double Min(double first, double second) => second < first ? second : first;

    /// <summary>A decimal number the way Swift's <c>Double(_:)</c> reads one: no spaces, nothing left over.</summary>
    private static double? ParseDouble(string text)
    {
        var body = text.Length > 0 && text[0] is '+' or '-' ? text[1..] : text;
        var negative = text.Length > 0 && text[0] == '-';
        switch (body.ToLowerInvariant())
        {
            case "inf" or "infinity": return negative ? double.NegativeInfinity : double.PositiveInfinity;
            case "nan": return double.NaN;
        }
        if (body.Length == 0 || body.Any(character => character is not (>= '0' and <= '9' or '.' or 'e' or 'E' or '+' or '-'))) return null;
        return double.TryParse(text, NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint | NumberStyles.AllowExponent,
            CultureInfo.InvariantCulture, out var value) ? value : null;
    }

    internal sealed class NumberScanner(byte[] bytes)
    {
        public byte[] Bytes { get; } = bytes;
        public int Position { get; private set; }

        private void SkipSeparators()
        {
            while (Position < Bytes.Length && Bytes[Position] is 0x20 or 0x09 or 0x0A or 0x0D or (byte)',') Position++;
        }

        private bool Digit(int at) => at < Bytes.Length && Bytes[at] is >= (byte)'0' and <= (byte)'9';

        public double? Number()
        {
            SkipSeparators();
            var start = Position;
            if (Position < Bytes.Length && Bytes[Position] is (byte)'-' or (byte)'+') Position++;
            var digits = 0;
            while (Digit(Position)) { Position++; digits++; }
            if (Position < Bytes.Length && Bytes[Position] == (byte)'.')
            {
                Position++;
                while (Digit(Position)) { Position++; digits++; }
            }
            if (digits == 0) { Position = start; return null; }
            if (Position < Bytes.Length && Bytes[Position] is (byte)'e' or (byte)'E')
            {
                var exponent = Position + 1;
                if (exponent < Bytes.Length && Bytes[exponent] is (byte)'-' or (byte)'+') exponent++;
                if (Digit(exponent))
                {
                    while (Digit(exponent)) exponent++;
                    Position = exponent;
                }
            }
            // Older CLR parsers report overflow as a parse failure. Refuse it as an unsupported drawing.
            if (!double.TryParse(Encoding.ASCII.GetString(Bytes, start, Position - start),
                    NumberStyles.AllowLeadingSign | NumberStyles.AllowDecimalPoint | NumberStyles.AllowExponent,
                    CultureInfo.InvariantCulture, out var number)) throw Failure();
            return number;
        }

        /// <summary>One arc flag: a single 0 or 1, which may touch the next number.</summary>
        public bool? Flag()
        {
            SkipSeparators();
            if (Position >= Bytes.Length || Bytes[Position] is not ((byte)'0' or (byte)'1')) return null;
            return Bytes[Position++] == (byte)'1';
        }

        public byte? Command()
        {
            SkipSeparators();
            if (Position >= Bytes.Length) return null;
            var value = Bytes[Position];
            if (value is not (>= (byte)'A' and <= (byte)'Z' or >= (byte)'a' and <= (byte)'z') || value is (byte)'e' or (byte)'E') return null;
            Position++;
            return value;
        }

        public bool AtEnd
        {
            get
            {
                var at = Position;
                while (at < Bytes.Length && Bytes[at] is 0x20 or 0x09 or 0x0A or 0x0D or (byte)',') at++;
                return at >= Bytes.Length;
            }
        }
    }

    // MARK: - Style

    private readonly record struct Style()
    {
        public string Fill { get; init; } = "black";
        public string Stroke { get; init; } = "none";
        public string StrokeWidth { get; init; } = "1";
        public string FillRule { get; init; } = "nonzero";
        public string LineCap { get; init; } = "butt";
        public string LineJoin { get; init; } = "miter";
        public string MiterLimit { get; init; } = "4";
        public bool Hidden { get; init; }
    }

    /// <summary>The CSS color names, each followed by its hex value. Shared with the other ports: spec/pdf/stamp-vectors.json.</summary>
    private static readonly Dictionary<string, string> s_namedColors = NamedColors();

    private static Dictionary<string, string> NamedColors()
    {
        const string list = """
            aliceblue f0f8ff antiquewhite faebd7 aqua 00ffff aquamarine 7fffd4 azure f0ffff beige f5f5dc
            bisque ffe4c4 black 000000 blanchedalmond ffebcd blue 0000ff blueviolet 8a2be2 brown a52a2a
            burlywood deb887 cadetblue 5f9ea0 chartreuse 7fff00 chocolate d2691e coral ff7f50 cornflowerblue 6495ed
            cornsilk fff8dc crimson dc143c cyan 00ffff darkblue 00008b darkcyan 008b8b darkgoldenrod b8860b
            darkgray a9a9a9 darkgreen 006400 darkgrey a9a9a9 darkkhaki bdb76b darkmagenta 8b008b darkolivegreen 556b2f
            darkorange ff8c00 darkorchid 9932cc darkred 8b0000 darksalmon e9967a darkseagreen 8fbc8f darkslateblue 483d8b
            darkslategray 2f4f4f darkslategrey 2f4f4f darkturquoise 00ced1 darkviolet 9400d3 deeppink ff1493 deepskyblue 00bfff
            dimgray 696969 dimgrey 696969 dodgerblue 1e90ff firebrick b22222 floralwhite fffaf0 forestgreen 228b22
            fuchsia ff00ff gainsboro dcdcdc ghostwhite f8f8ff gold ffd700 goldenrod daa520 gray 808080
            green 008000 greenyellow adff2f grey 808080 honeydew f0fff0 hotpink ff69b4 indianred cd5c5c
            indigo 4b0082 ivory fffff0 khaki f0e68c lavender e6e6fa lavenderblush fff0f5 lawngreen 7cfc00
            lemonchiffon fffacd lightblue add8e6 lightcoral f08080 lightcyan e0ffff lightgoldenrodyellow fafad2 lightgray d3d3d3
            lightgreen 90ee90 lightgrey d3d3d3 lightpink ffb6c1 lightsalmon ffa07a lightseagreen 20b2aa lightskyblue 87cefa
            lightslategray 778899 lightslategrey 778899 lightsteelblue b0c4de lightyellow ffffe0 lime 00ff00 limegreen 32cd32
            linen faf0e6 magenta ff00ff maroon 800000 mediumaquamarine 66cdaa mediumblue 0000cd mediumorchid ba55d3
            mediumpurple 9370db mediumseagreen 3cb371 mediumslateblue 7b68ee mediumspringgreen 00fa9a mediumturquoise 48d1cc mediumvioletred c71585
            midnightblue 191970 mintcream f5fffa mistyrose ffe4e1 moccasin ffe4b5 navajowhite ffdead navy 000080
            oldlace fdf5e6 olive 808000 olivedrab 6b8e23 orange ffa500 orangered ff4500 orchid da70d6
            palegoldenrod eee8aa palegreen 98fb98 paleturquoise afeeee palevioletred db7093 papayawhip ffefd5 peachpuff ffdab9
            peru cd853f pink ffc0cb plum dda0dd powderblue b0e0e6 purple 800080 rebeccapurple 663399
            red ff0000 rosybrown bc8f8f royalblue 4169e1 saddlebrown 8b4513 salmon fa8072 sandybrown f4a460
            seagreen 2e8b57 seashell fff5ee sienna a0522d silver c0c0c0 skyblue 87ceeb slateblue 6a5acd
            slategray 708090 slategrey 708090 snow fffafa springgreen 00ff7f steelblue 4682b4 tan d2b48c
            teal 008080 thistle d8bfd8 tomato ff6347 turquoise 40e0d0 violet ee82ee wheat f5deb3
            white ffffff whitesmoke f5f5f5 yellow ffff00 yellowgreen 9acd32
            """;
        var words = list.Split([' ', '\n', '\r'], StringSplitOptions.RemoveEmptyEntries);
        var table = new Dictionary<string, string>(StringComparer.Ordinal);
        for (var index = 0; index + 1 < words.Length; index += 2) table[words[index]] = words[index + 1];
        return table;
    }

    /// <summary>Red, green and blue from 0 to 1; null for "none". Anything that is not a plain color is refused.</summary>
    internal static (double Red, double Green, double Blue)? Color(string text)
    {
        var value = TrimSpaces(text).ToLowerInvariant();
        if (value is "none" or "transparent") return null;
        if (value == "currentcolor") return (0, 0, 0);
        if (value.StartsWith('#'))
        {
            var bytes = Encoding.UTF8.GetBytes(value);
            var digits = bytes.Skip(1).Select(PdfParser.HexValue).OfType<byte>().ToArray();
            if (digits.Length == 3 && bytes.Length == 4)
                return (digits[0] * 17 / 255.0, digits[1] * 17 / 255.0, digits[2] * 17 / 255.0);
            if (digits.Length == 6 && bytes.Length == 7)
                return ((digits[0] << 4 | digits[1]) / 255.0, (digits[2] << 4 | digits[3]) / 255.0, (digits[4] << 4 | digits[5]) / 255.0);
            throw Failure();
        }
        if (value.StartsWith("rgb(", StringComparison.Ordinal) && value.EndsWith(')'))
        {
            var parts = value[4..^1].Split(',', StringSplitOptions.RemoveEmptyEntries).Select(TrimSpaces).ToArray();
            if (parts.Length != 3) throw Failure();
            var channels = new List<double>(3);
            foreach (var part in parts)
            {
                var percent = part.EndsWith('%');
                if (ParseDouble(percent ? part[..^1] : part) is not { } channel) continue;
                channels.Add(percent ? Min(Max(channel, 0), 100) / 100 : Min(Max(channel, 0), 255) / 255);
            }
            if (channels.Count != 3) throw Failure();
            return (channels[0], channels[1], channels[2]);
        }
        if (!s_namedColors.TryGetValue(value, out var named)) throw Failure();
        return Color("#" + named);
    }

    private sealed record Rule(string? Element, string? ClassName, string? Id, List<(string Name, string Value)> Declarations)
    {
        public int Rank => Id is not null ? 2 : ClassName is not null ? 1 : 0;
    }

    private static List<(string Name, string Value)> Declarations(string text)
    {
        var declarations = new List<(string, string)>();
        foreach (var part in text.Split(';', StringSplitOptions.RemoveEmptyEntries))
        {
            var colon = part.IndexOf(':');
            if (colon < 0) continue;
            var name = part[..colon].Trim().ToLowerInvariant();
            if (name.Length != 0) declarations.Add((name, part[(colon + 1)..].Trim()));
        }
        return declarations;
    }

    /// <summary>
    /// The style sheet without its comments. The result is that of taking out the first comment and looking
    /// again from the start, until none is left; done in one pass, so that a sheet made of comments costs no more
    /// than its length. Text on both sides of a comment can form the start of a new one: "/" + "*".
    /// </summary>
    internal static string WithoutComments(string sheet)
    {
        var kept = new StringBuilder(sheet.Length);
        var at = 0;
        while (true)
        {
            int open;
            if (kept.Length > 0 && kept[^1] == '/' && at < sheet.Length && sheet[at] == '*')
            {
                // The comment starts with the last character kept.
                var end = sheet.IndexOf("*/", at + 1, StringComparison.Ordinal);
                if (end < 0) break;
                kept.Length--;
                at = end + 2;
                continue;
            }
            open = sheet.IndexOf("/*", at, StringComparison.Ordinal);
            if (open < 0) break;
            var close = sheet.IndexOf("*/", open + 2, StringComparison.Ordinal);
            if (close < 0) break;
            kept.Append(sheet, at, open - at);
            at = close + 2;
        }
        return kept.Append(sheet, at, sheet.Length - at).ToString();
    }

    private static List<Rule> Rules(Xml.Node root)
    {
        var sheets = new List<string>();
        void Collect(Xml.Node node, int depth)
        {
            if (depth >= MaximumDepth) return;
            if (node.Name == "style") sheets.Add(node.Text.ToString());
            foreach (var child in node.Children) Collect(child, depth + 1);
        }
        Collect(root, 0);
        var rules = new List<Rule>();
        foreach (var sheet in sheets)
        {
            foreach (var block in WithoutComments(sheet).Split('}', StringSplitOptions.RemoveEmptyEntries))
            {
                var brace = block.IndexOf('{');
                if (brace < 0) continue;
                var body = Declarations(block[(brace + 1)..]);
                foreach (var selector in block[..brace].Split(',', StringSplitOptions.RemoveEmptyEntries))
                {
                    var name = selector.Trim();
                    if (name.Length == 0 || name.Contains(' ') || name.Contains('>') || name.Contains(':') || name.Contains('[')) continue;
                    if (name.StartsWith('#')) rules.Add(new Rule(null, null, name[1..], body));
                    else if (name.IndexOf('.') is var dot and >= 0)
                        rules.Add(new Rule(dot == 0 ? null : name[..dot], name[(dot + 1)..], null, body));
                    else rules.Add(new Rule(name, null, null, body));
                }
            }
        }
        // Element rules, then class rules, then id rules; inside each group in the order they were written.
        return [.. rules.Select((rule, offset) => (rule, offset)).OrderBy(item => item.rule.Rank).ThenBy(item => item.offset).Select(item => item.rule)];
    }

    // MARK: - Drawing

    private sealed class Renderer(List<Rule> rules)
    {
        public StringBuilder Out { get; } = new();
        public int Shapes { get; private set; }
        private int _elements;

        /// <summary>Presentation attributes, then style rules, then the element's own <c>style</c>.</summary>
        private Dictionary<string, string> Resolved(Xml.Node node)
        {
            var properties = new Dictionary<string, string>(node.Attributes, StringComparer.Ordinal);
            var classes = node.Attributes.GetValueOrDefault("class", "").Split(' ', StringSplitOptions.RemoveEmptyEntries);
            foreach (var rule in rules)
            {
                if (rule.Element is { } element && element != node.Name) continue;
                if (rule.ClassName is { } name && !classes.Contains(name)) continue;
                if (rule.Id is { } id && id != node.Attributes.GetValueOrDefault("id")) continue;
                foreach (var (property, value) in rule.Declarations) properties[property] = value;
            }
            foreach (var (property, value) in Declarations(node.Attributes.GetValueOrDefault("style", ""))) properties[property] = value;
            return properties;
        }

        public void Draw(Xml.Node node, Style inherited, int depth, bool isRoot = false)
        {
            _elements++;
            if (depth >= MaximumDepth || _elements > MaximumElements || Out.Length > MaximumOutput) throw Failure();
            var properties = Resolved(node);
            foreach (var name in (ReadOnlySpan<string>)["clip-path", "mask", "filter"])
                if (properties.TryGetValue(name, out var value) && TrimSpaces(value) != "none") throw Failure();
            if (properties.TryGetValue("display", out var display) && TrimSpaces(display) == "none") return;
            var style = inherited;
            string? Own(string name) =>
                properties.TryGetValue(name, out var value) && TrimSpaces(value) is var trimmed && trimmed != "inherit" && trimmed.Length != 0 ? trimmed : null;
            if (Own("fill") is { } fillValue) style = style with { Fill = fillValue };
            if (Own("stroke") is { } strokeValue) style = style with { Stroke = strokeValue };
            if (Own("stroke-width") is { } widthValue) style = style with { StrokeWidth = widthValue };
            if (Own("fill-rule") is { } ruleValue) style = style with { FillRule = ruleValue };
            if (Own("stroke-linecap") is { } capValue) style = style with { LineCap = capValue };
            if (Own("stroke-linejoin") is { } joinValue) style = style with { LineJoin = joinValue };
            if (Own("stroke-miterlimit") is { } limitValue) style = style with { MiterLimit = limitValue };
            if (Own("visibility") is { } visibility) style = style with { Hidden = visibility != "visible" };

            switch (node.Name)
            {
                case "svg" when !isRoot:
                    throw Failure();   // a drawing inside the drawing has its own coordinates
                case "svg" or "g" or "a":
                    var group = isRoot ? null : Transform(properties.GetValueOrDefault("transform"));
                    if (group is not null) Out.Append("q ").Append(group).Append(" cm\n");
                    foreach (var child in node.Children) Draw(child, style, depth + 1);
                    if (group is not null) Out.Append("Q\n");
                    return;
                case "switch":
                    // Illustrator wraps the drawing in a switch beside a foreignObject for its own use.
                    if (node.Children.FirstOrDefault(child => child.Name != "foreignObject") is { } chosen) Draw(chosen, style, depth + 1);
                    return;
                case "defs" or "title" or "desc" or "metadata" or "style" or "namedview" or "linearGradient" or "radialGradient"
                    or "pattern" or "clipPath" or "mask" or "filter" or "symbol" or "marker":
                    return;
                case "path" or "rect" or "circle" or "ellipse" or "line" or "polyline" or "polygon":
                    break;
                default:
                    throw Failure();   // text, image, use, foreignObject and anything unknown
            }

            double? Size(string name) => Length(properties.GetValueOrDefault(name));
            var path = new Path();
            switch (node.Name)
            {
                case "path":
                    path.Add(properties.GetValueOrDefault("d", ""));
                    break;
                case "rect":
                    if (Size("width") is not { } width || Size("height") is not { } height || !(width >= 0) || !(height >= 0)) throw Failure();
                    double? rx = Size("rx"), ry = Size("ry");
                    rx ??= ry;
                    ry ??= rx;
                    path.Rectangle(Size("x") ?? 0, Size("y") ?? 0, width, height, Min(Max(rx ?? 0, 0), width / 2), Min(Max(ry ?? 0, 0), height / 2));
                    break;
                case "circle":
                    if (Size("r") is not { } radius || !(radius >= 0)) throw Failure();
                    path.Ellipse(Size("cx") ?? 0, Size("cy") ?? 0, radius, radius);
                    break;
                case "ellipse":
                    if (Size("rx") is not { } radiusX || Size("ry") is not { } radiusY || !(radiusX >= 0) || !(radiusY >= 0)) throw Failure();
                    path.Ellipse(Size("cx") ?? 0, Size("cy") ?? 0, radiusX, radiusY);
                    break;
                case "line":
                    path.Move(Size("x1") ?? 0, Size("y1") ?? 0);
                    path.Line(Size("x2") ?? 0, Size("y2") ?? 0);
                    style = style with { Fill = "none" };
                    break;
                default:
                    var points = Numbers(properties.GetValueOrDefault("points", ""));
                    if (points.Count < 4 || points.Count % 2 != 0) throw Failure();
                    path.Move(points[0], points[1]);
                    for (var index = 2; index < points.Count; index += 2) path.Line(points[index], points[index + 1]);
                    if (node.Name == "polygon") path.Close();
                    break;
            }
            bool Invisible(string name) => Numbers(properties.GetValueOrDefault(name, "1")) is [var first, ..] && first == 0;
            var fill = style.Hidden || Invisible("opacity") || Invisible("fill-opacity") ? null : Color(style.Fill);
            var strokeWidth = Length(style.StrokeWidth) ?? 1;
            var stroke = style.Hidden || Invisible("opacity") || Invisible("stroke-opacity") || strokeWidth <= 0 ? null : Color(style.Stroke);
            if (path.Operators.Length == 0 || (fill is null && stroke is null)) return;
            Shapes++;
            var matrix = Transform(properties.GetValueOrDefault("transform"));
            Out.Append("q\n");
            if (matrix is not null) Out.Append(matrix).Append(" cm\n");
            if (fill is { } paint) Out.Append(Fmt(paint.Red)).Append(' ').Append(Fmt(paint.Green)).Append(' ').Append(Fmt(paint.Blue)).Append(" rg\n");
            if (stroke is { } line)
            {
                Out.Append(Fmt(line.Red)).Append(' ').Append(Fmt(line.Green)).Append(' ').Append(Fmt(line.Blue)).Append(" RG ").Append(Fmt(strokeWidth)).Append(" w\n");
                var cap = TrimSpaces(style.LineCap) switch { "round" => 1, "square" => 2, _ => 0 };
                var join = TrimSpaces(style.LineJoin) switch { "round" => 1, "bevel" => 2, _ => 0 };
                if (cap != 0) Out.Append(cap).Append(" J\n");
                if (join != 0) Out.Append(join).Append(" j\n");
                // The limit is written unless it is 4, the value an SVG drawing has when it names none.
                if (Numbers(style.MiterLimit) is [var limit, ..] && limit >= 1 && !IsWhole(limit, 4)) Out.Append(Fmt(limit)).Append(" M\n");
            }
            Out.Append(path.Operators);
            var evenOdd = TrimSpaces(style.FillRule) == "evenodd";
            Out.Append((fill is not null, stroke is not null) switch
            {
                (true, true) => evenOdd ? "B*\n" : "B\n",
                (true, false) => evenOdd ? "f*\n" : "f\n",
                _ => "S\n",
            });
            Out.Append("Q\n");
        }

        /// <summary>The <c>transform</c> attribute as the six numbers of one PDF matrix, or null without one.</summary>
        private static string? Transform(string? text)
        {
            if (text is null || text.Trim().Length == 0) return null;
            double a = 1, b = 0, c = 0, d = 1, e = 0, f = 0;
            void Multiply(double m0, double m1, double m2, double m3, double m4, double m5) =>
                (a, b, c, d, e, f) = (a * m0 + c * m1, b * m0 + d * m1, a * m2 + c * m3, b * m2 + d * m3, a * m4 + c * m5 + e, b * m4 + d * m5 + f);
            var rest = text;
            while (rest.IndexOf('(') is var open and >= 0)
            {
                var close = rest.IndexOf(')', open);
                if (close < 0) throw Failure();
                var name = rest[..open].Trim(' ', ',', '\t', '\r', '\n');
                var values = Numbers(rest[(open + 1)..close]);
                rest = rest[(close + 1)..];
                switch (name, values.Count)
                {
                    case ("matrix", 6): Multiply(values[0], values[1], values[2], values[3], values[4], values[5]); break;
                    case ("translate", 1): Multiply(1, 0, 0, 1, values[0], 0); break;
                    case ("translate", 2): Multiply(1, 0, 0, 1, values[0], values[1]); break;
                    case ("scale", 1): Multiply(values[0], 0, 0, values[0], 0, 0); break;
                    case ("scale", 2): Multiply(values[0], 0, 0, values[1], 0, 0); break;
                    case ("rotate", 1) or ("rotate", 3):
                        var angle = values[0] * Math.PI / 180;
                        if (values.Count == 3) Multiply(1, 0, 0, 1, values[1], values[2]);
                        Multiply(Math.Cos(angle), Math.Sin(angle), -Math.Sin(angle), Math.Cos(angle), 0, 0);
                        if (values.Count == 3) Multiply(1, 0, 0, 1, -values[1], -values[2]);
                        break;
                    case ("skewX", 1): Multiply(1, 0, Math.Tan(values[0] * Math.PI / 180), 1, 0, 0); break;
                    case ("skewY", 1): Multiply(1, Math.Tan(values[0] * Math.PI / 180), 0, 1, 0, 0); break;
                    default: throw Failure();
                }
            }
            if (rest.Trim().Length != 0) throw Failure();
            if (!double.IsFinite(a) || !double.IsFinite(b) || !double.IsFinite(c) || !double.IsFinite(d) || !double.IsFinite(e) || !double.IsFinite(f)) throw Failure();
            // Six decimals for the scale part: three would distort small drawings.
            return $"{Fmt(a, 6)} {Fmt(b, 6)} {Fmt(c, 6)} {Fmt(d, 6)} {Fmt(e)} {Fmt(f)}";
        }
    }

    /// <summary>Path construction operators. Curves other than cubic Béziers are converted to them.</summary>
    internal sealed class Path
    {
        public StringBuilder Operators { get; } = new();
        private (double X, double Y) _current;
        private (double X, double Y) _start;
        /// <summary>Second control point of the last cubic, or the control point of the last quadratic.</summary>
        private (double X, double Y)? _control;
        private bool _controlIsCubic;

        public void Move(double x, double y)
        {
            Operators.Append(Fmt(x)).Append(' ').Append(Fmt(y)).Append(" m\n");
            _current = (x, y); _start = (x, y); _control = null;
        }

        public void Line(double x, double y)
        {
            Operators.Append(Fmt(x)).Append(' ').Append(Fmt(y)).Append(" l\n");
            _current = (x, y); _control = null;
        }

        public void Cubic(double x1, double y1, double x2, double y2, double x, double y)
        {
            Operators.Append(Fmt(x1)).Append(' ').Append(Fmt(y1)).Append(' ').Append(Fmt(x2)).Append(' ').Append(Fmt(y2)).Append(' ')
                .Append(Fmt(x)).Append(' ').Append(Fmt(y)).Append(" c\n");
            _current = (x, y); _control = (x2, y2); _controlIsCubic = true;
        }

        public void Quadratic(double x1, double y1, double x, double y)
        {
            var from = _current;
            Cubic(from.X + 2 * (x1 - from.X) / 3, from.Y + 2 * (y1 - from.Y) / 3, x + 2 * (x1 - x) / 3, y + 2 * (y1 - y) / 3, x, y);
            _control = (x1, y1); _controlIsCubic = false;
        }

        public void Close()
        {
            Operators.Append("h\n");
            _current = _start; _control = null;
        }

        public void Rectangle(double x, double y, double width, double height, double rx, double ry)
        {
            if (!(width > 0) || !(height > 0)) return;
            if (!(rx > 0) || !(ry > 0))
            {
                Move(x, y); Line(x + width, y); Line(x + width, y + height); Line(x, y + height); Close();
                return;
            }
            double kx = rx * 0.5522847498, ky = ry * 0.5522847498;
            Move(x + rx, y);
            Line(x + width - rx, y);
            Cubic(x + width - rx + kx, y, x + width, y + ry - ky, x + width, y + ry);
            Line(x + width, y + height - ry);
            Cubic(x + width, y + height - ry + ky, x + width - rx + kx, y + height, x + width - rx, y + height);
            Line(x + rx, y + height);
            Cubic(x + rx - kx, y + height, x, y + height - ry + ky, x, y + height - ry);
            Line(x, y + ry);
            Cubic(x, y + ry - ky, x + rx - kx, y, x + rx, y);
            Close();
        }

        public void Ellipse(double cx, double cy, double rx, double ry)
        {
            if (!(rx > 0) || !(ry > 0)) return;
            double kx = rx * 0.5522847498, ky = ry * 0.5522847498;
            Move(cx + rx, cy);
            Cubic(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry);
            Cubic(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy);
            Cubic(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry);
            Cubic(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy);
            Close();
        }

        /// <summary>
        /// The two points are one point: both coordinates the same numbers. No tolerance: an arc between two points
        /// a hair apart is still an arc. A coordinate that is not a number makes no point, so it equals nothing.
        /// </summary>
        private static bool IsSamePoint((double X, double Y) first, (double X, double Y) second) =>
            !double.IsNaN(first.X) && !double.IsNaN(first.Y) && first.Equals(second);

        /// <summary>An elliptical arc from the current point (SVG 1.1 appendix F.6), as cubic Béziers of at most 90 degrees.</summary>
        public void Arc(double radiusX, double radiusY, double rotation, bool large, bool sweep, double x, double y)
        {
            var from = _current;
            double rx = Math.Abs(radiusX), ry = Math.Abs(radiusY);
            // Appendix F.6.2: an arc without a radius is a line, and so is one that ends where it starts.
            if (!(rx > 0) || !(ry > 0) || IsSamePoint(from, (x, y))) { Line(x, y); return; }
            double phi = rotation * Math.PI / 180, cosPhi = Math.Cos(phi), sinPhi = Math.Sin(phi);
            double dx = (from.X - x) / 2, dy = (from.Y - y) / 2;
            double x1 = cosPhi * dx + sinPhi * dy, y1 = -sinPhi * dx + cosPhi * dy;
            var lambda = x1 * x1 / (rx * rx) + y1 * y1 / (ry * ry);
            if (lambda > 1) { rx *= Math.Sqrt(lambda); ry *= Math.Sqrt(lambda); }
            var numerator = rx * rx * ry * ry - rx * rx * y1 * y1 - ry * ry * x1 * x1;
            var denominator = rx * rx * y1 * y1 + ry * ry * x1 * x1;
            var factor = denominator == 0 ? 0 : Math.Sqrt(Max(0, numerator / denominator));
            if (large == sweep) factor = -factor;
            double cxp = factor * rx * y1 / ry, cyp = -factor * ry * x1 / rx;
            double cx = cosPhi * cxp - sinPhi * cyp + (from.X + x) / 2, cy = sinPhi * cxp + cosPhi * cyp + (from.Y + y) / 2;
            static double Angle(double ux, double uy, double vx, double vy) => Math.Atan2(ux * vy - uy * vx, ux * vx + uy * vy);
            var theta = Angle(1, 0, (x1 - cxp) / rx, (y1 - cyp) / ry);
            var delta = Angle((x1 - cxp) / rx, (y1 - cyp) / ry, (-x1 - cxp) / rx, (-y1 - cyp) / ry);
            if (!sweep && delta > 0) delta -= 2 * Math.PI;
            if (sweep && delta < 0) delta += 2 * Math.PI;
            // Coordinates that ran out of the number range leave no angle to divide.
            if (!double.IsFinite(delta)) throw Failure();
            var segments = Math.Max(1, (int)Math.Ceiling(Math.Abs(delta) / (Math.PI / 2)));
            var step = delta / segments;
            var handle = 4.0 / 3.0 * Math.Tan(step / 4);
            var angleNow = theta;
            (double X, double Y) Point(double angle, double ex, double ey)
            {
                double px = rx * (Math.Cos(angle) + ex), py = ry * (Math.Sin(angle) + ey);
                return (cosPhi * px - sinPhi * py + cx, sinPhi * px + cosPhi * py + cy);
            }
            for (var index = 0; index < segments; index++)
            {
                var next = angleNow + step;
                var first = Point(angleNow, -handle * Math.Sin(angleNow), handle * Math.Cos(angleNow));
                var second = Point(next, handle * Math.Sin(next), -handle * Math.Cos(next));
                // The last segment ends exactly where the arc was told to end.
                var end = index == segments - 1 ? (x, y) : Point(next, 0, 0);
                Cubic(first.X, first.Y, second.X, second.Y, end.Item1, end.Item2);
                angleNow = next;
            }
            _control = null;
        }

        public void Add(string data)
        {
            var scanner = new NumberScanner(Encoding.UTF8.GetBytes(data));
            byte command = 0;
            var steps = 0;
            var values = new double[6];
            void Take(int count)
            {
                for (var index = 0; index < count; index++)
                {
                    if (scanner.Number() is not { } value || !double.IsFinite(value)) throw Failure();
                    values[index] = value;
                }
            }
            while (!scanner.AtEnd)
            {
                if (++steps > MaximumPathSteps) throw Failure();
                if (scanner.Command() is { } next)
                {
                    command = next;
                    if (command is (byte)'Z' or (byte)'z') { Close(); continue; }
                }
                else if (command == (byte)'M') command = (byte)'L';     // further pairs after a move are lines
                else if (command == (byte)'m') command = (byte)'l';
                else if (command is 0 or (byte)'Z' or (byte)'z') throw Failure();
                var relative = command >= (byte)'a';
                var origin = relative ? _current : (0, 0);
                switch ((char)(command | 0x20))
                {
                    case 'm':
                        Take(2); Move(origin.X + values[0], origin.Y + values[1]);
                        break;
                    case 'l':
                        Take(2); Line(origin.X + values[0], origin.Y + values[1]);
                        break;
                    case 'h':
                        Take(1); Line(origin.X + values[0], _current.Y);
                        break;
                    case 'v':
                        Take(1); Line(_current.X, origin.Y + values[0]);
                        break;
                    case 'c':
                        Take(6);
                        Cubic(origin.X + values[0], origin.Y + values[1], origin.X + values[2], origin.Y + values[3], origin.X + values[4], origin.Y + values[5]);
                        break;
                    case 's':
                    {
                        Take(4);
                        var mirrored = _control is { } control && _controlIsCubic ? (2 * _current.X - control.X, 2 * _current.Y - control.Y) : _current;
                        Cubic(mirrored.Item1, mirrored.Item2, origin.X + values[0], origin.Y + values[1], origin.X + values[2], origin.Y + values[3]);
                        break;
                    }
                    case 'q':
                        Take(4); Quadratic(origin.X + values[0], origin.Y + values[1], origin.X + values[2], origin.Y + values[3]);
                        break;
                    case 't':
                    {
                        Take(2);
                        var mirrored = _control is { } control && !_controlIsCubic ? (2 * _current.X - control.X, 2 * _current.Y - control.Y) : _current;
                        Quadratic(mirrored.Item1, mirrored.Item2, origin.X + values[0], origin.Y + values[1]);
                        break;
                    }
                    case 'a':
                    {
                        Take(3);
                        double radiusX = values[0], radiusY = values[1], rotation = values[2];
                        if (scanner.Flag() is not { } large || scanner.Flag() is not { } sweep) throw Failure();
                        Take(2);
                        Arc(radiusX, radiusY, rotation, large, sweep, origin.X + values[0], origin.Y + values[1]);
                        break;
                    }
                    default:
                        throw Failure();
                }
            }
        }
    }

    // MARK: - XML

    /// <summary>Elements and attributes only: no entity declarations, no external references, no namespaces.</summary>
    internal static class Xml
    {
        internal sealed class Node(string name)
        {
            public string Name { get; } = name;
            public Dictionary<string, string> Attributes { get; } = new(StringComparer.Ordinal);
            public List<Node> Children { get; } = [];
            public StringBuilder Text { get; } = new();
        }

        private static string Decoded(ReadOnlySpan<byte> raw)
        {
            var text = Encoding.UTF8.GetString(raw);
            if (!text.Contains('&')) return text;
            return text.Replace("&lt;", "<", StringComparison.Ordinal).Replace("&gt;", ">", StringComparison.Ordinal)
                .Replace("&quot;", "\"", StringComparison.Ordinal).Replace("&apos;", "'", StringComparison.Ordinal)
                .Replace("&amp;", "&", StringComparison.Ordinal);
        }

        private static string Local(string name) =>
            name.Split(':', StringSplitOptions.RemoveEmptyEntries) is [.., var last] ? last : name;

        private static bool NameCharacter(byte value) =>
            value is not (0x20 or 0x09 or 0x0A or 0x0D or (byte)'=' or (byte)'>' or (byte)'/' or (byte)'<');

        internal static Node Parse(byte[] bytes)
        {
            var position = 0;
            var stack = new List<Node>();
            Node? root = null;
            bool Starts(ReadOnlySpan<byte> pattern) => bytes.AsSpan(position).StartsWith(pattern);
            void SkipPast(ReadOnlySpan<byte> pattern)
            {
                var end = PdfStructure.Find(pattern, bytes, position, bytes.Length);
                if (end < 0) throw Failure();
                position = end + pattern.Length;
            }
            void SkipSpace()
            {
                while (position < bytes.Length && bytes[position] is 0x20 or 0x09 or 0x0A or 0x0D) position++;
            }
            var count = 0;
            while (position < bytes.Length)
            {
                if (bytes[position] != (byte)'<')
                {
                    var textStart = position;
                    while (position < bytes.Length && bytes[position] != (byte)'<') position++;
                    if (stack.Count > 0 && stack[^1].Name == "style") stack[^1].Text.Append(Decoded(bytes.AsSpan(textStart, position - textStart)));
                    continue;
                }
                if (Starts("<!--"u8)) { SkipPast("-->"u8); continue; }
                if (Starts("<![CDATA["u8))
                {
                    var dataStart = position + 9;
                    SkipPast("]]>"u8);
                    if (stack.Count > 0 && stack[^1].Name == "style")
                        stack[^1].Text.Append(Encoding.UTF8.GetString(bytes, dataStart, Math.Max(0, position - 3 - dataStart)));
                    continue;
                }
                if (Starts("<?"u8)) { SkipPast("?>"u8); continue; }
                if (Starts("<!"u8))
                {
                    // A document type, with or without an internal subset. Its entities are never expanded.
                    var depth = 0;
                    while (position < bytes.Length)
                    {
                        var current = bytes[position++];
                        if (current == (byte)'[') depth++;
                        if (current == (byte)']') depth--;
                        if (current == (byte)'>' && depth <= 0) break;
                    }
                    continue;
                }
                if (Starts("</"u8))
                {
                    SkipPast(">"u8);
                    if (stack.Count == 0) throw Failure();
                    stack.RemoveAt(stack.Count - 1);
                    continue;
                }
                position++;
                var start = position;
                while (position < bytes.Length && NameCharacter(bytes[position])) position++;
                if (position <= start) throw Failure();
                var node = new Node(Local(Encoding.UTF8.GetString(bytes, start, position - start)));
                count++;
                if (count > MaximumElements || stack.Count >= MaximumDepth) throw Failure();
                var selfClosing = false;
                while (true)
                {
                    SkipSpace();
                    if (position >= bytes.Length) throw Failure();
                    if (bytes[position] == (byte)'>') { position++; break; }
                    if (bytes[position] == (byte)'/')
                    {
                        position++;
                        if (position >= bytes.Length || bytes[position] != (byte)'>') throw Failure();
                        position++;
                        selfClosing = true;
                        break;
                    }
                    start = position;
                    while (position < bytes.Length && NameCharacter(bytes[position])) position++;
                    if (position <= start) throw Failure();
                    var name = Encoding.UTF8.GetString(bytes, start, position - start);
                    SkipSpace();
                    if (position >= bytes.Length || bytes[position] != (byte)'=') throw Failure();
                    position++;
                    SkipSpace();
                    if (position >= bytes.Length || bytes[position] is not ((byte)'"' or (byte)'\'')) throw Failure();
                    var quote = bytes[position++];
                    start = position;
                    while (position < bytes.Length && bytes[position] != quote) position++;
                    if (position >= bytes.Length) throw Failure();
                    // Namespaced attributes (xlink:href, xml:space) keep their prefix and are never read.
                    node.Attributes[name] = Decoded(bytes.AsSpan(start, position - start));
                    position++;
                }
                if (stack.Count > 0) stack[^1].Children.Add(node);
                else if (root is null) root = node;
                else throw Failure();
                if (!selfClosing) stack.Add(node);
            }
            if (root is null || stack.Count != 0) throw Failure();
            return root;
        }
    }
}
