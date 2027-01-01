using System.IO.Pipes;
using System.Text;
using MoldSign.Desktop;

namespace MoldSign.Core.Tests;

/// <summary>Desktop policies shared by the app and its helper: file processing, verification errors, preferences, activation.</summary>
public sealed class DesktopPolicyTests
{
    [Fact]
    public void Legacy_processors_encrypt_only_with_aes_256()
    {
        var processor = new LegacyProcessor();
        IPasswordFileProcessor contract = processor;
        Assert.Throws<NotSupportedException>(() => contract.Encrypt("in.bin", "parola", 128));
        Assert.Empty(processor.Calls);
        processor.Result = [7];
        Assert.Equal(new byte[] { 7 }, contract.Encrypt("in.bin", "parola", 256));
        Assert.Equal([("in.bin", FileProtectionOperation.Encrypt)], processor.Calls);
        processor.Result = null;
        Assert.Throws<InvalidOperationException>(() => contract.Encrypt("in.bin", "parola", 256));
    }

    [Fact]
    public void Password_processor_removal_overwrites_on_windows_only()
    {
        var path = Path.Combine(Path.GetTempPath(), Guid.NewGuid().ToString("N") + ".bin");
        File.WriteAllBytes(path, [1, 2, 3]);
        try
        {
            var processor = new PasswordFileProcessor();
            if (OperatingSystem.IsWindows())
            {
                Assert.Null(processor.Process(path, FileProtectionOperation.Remove, ""));
                Assert.False(File.Exists(path));
            }
            else
            {
                Assert.Throws<PlatformNotSupportedException>(() => processor.Process(path, FileProtectionOperation.Remove, ""));
                Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(path));
            }
        }
        finally { File.Delete(path); }
    }

    [Fact]
    public void Verification_failures_keep_their_kind()
    {
        var unsupported = new VerifyDocument(new Throwing(new NotImplementedException()), _ => true).Execute("a.xml");
        Assert.Equal(VerificationStatus.Unsupported, unsupported.Status);
        var failure = new InvalidOperationException("parser");
        var failed = new VerifyDocument(new Throwing(failure), _ => true).Execute("a.pdf");
        Assert.Equal(VerificationStatus.Failed, failed.Status);
        Assert.Same(failure, failed.Error);
        Assert.Null(failed.Verdict);
    }

    [Fact]
    public void Preferences_live_in_local_app_data_and_corrupt_files_fall_back_to_defaults()
    {
        Assert.Equal(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MoldSign", "settings.json"),
            DesktopPreferenceStore.DefaultPath);
        var directory = Directory.CreateTempSubdirectory("moldsign-preferences-");
        try
        {
            var path = Path.Combine(directory.FullName, "settings.json");
            File.WriteAllText(path, "{ not json");
            var restored = new DesktopPreferenceStore(path).Load<DesktopPreferences>();
            Assert.False(restored.DemoModeEnabled);
            Assert.Equal(new DesktopPreferences().InsertionHelperEnabled, restored.InsertionHelperEnabled);
        }
        finally { directory.Delete(true); }
    }

    [Fact]
    public void A_plain_start_follows_the_show_window_setting()
    {
        var preferences = new DesktopPreferences { FirstRunDone = true };
        Assert.True(preferences.ShowWindowAtLaunch); // the default: what the app did before the setting existed
        Assert.True(LaunchWindowPolicy.ShowsMainWindow(preferences, demo: false, atSignIn: false, asksForWindow: false));
        preferences.ShowWindowAtLaunch = false;
        Assert.False(LaunchWindowPolicy.ShowsMainWindow(preferences, demo: false, atSignIn: false, asksForWindow: false));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void A_start_that_asks_for_the_window_opens_it_and_a_start_at_sign_in_does_not(bool showWindowAtLaunch)
    {
        var preferences = new DesktopPreferences { FirstRunDone = true, ShowWindowAtLaunch = showWindowAtLaunch };
        Assert.True(LaunchWindowPolicy.ShowsMainWindow(preferences, demo: false, atSignIn: false, asksForWindow: true));
        Assert.False(LaunchWindowPolicy.ShowsMainWindow(preferences, demo: false, atSignIn: true, asksForWindow: false));
        Assert.False(LaunchWindowPolicy.ShowsMainWindow(preferences, demo: false, atSignIn: true, asksForWindow: true));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void The_first_run_and_demo_mode_always_open_the_window(bool atSignIn)
    {
        var firstRun = new DesktopPreferences { ShowWindowAtLaunch = false };
        Assert.True(LaunchWindowPolicy.ShowsMainWindow(firstRun, demo: false, atSignIn, asksForWindow: false));
        var later = new DesktopPreferences { FirstRunDone = true, ShowWindowAtLaunch = false };
        Assert.True(LaunchWindowPolicy.ShowsMainWindow(later, demo: true, atSignIn, asksForWindow: false));
    }

    [Fact]
    public void The_default_setting_keeps_every_start_as_it_was()
    {
        foreach (var firstRunDone in new[] { false, true })
            foreach (var demo in new[] { false, true })
                foreach (var atSignIn in new[] { false, true })
                    foreach (var asksForWindow in new[] { false, true })
                    {
                        var preferences = new DesktopPreferences { FirstRunDone = firstRunDone };
                        // The rule of App.OnLaunched before the setting existed.
                        var before = demo || !firstRunDone || !atSignIn;
                        Assert.Equal(before, LaunchWindowPolicy.ShowsMainWindow(preferences, demo, atSignIn, asksForWindow));
                    }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(false, "--autostart")]
    [InlineData(false, @"C:\Documents\contract.pdf")]
    [InlineData(false, "--SIGN")]
    [InlineData(true, "--sign")]
    [InlineData(true, "--sign", @"C:\Documents\contract.pdf")]
    [InlineData(true, "--verify")]
    [InlineData(true, "--verify", @"C:\Documents\contract.pdf", @"C:\Documents\annex.xml")]
    [InlineData(true, "--open")]
    public void Only_sign_verify_and_the_insertion_helper_ask_for_the_window(bool expected, params string[] arguments)
    {
        Assert.Equal(expected, LaunchWindowPolicy.AsksForWindow(arguments));
        Assert.Equal("--open", LaunchWindowPolicy.OpenArgument); // what the insertion helper starts the app with
    }

    [Fact]
    public void Settings_of_the_old_Romanian_mode_are_ignored_and_not_written_again()
    {
        var directory = Directory.CreateTempSubdirectory("moldsign-preferences-");
        try
        {
            var path = Path.Combine(directory.FullName, "settings.json");
            var store = new DesktopPreferenceStore(path);
            // A file written while the country was a setting. The card says which card it is now.
            File.WriteAllText(path, """{ "FirstRunDone": true, "BridgeEnabled": true, "RememberPin": true, "RomanianIdEnabled": true, "CardCountry": "RO" }""");
            var restored = store.Load<AppLikePreferences>();
            Assert.True(restored.FirstRunDone && restored.BridgeEnabled && restored.RememberPin);
            store.Save(restored);
            var written = File.ReadAllText(path);
            Assert.DoesNotContain("Romanian", written, StringComparison.OrdinalIgnoreCase);
            Assert.DoesNotContain("CardCountry", written, StringComparison.OrdinalIgnoreCase);
            Assert.True(store.Load<DesktopPreferences>().BridgeEnabled);
            Assert.DoesNotContain(typeof(DesktopPreferences).GetProperties(), property =>
                property.Name.Contains("Romanian", StringComparison.OrdinalIgnoreCase) || property.Name.Contains("Country", StringComparison.OrdinalIgnoreCase));
        }
        finally { directory.Delete(true); }
    }

    [Fact]
    public void The_show_window_setting_is_saved_with_the_apps_own_settings_and_absent_means_on()
    {
        var directory = Directory.CreateTempSubdirectory("moldsign-preferences-");
        try
        {
            var path = Path.Combine(directory.FullName, "settings.json");
            var store = new DesktopPreferenceStore(path);
            // A file written before the setting existed.
            File.WriteAllText(path, """{ "FirstRunDone": true, "BridgeEnabled": false }""");
            Assert.True(store.Load<AppLikePreferences>().ShowWindowAtLaunch);

            store.Save(new AppLikePreferences { FirstRunDone = true, ShowWindowAtLaunch = false, BrowserStampsEnabled = true });
            var restored = store.Load<AppLikePreferences>();
            Assert.False(restored.ShowWindowAtLaunch);
            Assert.True(restored.BrowserStampsEnabled);
            Assert.False(store.Load<DesktopPreferences>().ShowWindowAtLaunch); // the insertion helper's view of the file

            restored.ShowWindowAtLaunch = true;
            store.Save(restored);
            Assert.True(store.Load<AppLikePreferences>().ShowWindowAtLaunch);
        }
        finally { directory.Delete(true); }
    }

    [Fact]
    public async Task Activation_ignores_malformed_and_oversized_commands_and_keeps_listening()
    {
        if (!OperatingSystem.IsWindows()) return; // per-session named pipes are the Windows activation channel
        await ActivationSurvivesBadClients();
    }

    [System.Runtime.Versioning.SupportedOSPlatform("windows")]
    private static async Task ActivationSurvivesBadClients()
    {
        var key = "MoldSign-Test-" + Guid.NewGuid().ToString("N");
        await using var primary = new DesktopActivationBroker(key);
        var received = new List<(string Action, IReadOnlyList<string> Paths)>();
        var signed = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        primary.ListenFiles(paths => { lock (received) received.Add(("sign", paths)); signed.TrySetResult(); });

        foreach (var raw in new[] { "files:[not json\n", "verify:{\n", "unknown\n", new string('x', 40000) + "\n" })
            await Send(key, raw);
        await using (var oversized = new DesktopActivationBroker(key))
            await Assert.ThrowsAsync<ArgumentException>(() => oversized.OpenFilesAsync([new string('d', 40000)], default));

        await using var secondary = new DesktopActivationBroker(key);
        Assert.False(secondary.IsPrimary);
        // The broker's own connect timeout is 3 s; retry it rather than fail on a briefly starved listener.
        for (var attempt = 1; ; attempt++)
        {
            try { await secondary.OpenFilesAsync([@"C:\Documents\contract.pdf"], default); break; }
            catch (TimeoutException) when (attempt < 5) { /* the listener was busy; connect again */ }
        }
        await signed.Task.WaitAsync(TimeSpan.FromSeconds(30));
        lock (received) Assert.Equal([("sign", (IReadOnlyList<string>)[@"C:\Documents\contract.pdf"])], received.Select(r => (r.Action, r.Paths)).ToArray(),
            new ActivationComparer());
    }

    private static async Task Send(string key, string raw)
    {
        var user = Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(Encoding.UTF8.GetBytes($"{Environment.UserDomainName}\\{Environment.UserName}")))[..16];
        var pipe = $"{key}-{user}-{System.Diagnostics.Process.GetCurrentProcess().SessionId}";
        await using var client = new NamedPipeClientStream(".", pipe, PipeDirection.Out, PipeOptions.Asynchronous);
        // Generous: the listener's next pipe instance is created on a thread-pool continuation, which a busy
        // parallel test run can delay for several seconds.
        await client.ConnectAsync(30_000);
        try { await client.WriteAsync(Encoding.UTF8.GetBytes(raw)); await client.FlushAsync(); }
        catch (IOException)
        {
            // The listener may close an oversized frame early; it must keep listening afterwards.
        }
    }

    private sealed class ActivationComparer : IEqualityComparer<(string Action, IReadOnlyList<string> Paths)>
    {
        public bool Equals((string Action, IReadOnlyList<string> Paths) x, (string Action, IReadOnlyList<string> Paths) y) =>
            x.Action == y.Action && x.Paths.SequenceEqual(y.Paths);
        public int GetHashCode((string Action, IReadOnlyList<string> Paths) value) => value.Action.GetHashCode(StringComparison.Ordinal);
    }

    /// <summary>The app's settings class in small: the store must write a derived type whole.</summary>
    private sealed class AppLikePreferences : DesktopPreferences
    {
        public bool BrowserStampsEnabled { get; set; }
    }

    private sealed class LegacyProcessor : IPasswordFileProcessor
    {
        public byte[]? Result { get; set; }
        public List<(string Input, FileProtectionOperation Operation)> Calls { get; } = [];
        public byte[]? Process(string input, FileProtectionOperation operation, string password)
        {
            Calls.Add((input, operation));
            return Result;
        }
    }

    private sealed class Throwing(Exception error) : IDocumentVerifier
    {
        public IReadOnlyList<VerificationReport> Verify(string file, IReadOnlyList<string>? detachedDocs = null) => throw error;
    }
}
