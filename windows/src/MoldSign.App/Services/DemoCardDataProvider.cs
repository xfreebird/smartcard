using MoldSign.Core;

namespace MoldSign.App.Services;

/// <summary>Preview states never request a transport or a credential.</summary>
public sealed class DemoCardDataProvider(string? scenario) : ICardDataProvider
{
    public Task<CardDataResult> ReadAsync(string reader) => Task.FromResult(scenario switch
    {
        "reading" => new CardDataResult(),
        "blocked" => new CardDataResult(Problem: CardErrorKind.PinBlocked),
        "stuck" => new CardDataResult(Problem: CardErrorKind.CardStateStuck),
#if DEBUG
        "tokens" => Token(reader, epass: reader.EndsWith('2')),
        "token-epass" => Token(reader, epass: true),
        "token-safenet" => Token(reader),
        "token-company" => Token(reader, company: true),
#endif
        _ => new CardDataResult(MoldSign.Desktop.Identity.DemoIdentity.Certificate(reader), Busy: scenario == "signing"),
    });
#if DEBUG
    private static CardDataResult Token(string reader, bool epass = false, bool company = false) =>
        new(MoldSign.Desktop.Identity.DemoIdentity.Certificate(reader) with
        {
            IsEPass2003 = epass, IsIDPrime = !epass,
            CommonName = company ? "Fictional MARGARETA-LUMINIȚA FLORESCU-LUNGĂ" : "Fictional MARGARETA FLORESCU",
            Organization = company ? "Fictional organization with a long display name" : null,
        });
#endif
}
