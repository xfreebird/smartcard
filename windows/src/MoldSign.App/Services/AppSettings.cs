using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>UI preference adapter; persistence is shared with the independent insertion helper.</summary>
public sealed class AppSettings : DesktopPreferences
{
    public bool BrowserOpenExternal { get; set; }
    public bool BrowserStampsEnabled { get; set; }
    /// <summary>How long one confirmation keeps a card's saved details open: minutes, 0 = never, -1 = until the computer locks.</summary>
    public int DetailsUnlockMinutes { get; set; } = 15;
    public bool LegacyDesktopClientEnabled { get; set; }
    /// <summary>The Sign page's "Phone" choice (spec/phone-signer.md): the card is on a paired phone.</summary>
    public bool SignWithPhone { get; set; }
    /// <summary>Phase TOK: recognize USB signing tokens (experimental, off by default).</summary>
    public bool ExperimentalTokensEnabled { get; set; }
    /// <summary>Explicit additional opt-in to the installed SafeNet Authentication Client.</summary>
    public bool SafeNetClientEnabled { get; set; }
    /// <summary>Separate opt-in to the installed ACS client for CryptoMate64 tokens.</summary>
    public bool CryptoMateClientEnabled { get; set; }
    internal static string PreferencesPath
    {
        get
        {
#if DEBUG
            if (Environment.GetEnvironmentVariable("MSIGN_TEST_PREFERENCES") is { Length: > 0 } path)
                return Path.GetFullPath(path);
#endif
            return DesktopPreferenceStore.DefaultPath;
        }
    }
    internal static string ActivityPath => Path.Combine(Path.GetDirectoryName(PreferencesPath)!, "activity.json");
    /// <summary>
    /// Where the app keeps its own files beside the settings (the stamp's picture, the diagnostic log). A preview
    /// scenario that saves no settings keeps them apart from the person's.
    /// </summary>
    internal static string DataFolder => DemoMode.PreviewScenario is not null && !IsolatedTestPreferences
        ? Path.Combine(Path.GetTempPath(), "esemnbun-preview") : Path.GetDirectoryName(PreferencesPath)!;
    internal static bool IsolatedTestPreferences
    {
        get
        {
#if DEBUG
            return !string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("MSIGN_TEST_PREFERENCES"));
#else
            return false;
#endif
        }
    }
    private static readonly DesktopPreferenceStore Store = new(PreferencesPath);
    public static AppSettings Load() => DemoMode.PreviewScenario is not null && !IsolatedTestPreferences
        ? new AppSettings { BridgeEnabled = false } : Store.Load<AppSettings>();

    public void Save()
    {
        if (DemoMode.PreviewScenario is not null && !IsolatedTestPreferences) return;
        try { Store.Save(this); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException) { AppLog.Error(error); }
    }
}
