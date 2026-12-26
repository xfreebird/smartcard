using System.Text.Json;
using System.Text;
using MoldSign.Desktop;
using Xunit;

namespace MoldSign.Core.Tests;

/// <summary>Tests that change <see cref="DiagnosticLog.Shared"/> or the clock of <see cref="CardRecovery"/> run alone.</summary>
[CollectionDefinition("card statics", DisableParallelization = true)]
public sealed class CardStaticsCollection;

/// <summary>
/// spec/diagnostics.md and spec/diagnostics/vectors.json: the log that cannot hold a name, and the probe that
/// cannot change a device. The vectors are recorded from the Swift core; this port reproduces them.
/// </summary>
[Collection("card statics")]
public class DiagnosticsTests
{
    private static readonly JsonElement s_vectors = JsonDocument.Parse(
        File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "spec", "diagnostics", "vectors.json"))).RootElement;

    /// <summary>
    /// A device described by the vectors: files by identifier, exact answers, and a status for everything else.
    /// It records every command, so a test can prove what never reached it.
    /// </summary>
    private sealed class ScriptedDevice(JsonElement entry) : ICardTransport
    {
        private byte[]? _current;
        public List<byte[]> Commands { get; } = [];
        public int PowerCycles { get; private set; }
        public bool RefuseAccess { get; init; }
        public bool CancelOnTransmit { get; init; }
        public bool Exclusive { get; private set; }
        public int Releases { get; private set; }

        public string ReaderName => "Scripted reader";

        public byte[]? Atr => entry.TryGetProperty("atr", out var atr) && atr.GetString() is { Length: > 0 } text ? Hex.Decode(text) : null;

        public void BeginExclusive(bool required)
        {
            Assert.True(required);
            Assert.False(Exclusive);
            if (RefuseAccess) throw new CardException(CardErrorKind.CardNotResponding, "Reader busy");
            Exclusive = true;
        }

        public void EndExclusive()
        {
            Assert.True(Exclusive);
            Exclusive = false;
            Releases++;
        }

        public bool PowerCycle()
        {
            Assert.False(Exclusive);
            Assert.Equal(1, Releases);
            PowerCycles++;
            return entry.TryGetProperty("powerCycle", out var value) && value.GetBoolean();
        }

        public byte[] Transmit(byte[] apdu)
        {
            Assert.True(Exclusive);
            Commands.Add(apdu);
            if (CancelOnTransmit) throw new OperationCanceledException();
            if (entry.TryGetProperty("answers", out var answers) && answers.TryGetProperty(Hex.Encode(apdu), out var exact))
            {
                var text = exact.GetString() ?? "";
                if (text.Length == 0) throw new CardException(CardErrorKind.CardNotResponding, "no answer");
                return Hex.Decode(text);
            }
            if (apdu.Length >= 7 && apdu[1] == 0xA4 && apdu[2] == 0x00 && apdu[4] == 2 &&
                entry.TryGetProperty("files", out var files) && files.TryGetProperty(Hex.Encode(apdu.AsSpan(5, 2)), out var file))
            {
                _current = file.TryGetProperty("content", out var content) ? Hex.Decode(content.GetString() ?? "") : null;
                if (apdu[3] == 0x0C) return [0x90, 0x00];
                return Hex.Decode(file.TryGetProperty("select", out var select) ? select.GetString() ?? "9000" : "9000");
            }
            if (apdu.Length == 5 && apdu[1] == 0xB0 && _current is { } bytes)
            {
                var offset = apdu[2] << 8 | apdu[3];
                if (offset >= bytes.Length) return [0x6B, 0x00];
                return [.. bytes.AsSpan(offset, Math.Min(apdu[4], bytes.Length - offset)), 0x90, 0x00];
            }
            return Hex.Decode(entry.TryGetProperty("otherwise", out var otherwise) ? otherwise.GetString() ?? "6A82" : "6A82");
        }

        public void Dispose() { }
    }

    private static DiagnosticValue Value(JsonElement field) => field[1].GetString() switch
    {
        "int" => DiagnosticValue.Int(field[2].GetInt64()),
        "bool" => DiagnosticValue.Bool(field[2].GetBoolean()),
        "hex" => DiagnosticValue.Hex(Hex.Decode(field[2].GetString() ?? "")),
        _ => DiagnosticValue.Code(field[2].GetString() ?? ""),
    };

    [Fact]
    public void Codes_readers_and_commands_follow_the_vectors()
    {
        foreach (var entry in s_vectors.GetProperty("codes").EnumerateArray())
            Assert.Equal(entry.GetProperty("code").GetString(), DiagnosticLog.Clean(entry.GetProperty("text").GetString()!));
        foreach (var entry in s_vectors.GetProperty("readers").EnumerateArray())
            Assert.Equal(entry.GetProperty("code").GetString(), DiagnosticLog.ReaderCode(entry.GetProperty("name").GetString()!));
        foreach (var entry in s_vectors.GetProperty("allowed").EnumerateArray())
        {
            var apdu = entry.GetProperty("apdu").GetString()!;
            Assert.True(entry.GetProperty("allowed").GetBoolean() == DeviceProbe.Allows(Hex.Decode(apdu)), apdu);
        }
    }

    [Fact]
    public void Times_and_lines_follow_the_vectors()
    {
        foreach (var entry in s_vectors.GetProperty("stamps").EnumerateArray())
            Assert.Equal(entry.GetProperty("text").GetString(), DiagnosticLog.Stamp(entry.GetProperty("milliseconds").GetInt64()));
        foreach (var entry in s_vectors.GetProperty("lines").EnumerateArray())
        {
            var fields = entry.GetProperty("fields").EnumerateArray().Select(field => (field[0].GetString()!, Value(field))).ToList();
            Assert.Equal(entry.GetProperty("line").GetString(), DiagnosticLog.Line(entry.GetProperty("event").GetString()!, fields));
        }
    }

    [Fact]
    public void Masks_and_paths_follow_the_vectors()
    {
        foreach (var entry in s_vectors.GetProperty("masks").EnumerateArray())
        {
            var mode = entry.GetProperty("mode").GetString() == "content" ? DeviceProbe.Mode.Content : DeviceProbe.Mode.Control;
            Assert.Equal(entry.GetProperty("text").GetString(), DeviceProbe.Mask(Hex.Decode(entry.GetProperty("data").GetString()!), mode));
        }
        foreach (var entry in s_vectors.GetProperty("paths").EnumerateArray())
        {
            var expected = entry.GetProperty("paths").EnumerateArray().Select(path => path.GetString() ?? "").ToList();
            Assert.Equal(expected, DeviceProbe.Paths(Hex.Decode(entry.GetProperty("data").GetString()!)).Select(path => Hex.Encode(path)).ToList());
        }
    }

    [Fact]
    public void Failed_probe_acquisition_sends_no_commands_and_does_not_reset_the_card()
    {
        using var device = new ScriptedDevice(s_vectors.GetProperty("probes")[0]) { RefuseAccess = true };
        Assert.Throws<CardException>(() => DeviceProbe.Run(device));
        Assert.Empty(device.Commands);
        Assert.Equal(0, device.Releases);
        Assert.Equal(0, device.PowerCycles);
    }

    [Fact]
    public void An_exception_during_a_probe_releases_the_transaction()
    {
        using var device = new ScriptedDevice(s_vectors.GetProperty("probes")[0]) { CancelOnTransmit = true };
        Assert.ThrowsAny<OperationCanceledException>(() => DeviceProbe.Run(device));
        Assert.Single(device.Commands);
        Assert.False(device.Exclusive);
        Assert.Equal(1, device.Releases);
        Assert.Equal(0, device.PowerCycles);
    }

    [Fact]
    public void Probes_follow_the_vectors_and_send_only_allowed_commands()
    {
        foreach (var entry in s_vectors.GetProperty("probes").EnumerateArray())
        {
            var device = new ScriptedDevice(entry);
            var report = DeviceProbe.Run(device);
            Assert.All(device.Commands, command => Assert.True(DeviceProbe.Allows(command), Hex.Encode(command)));
            Assert.True(device.Commands.Count <= DeviceProbe.CommandLimit);
            Assert.Equal(TokenRecognizer.Family(device.Atr) == TokenFamily.CryptoMate64 ? 0 : 1, device.PowerCycles);
            Assert.Equal(entry.GetProperty("report").GetString(), report);
        }
    }

    [Fact]
    public void CryptoMate_reports_a_masked_ATR_without_commands_or_a_power_cycle()
    {
        const string masked = "3BBE0000004105200000000000000000009000";
        using var script = JsonDocument.Parse($$"""
            { "atr": "{{CryptoMateClientTests.CryptoMateAtr}}" }
            """);
        using var device = new ScriptedDevice(script.RootElement);
        var report = DeviceProbe.Run(device);
        Assert.Empty(device.Commands);
        Assert.Equal(0, device.PowerCycles);
        Assert.EndsWith($"atr {masked}\nfamily cryptomate64\n# summary\natr-match masked\n" +
            "token-signing unsupported\napplications -\nresult complete\n# end\ncommands 0\npower-cycle no\n", report);
        var line = DiagnosticLog.Line("card.session", [("atr", DiagnosticValue.Hex(device.Atr!))]);
        Assert.Contains(masked, line);
        Assert.DoesNotContain("A1B2C3D4E5F6", line + report);
        Assert.Equal(CryptoMateClientTests.CryptoMateAtr, Hex.Encode(device.Atr!));
    }

    [Theory]
    [InlineData("", "unavailable", "not-tested")]
    [InlineData("3B00", "unknown", "not-tested")]
    [InlineData("3BD5180081313A7D8073C8211030", "exact", "unsupported")]
    [InlineData("3B9F958131FE9F006646530501001171DF00000000005A", "masked", "unsupported")]
    [InlineData("3B9F958131FE9F006646530540081871DF000000000053", "masked", "experimental")]
    [InlineData("3BFF9600008131FE4380318065B085A1B2C3120FFE82900024", "masked", "experimental")]
    [InlineData("3B7F96000080318065B0850300EF120FFE829000", "masked", "unsupported")]
    public void Atr_summary_never_requires_an_extra_command(string atr, string match, string signing)
    {
        using var script = JsonDocument.Parse($$"""
            { "atr": "{{atr}}", "answers": { "00CA018600": "" } }
            """);
        using var device = new ScriptedDevice(script.RootElement);
        var report = DeviceProbe.Run(device);
        Assert.Single(device.Commands);
        Assert.Equal(1, device.PowerCycles);
        Assert.EndsWith($"# summary\natr-match {match}\ntoken-signing {signing}\napplications -\nresult no-answer\n" +
            "# end\ncommands 1\npower-cycle no\n", report);
    }

    [Fact]
    public void Application_summary_uses_final_status_and_stops_at_the_first_missing_response()
    {
        using var script = JsonDocument.Parse("""
            { "answers": {
                "00CA018600": "6110", "00C0000010": "6110",
                "00A404000CA000000063504B43532D313500": "6101", "00C0000001": "69AF",
                "00A404000BA00000030800001000010000": "9000",
                "00A4040006D2760001240100": ""
            } }
            """);
        using var device = new ScriptedDevice(script.RootElement);
        var report = DeviceProbe.Run(device);
        // The later stop takes precedence over the earlier exhausted continuation.
        Assert.EndsWith("applications pkcs15:69AF,piv:9000\nresult no-answer\n# end\ncommands 19\npower-cycle no\n", report);
        Assert.Equal(19, device.Commands.Count);
        Assert.All(device.Commands, command => Assert.True(DeviceProbe.Allows(command)));
    }

    [Fact]
    public void Continuation_ceiling_marks_the_report_incomplete_even_if_later_commands_finish()
    {
        using var script = JsonDocument.Parse("""
            { "answers": { "00CA018600": "6110", "00C0000010": "6110" } }
            """);
        using var device = new ScriptedDevice(script.RootElement);
        var report = DeviceProbe.Run(device);
        Assert.Equal(8, device.Commands.Count(command => command[1] == 0xC0));
        Assert.EndsWith("result incomplete\n# end\ncommands 26\npower-cycle no\n", report);
    }

    /// <summary>Nothing invented for the vectors survives the mask: not a name, not a label, not a long value.</summary>
    [Fact]
    public void No_text_of_the_device_reaches_the_report()
    {
        var report = DeviceProbe.Run(new ScriptedDevice(s_vectors.GetProperty("probes")[0]));
        foreach (var secret in new[] { "Ion Exemplu", "Example Maker", "User PIN", "Example Signing", "Example applet", "Second certificate" })
        {
            Assert.DoesNotContain(Hex.Encode(Encoding.UTF8.GetBytes(secret)), report, StringComparison.OrdinalIgnoreCase);
            Assert.DoesNotContain(secret, report, StringComparison.Ordinal);
        }
        Assert.DoesNotContain("0102030405060708090A", report, StringComparison.Ordinal);
        Assert.DoesNotContain("A1B2C3D4E5F60718293A4B5C6D7E8F9001122334", report, StringComparison.Ordinal);
        Assert.Contains("04[6]=3F0050154B01", report, StringComparison.Ordinal);
        Assert.Contains("80[1]=01", report, StringComparison.Ordinal);
        Assert.Contains("4F[12]=A000000063504B43532D3135", report, StringComparison.Ordinal);
    }

    // MARK: - Log file

    private static string TemporaryFile() =>
        Path.Combine(Path.GetTempPath(), "diag-" + Guid.NewGuid().ToString("N"), "nested", "log.jsonl");

    private static void Remove(string file)
    {
        var folder = Path.GetDirectoryName(Path.GetDirectoryName(file))!;
        if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true);
    }

    [Fact]
    public void The_log_records_a_card_session_without_the_pin()
    {
        var file = TemporaryFile();
        var log = DiagnosticLog.Shared;
        Assert.True(log.Start(file, "tests", "1.2.3", "Windows-11", "ro"));
        try
        {
            // Mutual authentication from the vectors, then VERIFY on the simulated secure channel: accepted, then wrong.
            new CosmoXCard(new CosmoXCardTests.ScriptedTransport(CosmoXCardTests.AuthenticationScript())).Authenticate();
            var (sessEnc, sessMac, ssc) = CosmoXCardTests.SessionAfterAuthentication();
            var accepted = new CosmoXCard(new CosmoXCardTests.SimulatedSmCard(sessEnc, sessMac, ssc))
            {
                Channel = new SecureChannel(sessEnc, sessMac, ssc),
            };
            accepted.VerifyPin("482193");
            var refused = new CosmoXCard(new CosmoXCardTests.SimulatedSmCard(sessEnc, sessMac, ssc) { VerifyStatus = 0x63C2 })
            {
                Channel = new SecureChannel(sessEnc, sessMac, ssc),
            };
            var error = Assert.Throws<CardException>(() => refused.VerifyPin("7305"));
            Assert.Equal(CardErrorKind.WrongPin, error.Kind);
        }
        finally
        {
            log.Stop();
        }
        var text = File.ReadAllText(file);
        var lines = text.Split('\n', StringSplitOptions.RemoveEmptyEntries);
        Assert.Contains("\"e\":\"log.start\",\"schema\":1,\"app\":\"tests\",\"version\":\"1.2.3\"", lines[0], StringComparison.Ordinal);
        foreach (var line in lines) Assert.Equal(JsonValueKind.Object, JsonDocument.Parse(line).RootElement.ValueKind);
        foreach (var expected in new[] { "card.authenticated", "card.exchange", "\"card.pin\",\"result\":\"accepted\"",
                     "\"card.pin\",\"result\":\"wrong\",\"left\":2" })
            Assert.Contains(expected, text, StringComparison.Ordinal);
        foreach (var secret in new[] { "482193", "343832313933", "7305", "37333035" })
            Assert.DoesNotContain(secret, text, StringComparison.OrdinalIgnoreCase);
        Remove(file);
    }

    [Fact]
    public void The_log_is_silent_until_started_and_gone_when_deleted()
    {
        var file = TemporaryFile();
        var log = new DiagnosticLog();
        log.Record("card.authenticated");
        Assert.False(File.Exists(file));
        Assert.True(log.Start(file, "tests", "1", "p", "en"));
        log.Record("card.authenticated");
        log.Stop();
        log.Record("card.recovered");
        Assert.Equal(2, File.ReadAllText(file).Split('\n', StringSplitOptions.RemoveEmptyEntries).Length);
        // A second start continues the same file.
        Assert.True(log.Start(file, "tests", "1", "p", "en"));
        log.Stop();
        Assert.Equal(3, File.ReadAllText(file).Split('\n', StringSplitOptions.RemoveEmptyEntries).Length);
        Assert.True(log.Start(file, "tests", "1", "p", "en"));
        log.Delete(file);
        Assert.False(log.IsEnabled);
        Assert.False(File.Exists(file));
        Remove(file);
    }

    [Fact]
    public void The_log_keeps_its_newest_half_at_the_size_limit()
    {
        var file = TemporaryFile();
        var log = new DiagnosticLog();
        Assert.True(log.Start(file, "tests", "1", "p", "en"));
        var filler = Enumerable.Repeat((byte)0xAB, 64).ToArray();
        for (var index = 0; index < 9000; index++)
            log.Record("card.exchange", ("n", DiagnosticValue.Int(index)), ("atr", DiagnosticValue.Hex(filler)));
        log.Stop();
        var data = File.ReadAllBytes(file);
        Assert.True(data.Length <= DiagnosticLog.SizeLimit);
        var lines = Encoding.UTF8.GetString(data).Split('\n', StringSplitOptions.RemoveEmptyEntries);
        Assert.Contains("log.trimmed", lines[0], StringComparison.Ordinal);
        Assert.Contains("\"n\":8999", lines[^1], StringComparison.Ordinal);
        foreach (var line in lines) Assert.Equal(JsonValueKind.Object, JsonDocument.Parse(line).RootElement.ValueKind);
        Remove(file);
    }

    private sealed class OddException() : Exception("/Users/ion/contract.pdf");

    [Fact]
    public void Errors_become_codes_not_descriptions()
    {
        Assert.Equal("card.sw.6985", DiagnosticLog.CodeFor(CardException.FromStatusWord(0x6985)));
        Assert.Equal("card.sw.6988", DiagnosticLog.CodeFor(CardException.FromStatusWord(0x6988)));
        Assert.Equal("card.sw.0061", DiagnosticLog.CodeFor(CardException.FromStatusWord(0x0061)));
        Assert.Equal("card.mac", DiagnosticLog.CodeFor(new CardException(CardErrorKind.SmOutOfSync, "response MAC")));
        Assert.Equal("card.pin-blocked", DiagnosticLog.CodeFor(CardException.FromStatusWord(0x6983)));
        Assert.Equal("card.wrong-pin.1", DiagnosticLog.CodeFor(CardException.FromStatusWord(0x63C1)));
        Assert.Equal("sign.failed", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Format, "contract of Ion.pdf is broken")));
        Assert.Equal("pdf.encrypted", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Format, PdfSigningFailure.Encrypted)));
        Assert.Equal("pdf.damaged", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Format, PdfSigningFailure.Damaged)));
        Assert.Equal("pdf.emblem", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Format, PdfSigningFailure.Emblem)));
        Assert.Equal("net.transport", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Network, "PKI request failed: tsp.pki.gov.md")));
        Assert.Equal("net.http.503", DiagnosticLog.CodeFor(new CardException(CardErrorKind.Network, "PKI request failed",
            innerException: new HttpRequestException("PKI HTTP 503", null, System.Net.HttpStatusCode.ServiceUnavailable))));
        Assert.Equal("other.OddException", DiagnosticLog.CodeFor(new OddException()));
        Assert.Equal("other.InvalidOperationException", DiagnosticLog.CodeFor(new InvalidOperationException("/Users/ion")));
    }
}

