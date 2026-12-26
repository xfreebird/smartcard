using System.Text;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// A QR code (ISO/IEC 18004, model 2) for the pairing link the computer shows (spec/phone-signer.md §3.1).
/// Byte mode, error correction level M, the smallest version that fits, the mask with the lowest penalty.
/// A line-for-line port of the Swift reference (MoldSignKit/PhoneSigner/QRCode.swift); both are held to
/// <c>spec/vectors/qr-code.json</c>.
/// </summary>
public sealed class QrCode
{
    /// <summary>Light modules a reader needs around the code.</summary>
    public const int QuietZone = 4;

    /// <summary>Modules per side (21…177), without the quiet zone.</summary>
    public int Size { get; }
    public int Version { get; }
    public int Mask { get; }
    private readonly bool[,] _modules;

    /// <summary>True for a dark module.</summary>
    public bool this[int x, int y] => _modules[y, x];

    /// <summary>Rows of <c>0</c>/<c>1</c>, for vectors and tests.</summary>
    public string[] Rows()
    {
        var rows = new string[Size];
        for (var y = 0; y < Size; y++)
        {
            var row = new char[Size];
            for (var x = 0; x < Size; x++) row[x] = _modules[y, x] ? '1' : '0';
            rows[y] = new string(row);
        }
        return rows;
    }

    public static QrCode? Create(string text) => Create(Encoding.UTF8.GetBytes(text));

    /// <summary>Null when <paramref name="payload"/> does not fit the largest code (2331 bytes at level M).</summary>
    public static QrCode? Create(byte[] payload)
    {
        var version = 0;
        for (var candidate = 1; candidate <= 40 && version == 0; candidate++)
        {
            if (CapacityBits(candidate) >= 4 + (candidate < 10 ? 8 : 16) + payload.Length * 8) version = candidate;
        }
        return version == 0 ? null : new QrCode(payload, version);
    }

    private QrCode(byte[] payload, int version)
    {
        // Mode, length, data, terminator, padding.
        var bits = new List<bool>();
        void Append(int value, int count)
        {
            for (var shift = count - 1; shift >= 0; shift--) bits.Add((value >> shift & 1) == 1);
        }
        Append(0b0100, 4);
        Append(payload.Length, version < 10 ? 8 : 16);
        foreach (var value in payload) Append(value, 8);
        var capacity = CapacityBits(version);
        Append(0, Math.Min(4, capacity - bits.Count));
        Append(0, (8 - bits.Count % 8) % 8);
        for (var pad = 0xEC; bits.Count < capacity; pad ^= 0xEC ^ 0x11) Append(pad, 8);
        // Eight bits per codeword, most significant first (the padding above made the count a multiple of eight).
        var codewords = bits.Chunk(8).Select(octet => (byte)octet.Aggregate(0, (value, bit) => value << 1 | (bit ? 1 : 0))).ToArray();

        var grid = new Grid(version);
        grid.DrawFunctionPatterns();
        grid.DrawCodewords(Interleaved(codewords, version));
        var (bestMask, bestPenalty) = (0, int.MaxValue);
        for (var mask = 0; mask < 8; mask++)
        {
            grid.ApplyMask(mask);
            grid.DrawFormatBits(mask);
            var penalty = grid.Penalty();
            if (penalty < bestPenalty) (bestMask, bestPenalty) = (mask, penalty);
            grid.ApplyMask(mask);   // XOR again: back to the unmasked data
        }
        grid.ApplyMask(bestMask);
        grid.DrawFormatBits(bestMask);
        Version = version;
        Mask = bestMask;
        Size = grid.Size;
        _modules = grid.Modules;
    }

    // MARK: Capacity and error correction (level M)

    private static readonly int[] s_eccPerBlock =
    [
        -1, 10, 16, 26, 18, 24, 16, 18, 22, 22, 26, 30, 22, 22, 24, 24, 28, 28, 26, 26, 26,
        26, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28, 28,
    ];

    private static readonly int[] s_blockCount =
    [
        -1, 1, 1, 1, 2, 2, 4, 4, 4, 5, 5, 5, 8, 9, 9, 10, 10, 11, 13, 14, 16,
        17, 17, 18, 20, 21, 23, 25, 26, 28, 29, 31, 33, 35, 37, 38, 40, 43, 45, 47, 49,
    ];

    /// <summary>Modules left for data and error correction once the function patterns are placed.</summary>
    private static int RawModules(int version)
    {
        var result = (16 * version + 128) * version + 64;
        if (version >= 2)
        {
            var alignments = version / 7 + 2;
            result -= (25 * alignments - 10) * alignments - 55;
            if (version >= 7) result -= 36;
        }
        return result;
    }

    private static int CapacityBits(int version) => (RawModules(version) / 8 - s_eccPerBlock[version] * s_blockCount[version]) * 8;

