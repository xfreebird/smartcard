using System.Text.Json;
using System.Text.Json.Serialization;

namespace MoldSign.Desktop;

/// <summary>Non-secret preferences shared by the UI and independent insertion helper.</summary>
public class DesktopPreferences : IJsonOnDeserialized
{
    public string Language { get; set; } = "";
    public string Theme { get; set; } = "system";
    public bool OpenOnCardInsertion { get; set; }
    public bool OpenOnReaderInsertion { get; set; }
    public bool BridgeEnabled { get; set; } = true;
    public bool RememberPin { get; set; }
    public bool ReaderToasts { get; set; } = true;
    public bool StartAtLogin { get; set; }
    /// <summary>A plain start opens the main window. Off: it stays in the notification area (<see cref="LaunchWindowPolicy"/>).</summary>
    public bool ShowWindowAtLaunch { get; set; } = true;
    public bool FirstRunDone { get; set; }
    public bool DemoModeEnabled { get; set; }
    public bool RomanianIdEnabled { get; set; }
    public string CardCountry { get; set; } = "MD";
    [JsonIgnore]
    public bool UsesRomanianCEI => RomanianIdEnabled && CardCountry == "RO";
    /// <summary>Why PDFs are signed in the app, as <see cref="MoldSign.Core.PdfSignatureReason.StoredValue"/>; empty: the standard reason.</summary>
    public string SignatureReason { get; set; } = "";
    /// <summary>The stamp's picture chosen last: <see cref="StampPreferences"/> reads and writes it.</summary>
    public string StampPicture { get; set; } = "";
    /// <summary>The stamp's line "Signed with eSemnBun" was left out last time.</summary>
    public bool StampHidesAppLine { get; set; }
    /// <summary>The diagnostic log is on (spec/diagnostics.md §1, <see cref="AppDiagnostics"/>).</summary>
    public bool DiagnosticLogEnabled { get; set; }
    private bool? _experimentalTokensEnabled;
    private bool? _nativeTokensEnabled;
    /// <summary>Stable native token support. A missing setting inherits the old explicit USB choice.</summary>
    public bool NativeTokensEnabled
    {
        get => _nativeTokensEnabled ?? true;
        set => _nativeTokensEnabled = value;
    }
    public int NativeTokenDefaultsVersion { get; set; }
    /// <summary>Compatibility gate for separately approved installed clients; native support is independent.</summary>
    public bool ExperimentalTokensEnabled
    {
        get => _experimentalTokensEnabled ?? true;
        set => _experimentalTokensEnabled = value;
    }
    public bool SafeNetClientEnabled { get; set; }
    /// <summary>
    /// MPass sign-in with a SafeNet token over the built-in driver. On unless the person turns it off. The older
    /// <c>SafeNetMpassEnabled</c> meant the installed client and was saved as false, so it is not read.
    /// </summary>
    public bool NativeSafeNetMpass { get; set; } = true;
    public bool CryptoMateClientEnabled { get; set; }

    void IJsonOnDeserialized.OnDeserialized()
    {
        if (!UsesRomanianCEI) CardCountry = "MD";
        _nativeTokensEnabled ??= _experimentalTokensEnabled ?? true;
        // Older settings without the USB switch must never grant access to an installed client.
        if (_experimentalTokensEnabled != true) SafeNetClientEnabled = CryptoMateClientEnabled = false;
        NativeTokenDefaultsVersion = 1;
    }

    [JsonIgnore]
    public bool InsertionHelperEnabled => !DemoModeEnabled && (OpenOnCardInsertion || OpenOnReaderInsertion);
}

/// <summary>Atomic preferences persistence; it contains no PINs or credential-vault operations.</summary>
public sealed class DesktopPreferenceStore(string path)
{
    private static readonly JsonSerializerOptions s_writeOptions = new() { WriteIndented = true };

    public static string DefaultPath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        "MoldSign", "settings.json");

    public T Load<T>() where T : DesktopPreferences, new()
    {
        try
        {
            if (!File.Exists(path)) return new T();
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            return JsonSerializer.Deserialize<T>(stream) ?? new T();
        }
        catch (Exception error) when (error is IOException or JsonException or UnauthorizedAccessException) { return new T(); }
    }

    public void Save(DesktopPreferences preferences)
    {
        preferences.NativeTokenDefaultsVersion = 1;
        var directory = Path.GetDirectoryName(path)!;
        Directory.CreateDirectory(directory);
        var temporary = Path.Combine(directory, $".settings-{Guid.NewGuid():N}.tmp");
        try
        {
            // The runtime type, so the app's own settings (a derived class) are written too; the insertion helper
            // reads the same file as the base type and ignores them.
            File.WriteAllText(temporary, JsonSerializer.Serialize(preferences, preferences.GetType(), s_writeOptions));
            File.Move(temporary, path, overwrite: true);
        }
        finally { if (File.Exists(temporary)) File.Delete(temporary); }
    }
}
