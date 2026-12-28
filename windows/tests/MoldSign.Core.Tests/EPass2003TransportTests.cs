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
}
