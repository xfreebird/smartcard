using System.Text;
using System.Text.Json;

namespace MoldSign.Core.Tests;

/// <summary>Shared cross-platform report vectors and independent read-only device constraints.</summary>
public sealed class LegacyDeviceProbeTests
{
    private static JsonElement Vectors()
    {
        using var file = JsonDocument.Parse(File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "spec/diagnostics/vectors.json")));
        return file.RootElement.Clone();
    }

    private sealed class Device(JsonElement entry) : ICardTransport
    {
        private byte[]? _file;
        internal readonly List<byte[]> Commands = [];
        internal bool RefuseAccess, CancelOnTransmit, Exclusive;
        internal int Releases, PowerCycles;
        public string ReaderName => "Invented reader label, never exported";
        public byte[]? Atr => entry.TryGetProperty("atr", out var atr) && atr.GetString() is { Length: > 0 } text ? Hex.Decode(text) : null;
        public void BeginExclusive(bool required)
        {
            Assert.True(required);
            Assert.False(Exclusive);
            if (RefuseAccess) throw new CardException(CardErrorKind.CardNotResponding, "private reader failure");
            Exclusive = true;
        }
        public void EndExclusive() { Assert.True(Exclusive); Exclusive = false; Releases++; }
        public bool PowerCycle() { PowerCycles++; return true; }
        public byte[] Transmit(byte[] command)
        {
            Assert.True(Exclusive);
            Commands.Add((byte[])command.Clone());
            if (CancelOnTransmit) throw new OperationCanceledException();
            if (entry.TryGetProperty("answers", out var answers) && answers.TryGetProperty(Hex.Encode(command), out var answer))
            {
                var value = answer.GetString() ?? "";
                if (value.Length == 0) throw new CardException(CardErrorKind.CardNotResponding, "private response failure");
                return Hex.Decode(value);
            }
            if (command.Length >= 7 && command[1] == 0xA4 && command[2] == 0 && command[4] == 2 &&
                entry.TryGetProperty("files", out var files) && files.TryGetProperty(Hex.Encode(command.AsSpan(5, 2)), out var selected))
            {
                _file = selected.TryGetProperty("content", out var content) ? Hex.Decode(content.GetString() ?? "") : null;
                return command[3] == 0x0C ? [0x90, 0] :
                    Hex.Decode(selected.TryGetProperty("select", out var description) ? description.GetString() ?? "9000" : "9000");
            }
            if (command.Length == 5 && command[1] == 0xB0 && _file is { } bytes)
            {
                var offset = command[2] << 8 | command[3];
                return offset >= bytes.Length ? [0x6B, 0] :
                    [.. bytes.AsSpan(offset, Math.Min(command[4], bytes.Length - offset)), 0x90, 0];
            }
            return Hex.Decode(entry.TryGetProperty("otherwise", out var other) ? other.GetString() ?? "6A82" : "6A82");
        }
        public void Dispose() { }
    }

    private static void ReadOnly(Device device)
    {
        Assert.InRange(device.Commands.Count, 0, 120);
        Assert.All(device.Commands, command =>
        {
            Assert.Contains(command[1], new byte[] { 0xA4, 0xB0, 0xC0, 0xCA });
            Assert.True(command[0] == 0 || command[0] == 0x80 && command[1] == 0xCA);
        });
        Assert.Equal(0, device.PowerCycles);
        Assert.False(device.Exclusive);
        Assert.Equal(1, device.Releases);
    }

    [Fact]
    public void Shared_command_vectors_exclude_PIN_authentication_signing_and_writes()
    {
        foreach (var vector in Vectors().GetProperty("allowed").EnumerateArray())
            Assert.Equal(vector.GetProperty("allowed").GetBoolean(), LegacyDeviceProbe.Allows(Hex.Decode(vector.GetProperty("apdu").GetString()!)));
    }

    [Fact]
    public void Shared_mask_and_directory_path_vectors_preserve_structure_without_personal_values()
    {
        var vectors = Vectors();
        foreach (var vector in vectors.GetProperty("masks").EnumerateArray())
        {
            var mode = vector.GetProperty("mode").GetString() == "content" ? LegacyDeviceProbe.Mode.Content : LegacyDeviceProbe.Mode.Control;
            Assert.Equal(vector.GetProperty("text").GetString(), LegacyDeviceProbe.Mask(Hex.Decode(vector.GetProperty("data").GetString()!), mode));
        }
        foreach (var vector in vectors.GetProperty("paths").EnumerateArray())
            Assert.Equal(vector.GetProperty("paths").EnumerateArray().Select(path => path.GetString()),
                LegacyDeviceProbe.Paths(Hex.Decode(vector.GetProperty("data").GetString()!)).Select(path => Hex.Encode(path)));
    }

    [Fact]
    public void Complete_reports_match_shared_device_vectors_without_legacy_power_cycles()
    {
        foreach (var vector in Vectors().GetProperty("probes").EnumerateArray())
        {
            using var device = new Device(vector);
            var report = LegacyDeviceProbe.Run(device);
            var expected = vector.GetProperty("report").GetString()!.Replace("\npower-cycle yes\n", "\npower-cycle no\n", StringComparison.Ordinal);
            Assert.Equal(expected, report);
            Assert.DoesNotContain(device.ReaderName, report);
            ReadOnly(device);
        }
    }

    [Fact]
    public void Reader_is_not_probed_when_exclusive_access_is_refused()
    {
        using var device = new Device(Vectors().GetProperty("probes")[0]) { RefuseAccess = true };
        Assert.Throws<CardException>(() => LegacyDeviceProbe.Run(device));
        Assert.Empty(device.Commands);
        Assert.Equal(0, device.Releases);
        Assert.Equal(0, device.PowerCycles);
    }

    [Fact]
    public void Cancellation_releases_the_transaction_without_retry_or_power_cycle()
    {
        using var device = new Device(Vectors().GetProperty("probes")[0]) { CancelOnTransmit = true };
        Assert.ThrowsAny<OperationCanceledException>(() => LegacyDeviceProbe.Run(device));
        Assert.Single(device.Commands);
        ReadOnly(device);
    }

    [Theory]
    [InlineData("")]
    [InlineData("90")]
    public void Missing_or_truncated_response_stops_without_another_command(string response)
    {
        using var entry = JsonDocument.Parse("{\"answers\":{\"00CA018600\":\"" + response + "\"}}");
        using var device = new Device(entry.RootElement);
        var report = LegacyDeviceProbe.Run(device);
        Assert.Single(device.Commands);
        Assert.Contains("result no-answer\n", report);
        Assert.DoesNotContain("private response failure", report);
        ReadOnly(device);
    }

    [Fact]
    public void Unfinished_continuation_is_bounded_and_reported_incomplete()
    {
        using var entry = JsonDocument.Parse("{\"answers\":{\"00CA018600\":\"6110\",\"00C0000010\":\"6110\"}}");
        using var device = new Device(entry.RootElement);
        var report = LegacyDeviceProbe.Run(device);
        Assert.InRange(device.Commands.Count(command => command[1] == 0xC0), 1, 8);
        Assert.Contains("result incomplete\n", report);
        ReadOnly(device);
    }

    [Fact]
    public void CryptoMate_is_identified_and_masked_without_device_commands()
    {
        using var entry = JsonDocument.Parse("{\"atr\":\"3BBE18000041052000A1B2C3D4E5F600009000\"}");
        using var device = new Device(entry.RootElement);
        var report = LegacyDeviceProbe.Run(device);
        Assert.Empty(device.Commands);
        Assert.Contains("family cryptomate64\n", report);
        Assert.Contains("atr 3BBE0000004105200000000000000000009000\n", report);
        Assert.DoesNotContain("A1B2C3D4E5F6", report);
        ReadOnly(device);
    }

    [Fact]
    public void Device_names_labels_and_long_serials_never_reach_the_report()
    {
        using var device = new Device(Vectors().GetProperty("probes")[0]);
        var report = LegacyDeviceProbe.Run(device);
        foreach (var value in new[] { "Ion Exemplu", "Example Maker", "User PIN", "Example Signing", "Example applet", "Second certificate" })
        {
            Assert.DoesNotContain(value, report, StringComparison.Ordinal);
            Assert.DoesNotContain(Hex.Encode(Encoding.UTF8.GetBytes(value)), report, StringComparison.OrdinalIgnoreCase);
        }
        Assert.DoesNotContain("0102030405060708090A", report);
        Assert.DoesNotContain("A1B2C3D4E5F60718293A4B5C6D7E8F9001122334", report);
        Assert.Contains("04[6]=3F0050154B01", report);
        Assert.Contains("4F[12]=A000000063504B43532D3135", report);
        ReadOnly(device);
    }
}
