using System.Runtime.Serialization;
using System.Xml.Linq;

namespace MoldSign.Core.Tests;

public sealed class TokenPreferenceTests
{
    [Fact]
    public void Native_usb_defaults_on_and_only_explicit_choices_restore_client_permissions()
    {
        var settings = new AppPreferences();
        Assert.True(settings.ExperimentalTokens);
        Assert.False(settings.SafeNetClient);
        Assert.False(settings.CryptoMateClient);

        settings.ExperimentalTokens = false;
        Assert.False(Reload(settings).ExperimentalTokens);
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
    }

    private static AppPreferences Reload(AppPreferences settings, bool omitUsbSwitch = false)
    {
        var serializer = new DataContractSerializer(typeof(AppPreferences));
        using var data = new MemoryStream();
        serializer.WriteObject(data, settings);
        data.Position = 0;
        var root = XElement.Load(data);
        if (omitUsbSwitch) root.Element(root.Name.Namespace + nameof(AppPreferences.ExperimentalTokens))!.Remove();
        using var reader = root.CreateReader();
        return (AppPreferences)serializer.ReadObject(reader)!;
    }
}