    /// <summary>Splits the data into blocks, adds Reed–Solomon codewords to each and interleaves them.</summary>
    private static byte[] Interleaved(byte[] data, int version)
    {
        int blocks = s_blockCount[version], eccLength = s_eccPerBlock[version];
        var raw = RawModules(version) / 8;
        var shortBlocks = blocks - raw % blocks;
        var shortLength = raw / blocks;
        var divisor = Divisor(eccLength);
        var parts = new List<byte[]>();
        var offset = 0;
        for (var index = 0; index < blocks; index++)
        {
            var length = shortLength - eccLength + (index < shortBlocks ? 0 : 1);
            var block = data.AsSpan(offset, length).ToArray();
            offset += length;
            var ecc = Remainder(block, divisor);
            var part = new byte[shortLength + 1];
            block.CopyTo(part, 0);   // a short block leaves one placeholder byte, skipped below
            ecc.CopyTo(part, shortLength + 1 - eccLength);
            parts.Add(part);
        }
        var result = new List<byte>(raw);
        for (var position = 0; position < shortLength + 1; position++)
        {
            for (var index = 0; index < parts.Count; index++)
            {
                if (position != shortLength - eccLength || index >= shortBlocks) result.Add(parts[index][position]);
            }
        }
        return [.. result];
    }

    private static byte Multiply(byte x, byte y)
    {
        var z = 0;
        for (var shift = 7; shift >= 0; shift--)
        {
            z = (z << 1) ^ ((z >> 7) * 0x11D);
            z ^= (y >> shift & 1) * x;
        }
        return (byte)z;
    }

    private static byte[] Divisor(int degree)
    {
        var result = new byte[degree];
        result[^1] = 1;
        byte root = 1;
        for (var round = 0; round < degree; round++)
        {
            for (var index = 0; index < result.Length; index++)
            {
                result[index] = Multiply(result[index], root);
                if (index + 1 < result.Length) result[index] ^= result[index + 1];
            }
            root = Multiply(root, 2);
        }
        return result;
    }

    private static byte[] Remainder(byte[] data, byte[] divisor)
    {
        var result = new byte[divisor.Length];
        foreach (var value in data)
        {
            var factor = (byte)(value ^ result[0]);
            Array.Copy(result, 1, result, 0, result.Length - 1);
            result[^1] = 0;
            for (var index = 0; index < result.Length; index++) result[index] ^= Multiply(divisor[index], factor);
        }
        return result;
    }

    // MARK: Modules

    private sealed class Grid
    {
        private readonly int _version;
        private readonly bool[,] _isFunction;

        public int Size { get; }
        public bool[,] Modules { get; }

        public Grid(int version)
        {
            _version = version;
            Size = version * 4 + 17;
            Modules = new bool[Size, Size];
            _isFunction = new bool[Size, Size];
        }

        private void SetFunction(int x, int y, bool dark)
        {
            Modules[y, x] = dark;
            _isFunction[y, x] = true;
        }

        private int[] AlignmentPositions()
        {
            if (_version == 1) return [];
            var count = _version / 7 + 2;
            var step = _version == 32 ? 26 : (_version * 4 + count * 2 + 1) / (count * 2 - 2) * 2;
            var result = new int[count];
            result[0] = 6;
            for (int index = count - 1, position = Size - 7; index >= 1; index--, position -= step) result[index] = position;
            return result;
        }