/// <summary>The diagnostic log's switch in the Windows app and the app's line on a device report (spec/diagnostics.md).</summary>
public sealed class AppDiagnosticsTests : IDisposable
{
    private readonly string _folder = Directory.CreateTempSubdirectory("esemnbun-diagnostics-").FullName;
    private readonly DiagnosticLog _log = new();
    private string LogFile => Path.Combine(_folder, "diagnostics", AppDiagnostics.FileName);

    public void Dispose()
    {
        _log.Stop();
        Directory.Delete(_folder, recursive: true);
    }

    private AppDiagnostics Diagnostics(string language = "ru-RU") =>
        new(LogFile, "0.2.20+87b323337a2b", new Version(10, 0, 26100, 4351), () => language, _log);

    private string[] Lines() => Encoding.UTF8.GetString(Diagnostics().Read()).Split('\n', StringSplitOptions.RemoveEmptyEntries);

    [Fact]
    public void Turning_the_log_on_starts_the_file_with_the_app_the_system_and_the_language()
    {
        var diagnostics = Diagnostics();
        Assert.False(diagnostics.HasContent);
        Assert.Empty(diagnostics.Read());
        Assert.True(diagnostics.SetEnabled(true));
        Assert.True(_log.IsEnabled);
        Assert.True(diagnostics.HasContent);
        var line = Assert.Single(Lines());
        Assert.EndsWith("\"e\":\"log.start\",\"schema\":1,\"app\":\"eSemnBun\",\"version\":\"0.2.20+87b323337a2b\",\"platform\":\"Windows-10.0.26100\",\"language\":\"ru\"}", line, StringComparison.Ordinal);
    }

