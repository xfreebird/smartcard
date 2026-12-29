using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>User demo mode works in every build; environment fixtures remain Debug-only.</summary>
internal static class DemoMode
{
    private static bool _enabled;
    public static bool ScreenshotCapture
    {
        get
        {
#if DEBUG
            return PreviewScenario is not null && Environment.GetEnvironmentVariable("MSIGN_SCREENSHOT_CAPTURE") == "1";
#else
            return false;
#endif
        }
    }
    public static void Configure(bool enabled) => _enabled = enabled;
    public static string? PreviewScenario
    {
        get
        {
#if DEBUG
            return Environment.GetEnvironmentVariable("MSIGN_DEMO_CARDS");
#else
            return null;
#endif
        }
    }
    public static string? Scenario => PreviewScenario ?? (_enabled ? "2" : null);

    public static IReadOnlyList<CertificateSummary> SavedFaces
    {
        get
        {
#if DEBUG
            if (PreviewScenario is not null && Environment.GetEnvironmentVariable("MSIGN_DEMO_SAVED_CARDS") == "1")
            {
                var first = Desktop.Identity.DemoIdentity.Certificate();
                return [first, Desktop.Identity.DemoIdentity.Certificate("2"),
                    first with { Sha1 = new string('3', 40), CommonName = "MUNTEANU MARIA", Surname = "MUNTEANU", GivenName = "MARIA" }];
            }
#endif
            return [];
        }
    }

    public static IReadOnlyList<SavedTokenPin> SavedTokenPins
    {
        get
        {
#if DEBUG
            if (PreviewScenario is not null && Environment.GetEnvironmentVariable("MSIGN_DEMO_TOKEN_PINS") == "1")
            {
                var sample = Desktop.Identity.DemoIdentity.Certificate();
                // Public fictional metadata only. Empty demo DER can never become a real approval or credential.
                return [new(new("epass2003", "user", new string('a', 64)), sample with { IsEPass2003 = true }),
                    new(new("idprime", "user", new string('b', 64)), sample with { IsIDPrime = true }),
                    new(new("idprime", "signature", new string('c', 64)), sample with { IsIDPrime = true, UsesSignaturePin = true })];
            }
#endif
            return [];
        }
    }
}
