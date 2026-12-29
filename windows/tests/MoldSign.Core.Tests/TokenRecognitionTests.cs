using System.Text.Json;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>Phase TOK: the C# table equals spec/tokens/token-families.json, its vectors hold, and the gate sends no APDU.</summary>
public class TokenRecognitionTests
{
    private const string EPass2003Atr = "3B9F958131FE9F006646530500000071DF000000000000";
    private const string CosmoXAtr = "3BDF96008131FE4580738421E0574D44415F415350810F78";

    private static JsonElement Spec() => JsonDocument.Parse(
        File.ReadAllText(Path.Combine(VectorFile.RepoRoot, "spec", "tokens", "token-families.json"))).RootElement;

    [Fact]
    public void Table_matches_the_spec()
    {
        var fromSpec = new List<string>();
        foreach (var family in Spec().GetProperty("families").EnumerateArray())
        {
            var id = family.GetProperty("id").GetString()!;
            var known = Enum.GetValues<TokenFamily>().Single(f => f.Id() == id);
            Assert.Equal(family.GetProperty("name").GetString(), known.DisplayName());
            foreach (var pattern in family.GetProperty("patterns").EnumerateArray())
                fromSpec.Add($"{id} {pattern.GetProperty("atr").GetString()} {pattern.GetProperty("mask").GetString()}");
        }
        var table = TokenRecognizer.Patterns
            .Select(p => $"{p.Family.Id()} {Hex.Encode(p.Pattern.Atr)} {Hex.Encode(p.Pattern.Mask)}").ToList();
        Assert.Equal(fromSpec, table);
    }

    [Fact]
    public void Vectors_hold()
    {
        var vectors = Spec().GetProperty("vectors").EnumerateArray().ToList();
        Assert.NotEmpty(vectors);
        foreach (var vector in vectors)
        {
            var expected = vector.GetProperty("family").ValueKind == JsonValueKind.Null ? null : vector.GetProperty("family").GetString();
            var atr = Hex.Decode(vector.GetProperty("atr").GetString()!);
            var actual = TokenRecognizer.Family(atr)?.Id();
            Assert.Equal(expected, actual);
            if (expected == "idprime")
            {
                var profile = vector.TryGetProperty("profile", out var value) ? value.GetString() : null;
                Assert.Equal(profile, TokenRecognizer.IDPrimeProfileFor(atr)?.ToString(), ignoreCase: true);
                Assert.Equal(profile is not null, TokenRecognizer.SupportsSigning(atr));
            }
        }
        Assert.Null(TokenRecognizer.Family(null));
    }

    [Fact]
    public void A_recognized_token_gets_no_apdu_when_enabled()
    {
        var token = new RecordingTransport(Hex.Decode(EPass2003Atr));
        var service = new SigningService(() => token) { ExperimentalTokens = true };

        var e = Assert.Throws<CardException>(() => service.Certificate());

        Assert.Equal(CardErrorKind.UnsupportedToken, e.Kind);
        Assert.Contains("Feitian ePass2003", e.Message);
        Assert.Empty(token.Sent);
        Assert.True(token.Disposed);
    }

    [Fact]
    public void Disabled_native_support_refuses_a_known_token_before_any_APDU()
    {
        var token = new RecordingTransport(Hex.Decode(EPass2003Atr));
        var service = new SigningService(() => token) { NativeTokensEnabled = false };

        Assert.False(service.ExperimentalTokens);
        var e = Assert.Throws<CardException>(() => service.Certificate());

        Assert.Equal(CardErrorKind.UnsupportedToken, e.Kind);
        Assert.Empty(token.Sent);
    }

    [Fact]
    public void The_eid_is_never_a_token()
    {
        var eid = new RecordingTransport(Hex.Decode(CosmoXAtr));
        var service = new SigningService(() => eid) { ExperimentalTokens = true };

        var e = Assert.Throws<CardException>(() => service.Certificate());

        Assert.NotEqual(CardErrorKind.UnsupportedToken, e.Kind);
        Assert.NotEmpty(eid.Sent);
    }

    [Fact]
    public void A_transport_without_an_atr_keeps_the_eid_path()
    {
        var plain = new PlainTransport();
        var service = new SigningService(() => plain) { ExperimentalTokens = true };

        var e = Assert.Throws<CardException>(() => service.Certificate());

        Assert.NotEqual(CardErrorKind.UnsupportedToken, e.Kind);
        Assert.NotEmpty(plain.Sent);
    }

