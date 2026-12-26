using System.Globalization;
using System.Xml.Linq;

namespace MoldSign.Legacy;

internal static class TextCatalog
{
    private static readonly Dictionary<string, string>[] Tables = [Load("ro-RO"), Load("en-US"), Load("ru-RU")];
    private static readonly Dictionary<string, string> RomanianKeys = Tables[0].GroupBy(p => p.Value)
        .ToDictionary(p => p.Key, p => p.First().Key, StringComparer.Ordinal);
    private static int _language;
    internal static string LanguageCode => _language == 1 ? "en" : _language == 2 ? "ru" : "ro";

    internal static void Use(string language)
    {
        _language = language == "en" ? 1 : language == "ru" ? 2 : 0;
        var culture = CultureInfo.GetCultureInfo(_language == 1 ? "en-US" : _language == 2 ? "ru-RU" : "ro-RO");
        CultureInfo.CurrentUICulture = culture;
        CultureInfo.CurrentCulture = culture;
        CultureInfo.DefaultThreadCurrentUICulture = culture;
        CultureInfo.DefaultThreadCurrentCulture = culture;
    }

    internal static string T(string ro, string en, string ru) => _language == 1 ? en : _language == 2 ? ru : ro;
    internal static string Get(string key) => Tables[_language].TryGetValue(key, out var value) ? value : Tables[0].TryGetValue(key, out value) ? value : key;
    internal static string Format(string key, params object[] args) => string.Format(CultureInfo.CurrentCulture, Get(key), args);
    internal static string Translate(string text) => RomanianKeys.TryGetValue(text, out var key) ? Get(key) : text;

    private static Dictionary<string, string> Load(string language)
    {
        using var stream = typeof(TextCatalog).Assembly.GetManifestResourceStream("Strings." + language + ".resw");
        if (stream is null) return new Dictionary<string, string>();
        return XDocument.Load(stream).Root!.Elements("data").ToDictionary(e => e.Attribute("name")!.Value,
            e => e.Element("value")!.Value, StringComparer.Ordinal);
    }
}
