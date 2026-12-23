using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

public class DemoSessionTests
{
    [Fact]
    public void HappySigningAndVerificationUseOnlyFictionalFixturesWithoutPinOrCryptoSignature()
    {
        using var demo = new DemoSession();
        var input = demo.Documents[0];
        var before = File.ReadAllBytes(input);
        var signed = demo.Sign(input, SignatureFormat.PadesT, XadesPackaging.Detached,
            _ => throw new Exception("Demo must not request a PIN"), reader: "Demo reader 2");
        var output = Assert.Single(signed.OutputFiles);
        Assert.Contains("DEMO-NOT-SIGNED", output);
        Assert.NotEqual(input, output);
        Assert.Equal(before, File.ReadAllBytes(input));
        Assert.Equal("ISTRATI ELENA", signed.Certificate.CommonName);
        Assert.Equal("DEMO", signed.Format);
        Assert.Empty(Validator.ValidatePdf(File.ReadAllBytes(output))); // no real PDF signature
        var report = Assert.Single(demo.Verify(output));
        Assert.Equal("DEMO", report.Kind);
        Assert.Equal(Verdict.Valid, report.Verdict); // explicitly simulated happy-state model
    }

    [Fact]
    public void ArbitraryDocumentsAreRejectedWithoutReadingOrChangingThem()
    {
        using var demo = new DemoSession();
        var outside = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".pdf");
        File.WriteAllText(outside, "PRIVATE SAMPLE - MUST REMAIN UNCHANGED");
        try
        {
            using (var locked = File.Open(outside, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            {
                Assert.False(demo.Owns(outside));
                Assert.Throws<InvalidOperationException>(() => demo.Sign(outside, SignatureFormat.PadesT,
                    XadesPackaging.Detached, _ => throw new Exception("No credential access")));
                Assert.Throws<InvalidOperationException>(() => demo.Verify(outside));
                Assert.Throws<InvalidOperationException>(() => demo.Verify(demo.Documents[0], [outside]));
            }
            Assert.Equal("PRIVATE SAMPLE - MUST REMAIN UNCHANGED", File.ReadAllText(outside));
        }
        finally { File.Delete(outside); }
    }

    [Fact]
    public void XmlOutputIsClearlySimulatedAndHasNoDigitalSignatureElement()
    {
        using var demo = new DemoSession();
        var result = demo.Sign(demo.Documents[1], SignatureFormat.XadesT, XadesPackaging.Detached,
            _ => throw new Exception("No credential access"));
        var xml = File.ReadAllText(Assert.Single(result.OutputFiles));
        Assert.Contains("legallyValid=\"false\"", xml);
        Assert.DoesNotContain("<ds:Signature", xml);
        Assert.DoesNotContain("SignatureValue", xml);
    }

    // DemoSession compiles its screenshot states into a Debug build only (#if DEBUG there). The tests are built in the
    // configuration of the library they test, so this says which of the two that library is.
    private static bool ScreenshotStatesAreBuilt =>
#if DEBUG
        true;
#else
        false;
#endif

    /// <summary>
    /// The verification states for screenshots exist in a Debug build only. There they need every capture variable and
    /// answer only for the session's own samples. A Release build has none of them: whatever the variables say, a
    /// sample gets the demonstration's report. In both, a file that is not the session's own is refused unread.
    /// </summary>
    [Fact]
    public void DebugScreenshotFixturesNeedEveryCaptureVariableAndStayOnSampleFiles()
    {
        string[] names = ["MSIGN_SCREENSHOT_CAPTURE", "MSIGN_DEMO_CARDS", "MSIGN_DEMO_VERIFY"];
        var previous = names.ToDictionary(name => name, Environment.GetEnvironmentVariable);
        using var demo = new DemoSession();
        var sample = demo.Documents[0];
        var outside = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".pdf");
        File.WriteAllText(outside, "PRIVATE SAMPLE - MUST REMAIN UNCHANGED");
        void IsTheDemonstrationReport(string state)
        {
            var report = Assert.Single(demo.Verify(sample));
            Assert.True(report.Kind == "DEMO" && report.Signer == "FICTIONAL DEMO" && report.Level == "DEMO", state);
            Assert.True(report.Verdict == Verdict.Valid && report.Notes == "DEMO ONLY - NOT A DIGITAL SIGNATURE", state);
        }
        try
        {
            Environment.SetEnvironmentVariable("MSIGN_SCREENSHOT_CAPTURE", null);
            Environment.SetEnvironmentVariable("MSIGN_DEMO_CARDS", null);
            Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", "invalid");
            Assert.Equal("DEMO", Assert.Single(demo.Verify(sample)).Kind); // capture mode is off
            // One capture variable without the other is not capture mode either.
            Environment.SetEnvironmentVariable("MSIGN_SCREENSHOT_CAPTURE", "1");
            IsTheDemonstrationReport("capture without cards");
            Environment.SetEnvironmentVariable("MSIGN_SCREENSHOT_CAPTURE", null);
            Environment.SetEnvironmentVariable("MSIGN_DEMO_CARDS", "2");
            IsTheDemonstrationReport("cards without capture");
            Environment.SetEnvironmentVariable("MSIGN_SCREENSHOT_CAPTURE", "1");
            if (ScreenshotStatesAreBuilt)
            {
                foreach (var (state, verdict) in new[] { ("valid", Verdict.Valid), ("invalid", Verdict.Invalid), ("unknown", Verdict.Indeterminate) })
                {
                    Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", state);
                    var report = Assert.Single(demo.Verify(sample));
                    Assert.Equal(verdict, report.Verdict);
                    Assert.Equal("POPESCU ION", report.Signer);
                }
                Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", "unsigned");
                Assert.Empty(demo.Verify(sample));
                Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", "tampered");
                Assert.Throws<InvalidOperationException>(() => demo.Verify(sample));
                Assert.Throws<InvalidOperationException>(() => demo.Verify(Path.Combine(Path.GetTempPath(), "private.pdf")));
            }
            else
            {
                // Release: every state a Debug build knows, the one it refuses and one it never heard of are ignored.
                foreach (var state in (string[])["valid", "invalid", "unknown", "unsigned", "tampered", "VALID", "another state"])
                {
                    Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", state);
                    IsTheDemonstrationReport(state);
                }
            }
            // In either build, with capture mode on and whatever the state: a file that is not the session's own is
            // refused before it is opened. It is held open here without sharing, so a read or a write would fail
            // with another error than the refusal.
            using (File.Open(outside, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
            {
                foreach (var state in (string?[])["valid", "invalid", "unknown", "unsigned", "tampered", "another state", null])
                {
                    Environment.SetEnvironmentVariable("MSIGN_DEMO_VERIFY", state);
                    Assert.False(demo.Owns(outside));
                    Assert.Throws<InvalidOperationException>(() => demo.Verify(outside));
                    Assert.Throws<InvalidOperationException>(() => demo.Verify(sample, [outside]));
                    Assert.Throws<InvalidOperationException>(() => demo.Verify(Path.Combine(Path.GetTempPath(), "private.pdf")));
                    Assert.Throws<InvalidOperationException>(() => demo.Sign(outside, SignatureFormat.PadesT,
                        XadesPackaging.Detached, _ => throw new Exception("No credential access")));
                }
            }
            Assert.Equal("PRIVATE SAMPLE - MUST REMAIN UNCHANGED", File.ReadAllText(outside));
        }
        finally
        {
            foreach (var (name, value) in previous) Environment.SetEnvironmentVariable(name, value);
            File.Delete(outside);
        }
    }

    [Fact]
    public async Task DemoVaultRetainsNothingAndHasNoCredentialContainer()
    {
        var vault = new DemoPinVault();
        vault.Save("ignored-fictional-value", "fictional-card");
        Assert.False(vault.Contains("fictional-card"));
        Assert.Null(await vault.LoadAsync("fictional-card", "DEMO"));
        Assert.Empty(vault.SavedCards());
        vault.Delete("fictional-card"); vault.DeleteAll();
    }

    [Fact]
    public async Task PersistedDemoStopsHelperBeforeAnyHardwareSnapshot()
    {
        var preferences = new DesktopPreferences { DemoModeEnabled = true, OpenOnCardInsertion = true, OpenOnReaderInsertion = true };
        Assert.False(preferences.InsertionHelperEnabled);
        var watcher = new InsertionWatcher(new ForbiddenReaders(), new ForbiddenActivator(), () => preferences);
        Assert.False(await watcher.CheckAsync(CancellationToken.None));
    }
    [Fact]
    public void PersistentDemoFlagPreservesRealModeChoices()
    {
        var path = Path.Combine(Path.GetTempPath(), "demo-preferences-" + Guid.NewGuid().ToString("N"), "settings.json");
        try
        {
            var store = new DesktopPreferenceStore(path);
            store.Save(new DesktopPreferences { DemoModeEnabled = true, RememberPin = true, BridgeEnabled = true,
                OpenOnCardInsertion = true });
            var restored = store.Load<DesktopPreferences>();
            Assert.True(restored.DemoModeEnabled);
            Assert.True(restored.RememberPin);
            Assert.True(restored.BridgeEnabled);
            Assert.True(restored.OpenOnCardInsertion);
            Assert.False(restored.InsertionHelperEnabled);
            restored.DemoModeEnabled = false;
            store.Save(restored);
            Assert.True(store.Load<DesktopPreferences>().InsertionHelperEnabled);
        }
        finally { Directory.Delete(Path.GetDirectoryName(path)!, true); }
    }

    private sealed class ForbiddenReaders : IReaderSnapshotSource
    { public IReadOnlyList<ReaderStatus> Read() => throw new Exception("Demo must not enumerate hardware"); }
    private sealed class ForbiddenActivator : IApplicationActivator
    { public Task OpenAsync(CancellationToken token) => throw new Exception("Demo must not launch a real activation"); }
}