    [Fact]
    public void An_unknown_family_value_is_refused()
    {
        Assert.Throws<ArgumentOutOfRangeException>(() => ((TokenFamily)42).Id());
        Assert.Throws<ArgumentOutOfRangeException>(() => ((TokenFamily)42).DisplayName());
    }

    [Fact]
    public void The_cli_flag_turns_recognition_on()
    {
        Assert.True(MoldSign.Cli.CliOptions.Parse(["--experimental-tokens", "readers"]).ExperimentalTokens);
        Assert.False(MoldSign.Cli.CliOptions.Parse(["readers"]).ExperimentalTokens);
    }

    [Fact]
    public void Native_usb_defaults_on_without_granting_either_installed_client()
    {
        var path = Path.Combine(Path.GetTempPath(), $"esemnbun-prefs-{Guid.NewGuid():N}.json");
        try
        {
            var store = new DesktopPreferenceStore(path);
            var fresh = store.Load<AppLikePreferences>();
            Assert.True(fresh.NativeTokensEnabled);
            Assert.True(fresh.ExperimentalTokensEnabled);
            Assert.False(fresh.SafeNetClientEnabled);
            Assert.False(fresh.CryptoMateClientEnabled);
            File.WriteAllText(path, """{"ExperimentalTokensEnabled":false,"SafeNetClientEnabled":true,"CryptoMateClientEnabled":true}""");
            var older = store.Load<AppLikePreferences>();
            Assert.False(older.ExperimentalTokensEnabled);
            Assert.False(older.NativeTokensEnabled);
            Assert.False(older.SafeNetClientEnabled);
            Assert.False(older.CryptoMateClientEnabled);
            older.ExperimentalTokensEnabled = false;
            store.Save(older);
            Assert.False(store.Load<AppLikePreferences>().ExperimentalTokensEnabled);
            Assert.False(store.Load<DesktopPreferences>().ExperimentalTokensEnabled);
            Assert.False(store.Load<DesktopPreferences>().NativeTokensEnabled);
            older.ExperimentalTokensEnabled = true;
            older.SafeNetClientEnabled = true;
            store.Save(older);
            var enabled = store.Load<AppLikePreferences>();
            Assert.True(enabled.ExperimentalTokensEnabled);
            Assert.False(enabled.NativeTokensEnabled); // changing a client permission does not turn native USB back on
            Assert.True(enabled.SafeNetClientEnabled);
            Assert.False(enabled.CryptoMateClientEnabled);
        }
        finally
        {
            File.Delete(path);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void An_explicit_stable_native_choice_is_independent_of_the_old_client_gate(bool native)
    {
        var path = Path.Combine(Path.GetTempPath(), $"esemnbun-prefs-{Guid.NewGuid():N}.json");
        try
        {
            File.WriteAllText(path, $$"""{"NativeTokensEnabled":{{native.ToString().ToLowerInvariant()}},"ExperimentalTokensEnabled":true,"SafeNetClientEnabled":true}""");
            var settings = new DesktopPreferenceStore(path).Load<DesktopPreferences>();
            Assert.Equal(native, settings.NativeTokensEnabled);
            Assert.True(settings.SafeNetClientEnabled);
            settings.NativeTokensEnabled = !native;
            new DesktopPreferenceStore(path).Save(settings);
            Assert.Equal(!native, new DesktopPreferenceStore(path).Load<DesktopPreferences>().NativeTokensEnabled);
        }
        finally { File.Delete(path); }
    }

    private sealed class AppLikePreferences : DesktopPreferences { }

    /// <summary>No <see cref="ICardTransport.Atr"/> member: the interface default (no ATR known).</summary>
    private sealed class PlainTransport : ICardTransport
    {
        public List<byte[]> Sent { get; } = [];
        public string ReaderName => "Plain reader";

        public byte[] Transmit(byte[] apdu)
        {
            Sent.Add(apdu);
            return [0x6A, 0x82];
        }

        public void Dispose() { }
    }

    /// <summary>Answers every APDU with 6A82, like a token asked for the IAS/ECC application.</summary>
    private sealed class RecordingTransport(byte[] atr) : ICardTransport
    {
        public List<byte[]> Sent { get; } = [];
        public bool Disposed { get; private set; }
        public string ReaderName => "Recording reader";
        public byte[]? Atr => atr;

        public byte[] Transmit(byte[] apdu)
        {
            Sent.Add(apdu);
            return [0x6A, 0x82];
        }

        public void Dispose() => Disposed = true;
    }
}