    [Fact]
    public void Turning_the_log_off_stops_writing_and_keeps_the_file()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        Assert.True(diagnostics.SetEnabled(false));
        Assert.False(_log.IsEnabled);
        diagnostics.ShownError(new IOException("ignored"));
        Assert.Single(Lines());
        Assert.True(diagnostics.HasContent);
    }

    [Fact]
    public void Deleting_removes_the_file_and_a_log_that_is_on_starts_a_new_one()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        diagnostics.ShownError(new CardException(CardErrorKind.NoCard, "no card"));
        Assert.Equal(2, Lines().Length);
        diagnostics.Delete(enabled: true);
        Assert.Contains("\"e\":\"log.start\"", Assert.Single(Lines()), StringComparison.Ordinal);
        Assert.True(_log.IsEnabled);

        diagnostics.SetEnabled(false);
        diagnostics.Delete(enabled: false);
        Assert.False(File.Exists(LogFile));
        Assert.False(diagnostics.HasContent);
        Assert.False(_log.IsEnabled);
    }

    [Fact]
    public void An_error_the_person_saw_is_logged_as_its_code_and_nothing_else()
    {
        var diagnostics = Diagnostics();
        diagnostics.SetEnabled(true);
        diagnostics.ShownError(new CardException(CardErrorKind.Format, PdfSigningFailure.Encrypted));
        diagnostics.ShownError(new CardException(CardErrorKind.WrongPin, "PIN wrong, 2 left", 0x63C2, 2));
        diagnostics.ShownError(new IOException(@"C:\Users\Ion Popescu\Documents\contract secret.pdf is in use"));
        var lines = Lines();
        Assert.Equal(4, lines.Length);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"pdf.encrypted\"}", lines[1], StringComparison.Ordinal);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"card.wrong-pin.2\"}", lines[2], StringComparison.Ordinal);
        Assert.EndsWith("\"e\":\"ui.error\",\"error\":\"other.IOException\"}", lines[3], StringComparison.Ordinal);
        var whole = string.Join("\n", lines);
        Assert.DoesNotContain("Popescu", whole, StringComparison.Ordinal);
        Assert.DoesNotContain("contract", whole, StringComparison.Ordinal);
        Assert.DoesNotContain("protected", whole, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("ro-RO", "ro")]
    [InlineData("EN-us", "en")]
    [InlineData("", "ro")]
    public void The_language_is_its_two_letters(string name, string expected)
    {
        Diagnostics(name).SetEnabled(true);
        Assert.Contains($"\"language\":\"{expected}\"}}", Assert.Single(Lines()), StringComparison.Ordinal);
    }

    [Fact]
    public void A_device_report_starts_with_the_apps_line()
    {
        var diagnostics = Diagnostics();
        Assert.Equal("app eSemnBun 0.2.20+87b323337a2b Windows-10.0.26100", diagnostics.AppLine);
        Assert.Equal("app eSemnBun 0.2.20+87b323337a2b Windows-10.0.26100\nreader ACS-ACR39U\natr 3B", diagnostics.Report("reader ACS-ACR39U\natr 3B"));
        // A version that is not a code is not written as it stands.
        Assert.Equal("app eSemnBun invalid Windows-10.0.0",
            new AppDiagnostics(LogFile, "0.2 beta (Ion)", new Version(10, 0), () => "ro", _log).AppLine);
    }

    [Fact]
    public void A_file_that_cannot_be_written_leaves_the_log_off()
    {
        // The folder's name is taken by a file: the log cannot be created there.
        File.WriteAllText(Path.Combine(_folder, "diagnostics"), "");
        var diagnostics = Diagnostics();
        Assert.False(diagnostics.SetEnabled(true));
        Assert.False(_log.IsEnabled);
        Assert.False(diagnostics.HasContent);
    }
}
