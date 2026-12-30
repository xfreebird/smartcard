using System.Net;
using System.Text;
using System.Text.Json;

namespace MoldSign.Core.Tests;

public sealed partial class ParityBridgeTests
{
    private async Task<byte[]?> SignForSite(string? batch = null)
    {
        using var created = await Send(HttpMethod.Post,
            Endpoint(true, "/sign/data" + (batch == null ? "" : "?use_pin_session=" + batch)), content: Pdf(_signer));
        Assert.Equal(HttpStatusCode.Created, created.StatusCode);
        var location = Assert.IsType<Uri>(created.Headers.Location);
        _lastJob = location.Segments[^2].TrimEnd('/');
        using var result = await Send(HttpMethod.Get, location);
        if (result.StatusCode != HttpStatusCode.OK) return null;
        using var body = JsonDocument.Parse(await result.Content.ReadAsByteArrayAsync());
        return Convert.FromBase64String(body.RootElement.GetProperty("base64File").GetString()!);
    }

    private string _lastJob = "";
    private static bool HasStamp(byte[] pdf) => Encoding.Latin1.GetString(pdf).Contains("/AP");

    [Fact]
    public async Task A_website_PDF_is_stamped_only_when_the_person_wants_it()
    {
        await Discover(true);
        _approve = (_, _, _) => SimulatedIDPrime.UserPin;
        var wanted = false;
        var placed = new List<string>();
        _host.StampsWanted = () => wanted;
        _host.PlaceStamp = (pdf, origin, options, _) =>
        {
            Assert.Equal(_document, pdf);
            Assert.Equal(_signer.SignCalls, _approvals); // before the approval of this document
            placed.Add(origin);
            return options with { Stamp = new PdfStampPlacement() };
        };
        Assert.False(HasStamp((await SignForSite())!));
        Assert.Empty(placed);

        wanted = true;
        Assert.True(HasStamp((await SignForSite())!));
        var first = _lastJob;
        Assert.True(HasStamp((await SignForSite(first))!)); // the same batch: no second question about the place
        Assert.Equal([Portal], placed);
        Assert.True(HasStamp((await SignForSite())!)); // another batch
        Assert.Equal(2, placed.Count);
        Assert.Equal(4, _approvals);
    }

    [Fact]
    public async Task Signing_without_a_stamp_holds_for_the_batch_and_cancelling_the_place_refuses_before_the_PIN()
    {
        await Discover(true);
        _approve = (_, _, _) => SimulatedIDPrime.UserPin;
        var asked = 0;
        LegacySigningOptions? answer = new();
        _host.StampsWanted = () => true;
        _host.PlaceStamp = (_, _, _, _) => { asked++; return answer; };
        Assert.False(HasStamp((await SignForSite())!));
        Assert.False(HasStamp((await SignForSite(_lastJob))!));
        Assert.Equal(1, asked);

        answer = null;
        var approvals = _approvals;
        Assert.Null(await SignForSite());
        Assert.Equal(approvals, _approvals);
        Assert.Equal(2, _signer.SignCalls);
    }
}