        public void DrawFunctionPatterns()
        {
            for (var index = 0; index < Size; index++)
            {
                SetFunction(6, index, index % 2 == 0);
                SetFunction(index, 6, index % 2 == 0);
            }
            foreach (var (centerX, centerY) in ((int, int)[])[(3, 3), (Size - 4, 3), (3, Size - 4)])
            {
                for (var dy = -4; dy <= 4; dy++)
                {
                    for (var dx = -4; dx <= 4; dx++)
                    {
                        int x = centerX + dx, y = centerY + dy;
                        if (x < 0 || x >= Size || y < 0 || y >= Size) continue;
                        var distance = Math.Max(Math.Abs(dx), Math.Abs(dy));
                        SetFunction(x, y, distance != 2 && distance != 4);
                    }
                }
            }
            var positions = AlignmentPositions();
            var last = positions.Length - 1;
            for (var i = 0; i <= last; i++)
            {
                for (var j = 0; j <= last; j++)
                {
                    // The three corners with finder patterns have no alignment pattern.
                    if ((i == 0 && j == 0) || (i == 0 && j == last) || (i == last && j == 0)) continue;
                    for (var dy = -2; dy <= 2; dy++)
                    {
                        for (var dx = -2; dx <= 2; dx++)
                            SetFunction(positions[j] + dx, positions[i] + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
                    }
                }
            }
            DrawFormatBits(0);   // reserves the modules; the real mask is written later
            DrawVersion();
        }

        /// <summary>Error correction level and mask, twice, each protected by a BCH code.</summary>
        public void DrawFormatBits(int mask)
        {
            var data = mask;   // level M is 00
            var remainder = data;
            for (var round = 0; round < 10; round++) remainder = (remainder << 1) ^ ((remainder >> 9) * 0x537);
            var bits = (data << 10 | remainder) ^ 0x5412;
            bool Bit(int index) => (bits >> index & 1) == 1;
            for (var index = 0; index <= 5; index++) SetFunction(8, index, Bit(index));
            SetFunction(8, 7, Bit(6));
            SetFunction(8, 8, Bit(7));
            SetFunction(7, 8, Bit(8));
            for (var index = 9; index < 15; index++) SetFunction(14 - index, 8, Bit(index));
            for (var index = 0; index < 8; index++) SetFunction(Size - 1 - index, 8, Bit(index));
            for (var index = 8; index < 15; index++) SetFunction(8, Size - 15 + index, Bit(index));
            SetFunction(8, Size - 8, true);
        }

        private void DrawVersion()
        {
            if (_version < 7) return;
            var remainder = _version;
            for (var round = 0; round < 12; round++) remainder = (remainder << 1) ^ ((remainder >> 11) * 0x1F25);
            var bits = _version << 12 | remainder;
            for (var index = 0; index < 18; index++)
            {
                var dark = (bits >> index & 1) == 1;
                int a = Size - 11 + index % 3, b = index / 3;
                SetFunction(a, b, dark);
                SetFunction(b, a, dark);
            }
        }

        /// <summary>Two columns at a time from the right edge, going up and down, skipping function modules.</summary>
        public void DrawCodewords(byte[] data)
        {
            var index = 0;
            for (var right = Size - 1; right >= 1; right -= 2)
            {
                if (right == 6) right = 5;
                for (var vertical = 0; vertical < Size; vertical++)
                {
                    for (var column = 0; column < 2; column++)
                    {
                        var x = right - column;
                        var upward = ((right + 1) & 2) == 0;
                        var y = upward ? Size - 1 - vertical : vertical;
                        if (_isFunction[y, x] || index >= data.Length * 8) continue;
                        Modules[y, x] = (data[index >> 3] >> (7 - (index & 7)) & 1) == 1;
                        index++;
                    }
                }
            }
        }

        public void ApplyMask(int mask)
        {
            for (var y = 0; y < Size; y++)
            {
                for (var x = 0; x < Size; x++)
                {
                    if (_isFunction[y, x]) continue;
                    var invert = mask switch
                    {
                        0 => (x + y) % 2 == 0,
                        1 => y % 2 == 0,
                        2 => x % 3 == 0,
                        3 => (x + y) % 3 == 0,
                        4 => (x / 3 + y / 2) % 2 == 0,
                        5 => x * y % 2 + x * y % 3 == 0,
                        6 => (x * y % 2 + x * y % 3) % 2 == 0,
                        _ => ((x + y) % 2 + x * y % 3) % 2 == 0,
                    };
                    if (invert) Modules[y, x] = !Modules[y, x];
                }
            }
        }

        /// <summary>The standard's four rules: long runs, 2×2 blocks, finder look-alikes, dark/light balance.</summary>
        public int Penalty()
        {
            var result = 0;
            var history = new int[7];
            foreach (var horizontal in (bool[])[true, false])
            {
                for (var line = 0; line < Size; line++)
                {
                    var runColor = false;
                    var run = 0;
                    Array.Clear(history, 0, history.Length);
                    for (var position = 0; position < Size; position++)
                    {
                        var dark = horizontal ? Modules[line, position] : Modules[position, line];
                        if (dark == runColor)
                        {
                            run++;
                            if (run == 5) result += 3;
                            else if (run > 5) result++;
                        }
                        else
                        {
                            AddHistory(run, history);
                            if (!runColor) result += CountPatterns(history) * 40;
                            runColor = dark;
                            run = 1;
                        }
                    }
                    result += TerminateAndCount(runColor, run, history) * 40;
                }
            }
            for (var y = 0; y < Size - 1; y++)
            {
                for (var x = 0; x < Size - 1; x++)
                {
                    var color = Modules[y, x];
                    if (color == Modules[y, x + 1] && color == Modules[y + 1, x] && color == Modules[y + 1, x + 1]) result += 3;
                }
            }
            var darkCount = 0;
            foreach (var module in Modules) if (module) darkCount++;
            var total = Size * Size;
            result += ((Math.Abs(darkCount * 20 - total * 10) + total - 1) / total - 1) * 10;
            return result;
        }

        private void AddHistory(int run, int[] history)
        {
            var length = run;
            if (history[0] == 0) length += Size;   // a light border before the first run
            Array.Copy(history, 0, history, 1, history.Length - 1);
            history[0] = length;
        }

        /// <summary>1:1:3:1:1 dark-light-dark-light-dark with four light modules on one side.</summary>
        private static int CountPatterns(int[] history)
        {
            var unit = history[1];
            var core = unit > 0 && history[2] == unit && history[3] == unit * 3 && history[4] == unit && history[5] == unit;
            return (core && history[0] >= unit * 4 && history[6] >= unit ? 1 : 0)
                 + (core && history[6] >= unit * 4 && history[0] >= unit ? 1 : 0);
        }

        private int TerminateAndCount(bool runColor, int run, int[] history)
        {
            var length = run;
            if (runColor)   // ends on a dark run: close it, then the light border follows
            {
                AddHistory(length, history);
                length = 0;
            }
            length += Size;
            AddHistory(length, history);
            return CountPatterns(history);
        }
    }
}
