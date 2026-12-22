#if DEBUG
using MoldSign.Core;

namespace MoldSign.App.Services;

/// Scripted failures wrap the isolated demo signer; successful outputs remain visibly unsigned samples.
internal sealed class ScenarioDocumentSigner(IDocumentSigner demo, string scenario) : IDocumentSigner
{
    public static IDocumentSigner Wrap(IDocumentSigner demo)
    {
        var scenario = Environment.GetEnvironmentVariable("MSIGN_UI_TEST_SCENARIO");
        if (scenario is null) return demo;
        if (Environment.GetEnvironmentVariable("MSIGN_TEST_PREFERENCES") is null || DemoMode.PreviewScenario is null)
            throw new InvalidOperationException("UI scenarios require isolated Debug demo preferences.");
        if (scenario is not ("sign-success" or "sign-mixed" or "sign-fatal" or "sign-encrypted" or "sign-damaged" or "sign-picture"))
            throw new InvalidOperationException("Unknown UI signing scenario.");
        return new ScenarioDocumentSigner(demo, scenario);
    }

    public SignResult SignVisible(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
        PdfStampPlacement placement, string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null) =>
        Sign(input, format, packaging, consent, requester, reader, expectedCertificateSha1);

    public SignResult Sign(string input, SignatureFormat format, XadesPackaging packaging, ConsentProvider consent,
        string requester = "Tu", string? reader = null, string? expectedCertificateSha1 = null,
        PdfSignatureReason? reason = null)
    {
        if (Path.GetExtension(input).Equals(".pdf", StringComparison.OrdinalIgnoreCase))
        {
            if (scenario == "sign-mixed") throw new CardException(CardErrorKind.Format, "Mock document failure");
            if (scenario == "sign-fatal") throw new CardException(CardErrorKind.PinBlocked, "Mock blocked card");
            // A PDF the signer refuses, in the core's own words (PdfSigningFailure): the row shows the app's wording.
            if (scenario == "sign-encrypted") throw new CardException(CardErrorKind.Format, PdfSigningFailure.Encrypted);
            if (scenario == "sign-damaged") throw new CardException(CardErrorKind.Format, PdfSigningFailure.Damaged);
            if (scenario == "sign-picture") throw new CardException(CardErrorKind.Format, PdfSigningFailure.Emblem);
        }
        return demo.Sign(input, format, packaging, consent, requester, reader, expectedCertificateSha1, reason);
    }
}
#endif
