using System.Runtime.Serialization;
using System.Xml.Linq;

namespace MoldSign.Core.Tests;

public sealed class TokenPreferenceTests
{
    [Fact]
    public void Native_usb_defaults_on_and_only_explicit_choices_restore_client_permissions()
    {
        var settings = new AppPreferences();
        Assert.True(settings.NativeTokensEnabled);
        Assert.True(settings.ExperimentalTokens);
        Assert.False(settings.SafeNetClient);
        Assert.False(settings.CryptoMateClient);
        Assert.True(Reload(settings, omitUsbSwitch: true, omitNative: true).NativeTokensEnabled);

        settings.ExperimentalTokens = false;
        Assert.False(Reload(settings).ExperimentalTokens);
        Assert.False(Reload(settings, omitNative: true).NativeTokensEnabled);
        settings.ExperimentalTokens = true;
        settings.CryptoMateClient = true;
        var enabled = Reload(settings);
        Assert.True(enabled.ExperimentalTokens);
        Assert.True(enabled.CryptoMateClient);
        Assert.False(enabled.SafeNetClient);

        settings.SafeNetClient = true;
        var older = Reload(settings, omitUsbSwitch: true);
        Assert.True(older.ExperimentalTokens);
        Assert.False(older.SafeNetClient);
        Assert.False(older.CryptoMateClient);
        settings.ExperimentalTokens = false;
        var beforeDefaultChange = Reload(settings, omitMigration: true);
        Assert.False(beforeDefaultChange.ExperimentalTokens);
        Assert.False(beforeDefaultChange.SafeNetClient);
        Assert.False(Reload(new AppPreferences { ExperimentalTokens = false }).ExperimentalTokens);
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Stable_native_support_is_persisted_independently_of_installed_clients(bool native)
    {
        var settings = new AppPreferences { NativeTokensEnabled = native, ExperimentalTokens = true, SafeNetClient = true };
        var restored = Reload(settings);
        Assert.Equal(native, restored.NativeTokensEnabled);
        Assert.True(restored.SafeNetClient);
        settings.ExperimentalTokens = false;
        Assert.Equal(native, Reload(settings).NativeTokensEnabled);
    }

    [Fact]
    public void MPass_with_SafeNet_is_on_by_default_and_ignores_the_older_installed_client_choice()
    {
        Assert.True(new AppPreferences().NativeSafeNetMpass);
        Assert.False(Reload(new AppPreferences { NativeSafeNetMpass = false }).NativeSafeNetMpass);
        var serializer = new DataContractSerializer(typeof(AppPreferences));
        using var data = new MemoryStream();
        serializer.WriteObject(data, new AppPreferences { NativeSafeNetMpass = false });
        data.Position = 0;
        var root = XElement.Load(data);
        // Settings of an earlier version: only the old name, saved as off.
        root.Element(root.Name.Namespace + nameof(AppPreferences.NativeSafeNetMpass))!.Name = root.Name.Namespace + "SafeNetMpass";
        using var older = root.CreateReader();
        Assert.True(((AppPreferences)serializer.ReadObject(older)!).NativeSafeNetMpass);
    }

    private static AppPreferences Reload(AppPreferences settings, bool omitUsbSwitch = false, bool omitMigration = false, bool omitNative = false)
    {
        var serializer = new DataContractSerializer(typeof(AppPreferences));
        using var data = new MemoryStream();
        serializer.WriteObject(data, settings);
        data.Position = 0;
        var root = XElement.Load(data);
        if (omitUsbSwitch) root.Element(root.Name.Namespace + nameof(AppPreferences.ExperimentalTokens))!.Remove();
        if (omitMigration) root.Element(root.Name.Namespace + nameof(AppPreferences.NativeTokenDefaultsVersion))!.Remove();
        if (omitNative) root.Element(root.Name.Namespace + nameof(AppPreferences.NativeTokensEnabled))!.Remove();
        using var reader = root.CreateReader();
        return (AppPreferences)serializer.ReadObject(reader)!;
    }
}
