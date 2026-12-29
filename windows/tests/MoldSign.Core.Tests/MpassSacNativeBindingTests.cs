using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class MpassSacNativeBindingTests
{
    [Theory]
    [InlineData(0, false)]
    [InlineData(1, false)]
    [InlineData(2, true)]
    public void Only_md940_user_metadata_qualifies_without_any_native_PIN_or_signature_command(int value, bool allowed)
    {
        using var identity = new TestIdentity(withSecond: true);
        using var simulated = new SimulatedIDPrime(identity, (IDPrimeProfile)value);
        var token = new IDPrimeCard(simulated, true, identity.Chain[0], identity.Chain[1]);
        var user = token.Certificates.First(der => !token.UsesSignaturePin(der));
        if (allowed)
        {
            var binding = token.MpassBinding(simulated.ReaderName, user);
            Assert.Equal(IDPrimeProfile.Md940, binding.Profile);
            Assert.Equal((byte)0x11, binding.PinReference);
            Assert.Equal(user, binding.Certificate);
            var signature = Assert.Single(token.Certificates, token.UsesSignaturePin);
            Assert.Throws<CardException>(() => token.MpassBinding(simulated.ReaderName, signature));
        }
        else Assert.Throws<CardException>(() => token.MpassBinding(simulated.ReaderName, user));
        Assert.Equal(0, simulated.PinAttempts + simulated.HashCommands);
    }
}
