using MoldSign.Core;

namespace MoldSign.App.Services;

public sealed class LiveCardDataProvider(Func<string, Task<IReadOnlyList<CertificateSummary>>> read) : ICardDataProvider
{
    public LiveCardDataProvider(Func<string, Task<CertificateSummary>> single)
        : this(async reader => new[] { await single(reader) }) { }

    public async Task<CardDataResult> ReadAsync(string reader)
    {
        var choices = await read(reader);
        return choices.Count == 1 ? new(choices[0]) : new(Certificates: choices);
    }
}
