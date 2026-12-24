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
        _ => new CardDataResult(MoldSign.Desktop.Identity.DemoIdentity.Certificate(reader), Busy: scenario == "signing"),
    });
}
