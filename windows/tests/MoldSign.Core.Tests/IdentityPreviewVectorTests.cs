using System.Text.Json;

namespace MoldSign.Core.Tests;

public class IdentityPreviewVectorTests
{
    [Theory]
    [InlineData("jpeg")]
    [InlineData("jp2")]
    public void IdpV1PhoneTransfer(string format)
    {
        var path = Path.Combine(VectorFile.RepoRoot, "spec", "vectors", "identity-preview.json");
        using var vectors = JsonDocument.Parse(File.ReadAllText(path));
        var certificate = vectors.RootElement.GetProperty("certificate").GetBytesFromBase64();
        var sample = vectors.RootElement.GetProperty(format);
        byte[] Bytes(string key) => sample.GetProperty(key).GetBytesFromBase64();
        var chip = new IdentityDocument(Bytes("dg1"), Bytes("dg2"), Bytes("dg11"));
        var saved = Bytes("savedPreview");
        Assert.Equal(saved, chip.SavedPreview(certificate));

        var desktop = IdentityDocument.FromSavedPreview(saved, certificate);
        Assert.Equal(chip.Portrait.ToArray(), desktop.Portrait.ToArray());
        Assert.Equal(saved, desktop.SavedPreview(certificate));
        Assert.Throws<IdentityDocumentException>(() => IdentityDocument.FromSavedPreview(Bytes("mobilePreview"), certificate));
    }
}
