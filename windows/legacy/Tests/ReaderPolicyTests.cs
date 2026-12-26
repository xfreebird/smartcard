using System.Runtime.InteropServices;
using System.Text.Json;

namespace MoldSign.Core.Tests;

public sealed class ReaderPolicyTests
{
    [Fact]
    public void Only_one_exact_reader_name_is_accepted()
    {
        List<string> readers = ["Fixture Reader 1", "Fixture Reader 10", "Duplicated", "Duplicated", "Bad\0name"];
        Assert.Equal(["Fixture Reader 1"], LegacyReaders.ExactMatch(readers, "Fixture Reader 1"));
        foreach (var name in new[] { null, "", "missing", "Fixture Reader", "Fixture reader 1", "Duplicated", "Bad\0name" })
        {
            var error = Assert.Throws<CardException>(() => LegacyReaders.ExactMatch(readers, name));
            Assert.Equal(CardErrorKind.NoReader, error.Kind);
        }
    }

    [Fact]
    public void PCSC_layout_and_protocol_are_explicit()
    {
#pragma warning disable CA1416 // Inspect managed structs only, without loading winscard.dll.
        Assert.Equal(IntPtr.Size == 8 ? 64 : 56, Marshal.SizeOf<WinSCardNative.ScardReaderState>());
        foreach (uint protocol in new uint[] { 1, 2 })
        {
            var request = WinSCardNative.PciFor(protocol);
            Assert.Equal(protocol, request.dwProtocol);
            Assert.Equal(8u, request.cbPciLength);
        }
        Assert.Throws<CardException>(() => WinSCardNative.PciFor(0));
        Assert.IsType<ReaderBusyException>(WinSCardTransport.Map(WinSCardNative.SCARD_E_SHARING_VIOLATION,
            "SCardConnect", noCardByDefault: true).InnerException);
#pragma warning restore CA1416
    }

    [Fact]
    public void Connected_status_checks_UTF16_aliases_and_returns_only_the_reported_ATR()
    {
        const string names = "Alias\0Cititor ș 1\0\0";
        var atr = new byte[] { 0x3B, 0, 0xFF };
        foreach (uint protocol in new uint[] { 1, 2 })
        {
#pragma warning disable CA1416 // Pure result validation, without loading winscard.dll.
            var result = WinSCardNative.CheckedAtr("Cititor ș 1", protocol, 0,
                (names + "unused").ToCharArray(), (uint)names.Length, 6, protocol, atr, 2);
#pragma warning restore CA1416
            Assert.Equal(new byte[] { 0x3B, 0 }, result);
        }
    }

    [Fact]
    public void Connected_status_rejects_errors_changed_readers_or_protocols_and_invalid_lengths()
    {
        const string names = "Reader 1\0\0";
        var atr = new byte[32];
#pragma warning disable CA1416 // Pure result validation, without loading winscard.dll.
        byte[] Read(int result = 0, string aliases = names, uint? count = null, uint state = 6,
            uint protocol = 2, uint active = 2, uint length = 32) =>
            WinSCardNative.CheckedAtr("Reader 1", active, result, aliases.ToCharArray(), count ?? (uint)aliases.Length,
                state, protocol, atr, length);
#pragma warning restore CA1416

        Assert.Equal(32, Read().Length);
        var removed = Assert.Throws<CardException>(() => Read(result: unchecked((int)0x80100069)));
        Assert.Equal(CardErrorKind.NoCard, removed.Kind);
        foreach (var namesList in new[] { "Reader 10\0", "reader 1\0", "Reader 1\0Reader 1\0", "Reader 1\0\0Other\0" })
            Assert.Equal(CardErrorKind.CardChanged, Assert.Throws<CardException>(() => Read(aliases: namesList)).Kind);
        Assert.Throws<CardException>(() => Read(state: 5));
        Assert.Throws<CardException>(() => Read(protocol: 1));
        Assert.Throws<CardException>(() => Read(protocol: 0, active: 0));
        foreach (var count in new uint[] { 0, 8, 11, uint.MaxValue })
            Assert.Throws<CardException>(() => Read(count: count));
        foreach (var length in new uint[] { 0, 1, 33, uint.MaxValue })
            Assert.Throws<CardException>(() => Read(length: length));
    }

    [Fact]
    public void Families_and_supported_IDPrime_profiles_follow_the_shared_ATR_vectors()
    {
        var path = Path.Combine(VectorFile.RepoRoot, "spec", "tokens", "token-families.json");
        using var document = JsonDocument.Parse(File.ReadAllBytes(path));
        foreach (var sample in document.RootElement.GetProperty("vectors").EnumerateArray())
        {
            var atr = Hex.Decode(sample.GetProperty("atr").GetString()!);
            var expected = sample.GetProperty("family").GetString();
            Assert.Equal(expected, TokenRecognizer.Family(atr)?.Id());
            if (expected == "idprime")
            {
                var profile = sample.TryGetProperty("profile", out var value) ? value.GetString() : null;
                Assert.Equal(profile, TokenRecognizer.IDPrimeProfileFor(atr)?.ToString(), ignoreCase: true);
                Assert.Equal(profile is not null, TokenRecognizer.SupportsSigning(atr));
            }
        }
    }
}
