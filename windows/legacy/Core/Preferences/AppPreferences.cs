using System.Runtime.Serialization;
using System.Security.Cryptography;

namespace MoldSign.Core;

[DataContract]
public sealed class AppPreferences
{
    [DataMember] public string Language { get; set; } = "ro";
    [DataMember] public string Theme { get; set; } = "system";
    // Start-at-login itself is read from Windows. This controls only the initial
    // window for a sign-in launch. Direct launches always show the main window.
    [DataMember] public bool ShowWindowAtLogin { get; set; }
    [DataMember] public bool OpenOnCard { get; set; }
    private bool? _browserService;
    /// <summary>The browser connection starts with the app, as on the other desktops, unless the person turned it off.</summary>
    [DataMember] public bool BrowserService { get => _browserService ?? true; set => _browserService = value; }
    private bool? _firstRunDone;
    /// <summary>The welcome window was shown. Settings saved before it existed count as shown.</summary>
    [DataMember] public bool FirstRunDone { get => _firstRunDone ?? false; set => _firstRunDone = value; }
    [DataMember] public string OutputDirectory { get; set; } = DefaultOutput;
    private bool? _experimentalTokens;
    private bool? _nativeTokensEnabled;
    [DataMember] public bool NativeTokensEnabled
    {
        get => _nativeTokensEnabled ?? true;
        set => _nativeTokensEnabled = value;
    }
    [DataMember] public int NativeTokenDefaultsVersion { get; set; } = 1;
    [DataMember] public bool ExperimentalTokens
    {
        get => _experimentalTokens ?? true;
        set => _experimentalTokens = value;
    }
    [DataMember] public bool SafeNetClient { get; set; }
    private bool? _nativeSafeNetMpass;
    /// <summary>
    /// MPass sign-in with a SafeNet token over the built-in driver. On unless the person turns it off. The older
    /// SafeNetMpass meant the installed client and was saved as false, so it is not read.
    /// </summary>
    [DataMember] public bool NativeSafeNetMpass
    {
        get => _nativeSafeNetMpass ?? true;
        set => _nativeSafeNetMpass = value;
    }
    [DataMember] public bool CryptoMateClient { get; set; }

    [OnDeserialized]
    private void RestoreClientPermissions(StreamingContext _)
    {
        _nativeTokensEnabled ??= _experimentalTokens ?? true;
        // DataContractSerializer skips initializers. A missing USB switch enables native drivers only.
        if (_experimentalTokens != true) SafeNetClient = CryptoMateClient = false;
        NativeTokenDefaultsVersion = 1;
        _firstRunDone ??= true;
    }

    [DataMember] public bool VisibleStamp { get; set; }
    /// <summary>Asks where the stamp goes on each PDF a website sends.</summary>
    [DataMember] public bool BrowserStamps { get; set; }
    [DataMember] public bool ShowAppName { get; set; } = true;
    [DataMember] public string StampEmblem { get; set; } = "coat-of-arms";
    [DataMember] public string StampLanguage { get; set; } = "ro";
    [DataMember] public bool EnvelopingXml { get; set; }
    /// <summary>What every new stamp starts with.</summary>
    public PdfStampPlacement NewStamp(PdfSignatureReason? reason) => new(
        Language: StampLanguage switch { "en" => PdfStampLanguage.En, "ru" => PdfStampLanguage.Ru, _ => PdfStampLanguage.Ro },
        Emblem: StampEmblem == "none" ? PdfStampEmblem.None : PdfStampEmblem.CoatOfArms,
        ShowsAppName: ShowAppName, Reason: reason);

    public static string DefaultOutput => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MoldSign", "Documents");
    private static string Store => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "MoldSign", "Legacy", "preferences.v1");

    public static AppPreferences Load()
    {
        try
        {
            var path = Store;
            if (!File.Exists(path) || new FileInfo(path).Length > 65536) return new();
#if NETFRAMEWORK
            var bytes = ProtectedData.Unprotect(File.ReadAllBytes(path), null, DataProtectionScope.CurrentUser);
            using var memory = new MemoryStream(bytes);
            var value = (AppPreferences)new DataContractSerializer(typeof(AppPreferences)).ReadObject(memory);
            if (value.Language is not ("ro" or "en" or "ru") || value.Theme is not ("system" or "light" or "dark")) return new();
            value.OutputDirectory = string.IsNullOrEmpty(value.OutputDirectory) ? DefaultOutput : Path.GetFullPath(value.OutputDirectory);
            return value;
#else
            return new();
#endif
        }
        catch { return new(); }
    }

    public bool Save()
    {
        try
        {
#if NETFRAMEWORK
            using var memory = new MemoryStream();
            new DataContractSerializer(typeof(AppPreferences)).WriteObject(memory, this);
            var bytes = ProtectedData.Protect(memory.ToArray(), null, DataProtectionScope.CurrentUser);
            var path = Store;
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var temporary = path + "." + Guid.NewGuid().ToString("N");
            try
            {
                using (var file = new FileStream(temporary, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                { file.Write(bytes, 0, bytes.Length); file.Flush(true); }
                if (File.Exists(path)) File.Replace(temporary, path, null); else File.Move(temporary, path);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
            return true;
#else
            return false;
#endif
        }
        catch { return false; }
    }
}
