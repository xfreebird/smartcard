using System.Text.Json;

namespace MoldSign.Core.Tests;

public sealed class EPass2003TransportTests
{
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Profile_mismatch_stops_before_handshake(bool tdea)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var token = new SimulatedEPass2003(identity, tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128);
        token.Atr = tdea ? Hex.Decode("3B9F958131FE9F006646530540081871DF000000000053") : EPass2003Card.TdeaAtr;
        Assert.Throws<CardException>(() => new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]));
        Assert.Equal(1, token.Calls);
        Assert.Equal(0, token.PinAttempts);
    }

    [Fact]
    public void Company_is_read_from_subject_O_and_only_display_drops_IDNO()
    {
        var subject = new System.Security.Cryptography.X509Certificates.X500DistinguishedName("CN=TEST, O=EXEMPLU 1234567890123");
        var issued = CertificateOrganization.Read(subject);
        Assert.Equal("EXEMPLU 1234567890123", issued);
        Assert.Equal("EXEMPLU", CertificateOrganization.Display(issued));
        Assert.Null(CertificateOrganization.Read(new System.Security.Cryptography.X509Certificates.X500DistinguishedName("CN=TEST")));
        Assert.Equal("Example 1234", CertificateOrganization.Display("Example 1234"));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Shared_vectors_authenticate_both_profiles(bool tdea)
    {
        var cipher = tdea ? EPass2003Cipher.Tdea : EPass2003Cipher.Aes128;
        var vector = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors",
            tdea ? "epass2003-tdea.json" : "epass2003.json"))).RootElement;
        byte[] Bytes(string key) => Hex.Decode(vector.GetProperty(key).GetString()!);
        var (command, key) = EPass2003Channel.Handshake(Bytes("host"), Bytes("initializeResponse"), cipher);
        Assert.Equal(Bytes("authenticate"), command);
        byte[] counter = [.. command.AsSpan(command.Length - 8), .. new byte[EPass2003Crypto.BlockSize(cipher) - 8]];
        foreach (var name in new[] { "select", "challenge", "external", "mse", "pso" })
        {
            counter[counter.Length - 1]++;
            var reply = Hex.Decode(vector.GetProperty(name).GetProperty("reply").GetString()!);
            var plain = EPass2003Channel.Unwrap(reply, key, counter, cipher);
            if (name == "pso") Assert.Equal(Enumerable.Range(0, 256).Select(i => (byte)i), plain);
            reply[reply.Length - 3] ^= 1;
            Assert.Throws<CardException>(() => EPass2003Channel.Unwrap(reply, key, counter, cipher));
        }
        Assert.Null(EPass2003Channel.CipherFor([0x90, 0]));
    }

    [Fact]
    public void User_pin_limit_never_claims_remaining_or_continues_to_signing()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var vectors = JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "epass2003.json")));
        var digestInfo = Hex.Decode(vectors.RootElement.GetProperty("digestInfo").GetString()!);
        var pin = vectors.RootElement.GetProperty("syntheticPIN").GetString()!;
        foreach (var cipher in new[] { EPass2003Cipher.Aes128, EPass2003Cipher.Tdea })
        foreach (byte maximum in new byte[] { 1, 7, 15 })
        foreach (byte other in new byte[] { 0, 1, 255 })
        {
            using var token = new SimulatedEPass2003(identity, cipher) { IsLocalReader = true };
            token.Objects.Files[0x9F00] = [maximum, other];
            var card = new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]);
            var status = card.ReadUserPinLimit(token.ReaderName, identity.Certificate);
            Assert.Equal(new TokenPinRetries(Maximum: maximum), status);
            Assert.False(status.HasExactRemaining);
            Assert.Null(status.Value);
            Assert.Equal(TokenPinCounterMeaning.Unknown, status.Meaning);
            Assert.Equal(1, token.SelectedFiles.Count(file => file == 0x9F00));
            var calls = token.Calls;
            Assert.Throws<CardException>(() => card.ReadUserPinLimit(token.ReaderName, identity.Certificate));
            Assert.Throws<CardException>(() => card.Sign(digestInfo, pin, identity.Certificate));
            Assert.Equal(calls, token.Calls);
            Assert.Equal(0, token.PinChallenges);
            Assert.Equal(0, token.PinAttempts);
            Assert.Equal(0, identity.SignCalls);
            Assert.Equal(0, token.PowerCycles);
            Assert.False(token.Exclusive);
            Assert.False(token.Disposed); // The Windows transport remains caller-owned.
            Assert.Equal(2, token.Transactions);
            Assert.Equal(1, token.Unpowers);
        }
    }

    [Theory]
    [InlineData("reader")]
    [InlineData("empty-reader")]
    [InlineData("remote")]
    [InlineData("certificate")]
    [InlineData("changed-atr")]
    [InlineData("disabled")]
    public void User_pin_limit_rejects_mismatched_target_before_reading(string mismatch)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var token = new SimulatedEPass2003(identity) { IsLocalReader = mismatch != "remote" };
        token.Objects.Files[0x9F00] = [7, 1];
        var card = new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]);
        if (mismatch == "changed-atr") token.Atr = [0x3B, 0];
        var calls = token.Calls;
        var reader = mismatch == "reader" ? "other" : mismatch == "empty-reader" ? "" : token.ReaderName;
        Assert.Throws<CardException>(() => card.ReadUserPinLimit(reader,
            mismatch == "certificate" ? [] : identity.Certificate, () =>
            {
                if (mismatch == "disabled") throw new CardException(CardErrorKind.CardChanged, "Disabled fixture");
            }));
        Assert.Equal(calls, token.Calls);
        Assert.DoesNotContain((ushort)0x9F00, token.SelectedFiles);
        Assert.Equal(0, token.PinChallenges);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(0, identity.SignCalls);
        Assert.Equal(0, token.PowerCycles);
        Assert.False(token.Exclusive);
    }

    [Fact]
    public void User_pin_limit_fails_closed_for_missing_or_unusable_metadata()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        byte[]?[] files = [null, [5], [0, 9], [16, 9], [5, 9, 0]];
        foreach (var file in files)
        {
            using var token = new SimulatedEPass2003(identity) { IsLocalReader = true };
            if (file is null) token.Objects.Files.Remove(0x9F00);
            else token.Objects.Files[0x9F00] = file;
            var card = new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]);
            Assert.Throws<CardException>(() => card.ReadUserPinLimit(token.ReaderName, identity.Certificate));
            token.Objects.Files[0x9F00] = [7, 1];
            var calls = token.Calls;
            Assert.Throws<CardException>(() => card.ReadUserPinLimit(token.ReaderName, identity.Certificate));
            Assert.Equal(calls, token.Calls);
            Assert.Equal(0, token.PinChallenges);
            Assert.Equal(0, token.PinAttempts);
            Assert.Equal(0, identity.SignCalls);
            Assert.Equal(0, token.PowerCycles);
            Assert.False(token.Exclusive);
            Assert.Equal(1, token.Unpowers);
        }
    }

    [Fact]
    public void User_pin_limit_rebinds_live_certificate_before_selecting_metadata()
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var changed = new SigningCoreTests.TestIdentity();
        using var token = new SimulatedEPass2003(identity) { IsLocalReader = true };
        var card = new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]);
        token.Objects = new EPass2003Files(changed.Certificate);
        token.Objects.Files[0x9F00] = [7, 1];
        var error = Assert.Throws<CardException>(() => card.ReadUserPinLimit(token.ReaderName, identity.Certificate));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.DoesNotContain((ushort)0x9F00, token.SelectedFiles);
        Assert.Equal(0, token.PinChallenges);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(0, identity.SignCalls);
        Assert.Equal(0, changed.SignCalls);
        Assert.False(token.Exclusive);
        Assert.Equal(1, token.Unpowers);
    }

    [Theory]
    [InlineData(2)]
    [InlineData(3)]
    public void User_pin_limit_rechecks_permission_before_and_after_metadata(int revokedCheck)
    {
        using var identity = new SigningCoreTests.TestIdentity();
        using var token = new SimulatedEPass2003(identity) { IsLocalReader = true };
        token.Objects.Files[0x9F00] = [7, 1];
        var card = new EPass2003Card(token, true, identity.Chain[0], identity.Chain[1]);
        var checks = 0;
        Assert.Throws<CardException>(() => card.ReadUserPinLimit(token.ReaderName, identity.Certificate, () =>
        {
            if (++checks == revokedCheck) throw new CardException(CardErrorKind.CardChanged, "Disabled fixture");
        }));
        Assert.Equal(revokedCheck, checks);
        Assert.Equal(revokedCheck == 2 ? 0 : 1, token.SelectedFiles.Count(file => file == 0x9F00));
        Assert.Equal(0, token.PinChallenges);
        Assert.Equal(0, token.PinAttempts);
        Assert.Equal(0, identity.SignCalls);
        Assert.Equal(0, token.PowerCycles);
        Assert.False(token.Exclusive);
        Assert.Equal(1, token.Unpowers);
    }
}
