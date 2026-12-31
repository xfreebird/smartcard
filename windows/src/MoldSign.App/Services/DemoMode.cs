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

    /// <summary>Which state of a token's Change PIN dialog a screenshot shows (<c>MSIGN_DEMO_TOKEN_CHANGE</c>).</summary>
    public static string? TokenChange
    {
        get
        {
#if DEBUG
            return PreviewScenario is null ? null : Environment.GetEnvironmentVariable("MSIGN_DEMO_TOKEN_CHANGE");
#else
            return null;
#endif
        }
    }

    /// <summary>The fictional saved tokens; the ones shown in a reader are also connected.</summary>
    public static IReadOnlyList<SavedTokenRow> TokenRows(IReadOnlyList<WalletCard> cards) =>
        [.. SavedTokenPins.Select(pin => new SavedTokenRow(pin.Identity, pin.Certificate, true, cards.FirstOrDefault(card =>
                pin.Certificate is { UsesSignaturePin: false } saved && card.Certificate is { } live && live.IsUsbToken && live.IsIDPrime == saved.IsIDPrime)))
            .OrderByDescending(row => row.IsConnected)];

    /// <summary>A fictional token has no certificate bytes to name an account; this one only labels a preview.</summary>
    public static TokenPinIdentity IdentityOf(CertificateSummary certificate) =>
        new(certificate.IsEPass2003 ? "epass2003" : "idprime", certificate.UsesSignaturePin ? "signature" : "user", new string('0', 64));

    /// <summary>The fictional ID cards also stand for cards with a saved PIN (<c>MSIGN_DEMO_TOKEN_PINS=1</c>).</summary>
    public static bool SavedPins => SavedTokenPins.Count > 0;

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

    /// <summary>Fictional earlier signatures for pictures of the Sign queue (<c>MSIGN_DEMO_SIGNED=0..9</c>).</summary>
    public static IReadOnlyList<VerificationReport>? ExistingSignatures
    {
        get
        {
#if DEBUG
            if (PreviewScenario is not null && int.TryParse(Environment.GetEnvironmentVariable("MSIGN_DEMO_SIGNED"), out var count) && count is >= 0 and <= 9)
                return [.. Enumerable.Range(0, count).Select(Fictional)];
#endif
            return null;
        }
    }

#if DEBUG
    private static VerificationReport Fictional(int index)
    {
        var problem = index == 1;
        return new()
        {
            Kind = "PAdES", Name = "Signature" + (index + 1), Level = "PAdES-B-T", ContentIntact = !problem, SignatureValid = true, ChainTrusted = true, TimestampImprintValid = true,
            Signer = new[] { "POPESCU ANA", "RUSU ION", "MUNTEANU MARIA", "CEBAN MIHAI" }[index % 4],
            SigningTime = $"2026-12-{10 + index:00}T09:15:00Z", TimestampTime = $"2026-12-{10 + index:00}T09:15:02Z",
            CertificateDetails = index % 2 == 0 ? new Dictionary<string, string> { ["Subject · Organization"] = "Exemplu de Companie SRL 1000000000000" } : new Dictionary<string, string>(),
        };
    }
#endif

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
