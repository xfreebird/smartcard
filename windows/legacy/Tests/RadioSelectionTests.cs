using MoldSign.Core;

namespace MoldSign.Legacy.Tests;

public sealed class RadioSelectionTests
{
    [Fact]
    public void FactoriesDoNotAccessHardwareOrRequireAnInstalledClient()
    {
        // These tests also run on macOS, with neither Windows nor a vendor DLL.
        Assert.NotNull(LegacyPhoneRadio.Create(LegacyPhoneAdapter.WindowsGatt));
        Assert.NotNull(LegacyPhoneRadio.Create(LegacyPhoneAdapter.Broadcom));
        Assert.NotNull(LegacyPhoneRadio.Create(LegacyPhoneAdapter.Bled112, "COM3"));
    }

    [Fact]
    public void MissingSelectionOrPortCannotChooseAnotherStack()
    {
        Assert.Throws<ArgumentException>(() => LegacyPhoneRadio.Create(LegacyPhoneAdapter.None));
        Assert.Throws<ArgumentException>(() => LegacyPhoneRadio.Create((LegacyPhoneAdapter)99));
        Assert.Throws<ArgumentException>(() => LegacyPhoneRadio.Create(LegacyPhoneAdapter.Bled112));
    }
}
