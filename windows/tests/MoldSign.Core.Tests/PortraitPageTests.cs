using System.Security.Cryptography;
using System.Text;
using MoldSign.Core;
using MoldSign.Desktop.Identity;
using Xunit;

namespace MoldSign.Core.Tests;

/// <summary>JPEG 2000 portraits through the page the app gives to the Windows PDF renderer.</summary>
public sealed class PortraitPageTests
{
    // 48 x 60 pixels, made up: left half (200, 40, 40) or grey 60, right half (40, 80, 200) or grey 200.
    // "Stream" is a codestream without the JP2 boxes.
    private static readonly Dictionary<string, string> s_images = new()
    {
        ["Rgb"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAPAAAADAAAwcHAAAAAAAPY29scgEAAAAAABAAAAHDanAyY/9P/1EALwAAAAAAMA
            AAADwAAAAAAAAAAAAAADAAAAA8AAAAAAAAAAAAAwcBAQcBAQcBAf9SAAwAAAABAQIEBAAB/1wACkBASEhQSEhQ/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9u
            IDIuNS40/5AACgAAAAABRQAB/5PH1HwRUFItpK+oyEHwVzzlz38QY8B1/sAAAABgQVHuU0QtKR7SoELSkXdVYFpvAJ8Sk+g8fycbYlz65d/XLv5ON8+0zDF3Dyu488HBDW
            yWngEtoCfMHzOSSBHpwAAAABhIS+XDQDOtBN3cKa7qlKDDNzdttR/ap9+CkBQAWBXgL/8t/nPlRZkJ1AAAwU7faetMDZQ1SrDMlAEZs+RBKZvT9EEpm9PzAtMEplTvHHAn
            uIh4WsovEDf8yNCh69ACh2M/f8yV/RHj65d+45/A+QOAK7DFHrawb8faJAArsMUd72tADhmAsB9iBlbr57/H2iIALFzG8vWv5YqwkJfBQ2WGLj/A+QYASnbFP/99RBgDCP
            9/w+oNAEp2xT+JC/I6AABhIS/H2iAASyLHP4hqonAAAGEeXwZCX//Z
            """,
        ["RgbStream"] = """
            /0//UQAvAAAAAAAwAAAAPAAAAAAAAAAAAAAAMAAAADwAAAAAAAAAAAADBwEBBwEBBwEB/1IADAAAAAEBAgQEAAH/XAAKQEBISFBISFD/ZAAlAAFDcmVhdGVkIGJ5IE9wZW
            5KUEVHIHZlcnNpb24gMi41LjT/kAAKAAAAAAFFAAH/k8fUfBFQUi2kr6jIQfBXPOXPfxBjwHX+wAAAAGBBUe5TRC0pHtKgQtKRd1VgWm8AnxKT6Dx/JxtiXPrl39cu/k43
            z7TMMXcPK7jzwcENbJaeAS2gJ8wfM5JIEenAAAAAGEhL5cNAM60E3dwpruqUoMM3N221H9qn34KQFABYFeAv/y3+c+VFmQnUAADBTt9p60wNlDVKsMyUARmz5EEpm9P0QS
            mb0/MC0wSmVO8ccCe4iHhayi8QN/zI0KHr0AKHYz9/zJX9EePrl37jn8D5A4ArsMUetrBvx9okACuwxR3va0AOGYCwH2IGVuvnv8faIgAsXMby9a/lirCQl8FDZYYuP8D5
            BgBKdsU//31EGAMI/3/D6g0ASnbFP4kL8joAAGEhL8faIABLIsc/iGqicAAAYR5fBkJf/9k=
            """,
        ["Gray"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAPAAAADAAAQcHAAAAAAAPY29scgEAAAAAABEAAAENanAyY/9P/1EAKQAAAAAAMA
            AAADwAAAAAAAAAAAAAADAAAAA8AAAAAAAAAAAAAQcBAf9SAAwAAAABAAIEBAAB/1wACkBASEhQSEhQ/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9uIDIuNS40
            /5AACgAAAAAAlQAB/5PPtVwRUFAVJf2eTEX3Hlb5s2fJGj1TMcOYBg2rV9CmCFpSPaVAhaUi7qsgyp1g/zEntKgQtKR7SoELSkXdVkBlLX4ontOL8UT2nF+KJES9vAAZXx
            +P6Dx/JxvH2igAK7DFHe9rJYqwkJDL0H4SPQmGwt/H2iIASnbFP/8wgzgAADCQlHgIYR//2Q==
            """,
        ["GrayStream"] = """
            /0//UQApAAAAAAAwAAAAPAAAAAAAAAAAAAAAMAAAADwAAAAAAAAAAAABBwEB/1IADAAAAAEAAgQEAAH/XAAKQEBISFBISFD/ZAAlAAFDcmVhdGVkIGJ5IE9wZW5KUEVHIH
            ZlcnNpb24gMi41LjT/kAAKAAAAAACVAAH/k8+1XBFQUBUl/Z5MRfceVvmzZ8kaPVMxw5gGDatX0KYIWlI9pUCFpSLuqyDKnWD/MSe0qBC0pHtKgQtKRd1WQGUtfiie04vx
            RPacX4okRL28ABlfH4/oPH8nG8faKAArsMUd72slirCQkMvQfhI9CYbC38faIgBKdsU//zCDOAAAMJCUeAhhH//Z
            """,
        ["Rgba"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAABPanAyaAAAABZpaGRyAAAAPAAAADAABAcHAAAAAAAPY29scgEAAAAAABAAAAAiY2RlZgAEAAAAAAABAAEAAA
            ACAAIAAAADAAMAAQAAAAAB0WpwMmP/T/9RADIAAAAAADAAAAA8AAAAAAAAAAAAAAAwAAAAPAAAAAAAAAAAAAQHAQEHAQEHAQEHAQH/UgAMAAAAAQECBAQAAf9cAApAQEhI
            UEhIUP9kACUAAUNyZWF0ZWQgYnkgT3BlbkpQRUcgdmVyc2lvbiAyLjUuNP+QAAoAAAAAAVAAAf+Tx9R8EVBSLaSvqMhB8Fc85c9/EGPAdf7AAAAAYEFR7lNELSke0qBC0p
            F3VWBabwCfEpPoPH8nG2Jc+uXf1y7+TjfPtMwxdw8ruPPBwQ1slp4BLaAnzB8zkkgR6cAAAAAYSEvlw0AzrQTd3Cmu6pSgwzc3bbUf2qffgpAUAFgV4C//Lf5z5UWZCdQA
            AMFO32nrTA2UNUqwzJQBGbPkQSmb0/RBKZvT8wLTBKZU7xxwJ7iIeFrKLxA3/MjQoevQAodjP3/Mlf0R4+uXfuOfz7QYFABcr3JPwPkDgCuwxR62sG/H2iQAK7DFHe9rQA
            4ZgLAfYgZW6+e/x9oiACxcxvL1r+WKsJCXwUNlhi4/gMD5BgBKdsU//31EGAMI/3/D6g0ASnbFP4kL8joAAGEhL8faIABLIsc/iGqicAAAYR5fBkJfgP/Z
            """,
        ["RgbaStream"] = """
            /0//UQAyAAAAAAAwAAAAPAAAAAAAAAAAAAAAMAAAADwAAAAAAAAAAAAEBwEBBwEBBwEBBwEB/1IADAAAAAEBAgQEAAH/XAAKQEBISFBISFD/ZAAlAAFDcmVhdGVkIGJ5IE
            9wZW5KUEVHIHZlcnNpb24gMi41LjT/kAAKAAAAAAFQAAH/k8fUfBFQUi2kr6jIQfBXPOXPfxBjwHX+wAAAAGBBUe5TRC0pHtKgQtKRd1VgWm8AnxKT6Dx/JxtiXPrl39cu
            /k43z7TMMXcPK7jzwcENbJaeAS2gJ8wfM5JIEenAAAAAGEhL5cNAM60E3dwpruqUoMM3N221H9qn34KQFABYFeAv/y3+c+VFmQnUAADBTt9p60wNlDVKsMyUARmz5EEpm9
            P0QSmb0/MC0wSmVO8ccCe4iHhayi8QN/zI0KHr0AKHYz9/zJX9EePrl37jn8+0GBQAXK9yT8D5A4ArsMUetrBvx9okACuwxR3va0AOGYCwH2IGVuvnv8faIgAsXMby9a/l
            irCQl8FDZYYuP4DA+QYASnbFP/99RBgDCP9/w+oNAEp2xT+JC/I6AABhIS/H2iAASyLHP4hqonAAAGEeXwZCX4D/2Q==
            """,
        ["Palette"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAANPanAyaAAAABZpaGRyAAAAPAAAADAAAQcHAAAAAAAPY29scgEAAAAAABAAAAMOcGNscgEAAwcHB8goKMgoKM
            goKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgo
            KMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKM
            goKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgo
            KMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKMgoKChQyChQyChQyChQyC
            hQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQ
            yChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyC
            hQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQ
            yChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyChQyAAAABRjbWFwAAABAAAAAQEAAA
            ECAAABDWpwMmP/T/9RACkAAAAAADAAAAA8AAAAAAAAAAAAAAAwAAAAPAAAAAAAAAAAAAEHAQH/UgAMAAAAAQACBAQAAf9cAApAQEhIUEhIUP9kACUAAUNyZWF0ZWQgYnkg
            T3BlbkpQRUcgdmVyc2lvbiAyLjUuNP+QAAoAAAAAAJUAAf+Tz7VcEVBQFSX9nkxF9x5W+bNnyRo9UzHDmAYNq1fQpghaUj2lQIWlIu6rIMqdYP8xJ7SoELSke0qBC0pF3V
            ZAZS1+KJ7Ti/FE9pxfiiREvbwAGV8fj+g8fycbx9ooACuwxR3vayWKsJCQy9B+Ej0JhsLfx9oiAEp2xT//MIM4AAAwkJR4CGEf/9k=
            """,
        ["Ycc"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAAAtanAyaAAAABZpaGRyAAAAPAAAADAAAwcHAAAAAAAPY29scgEAAAAAABIAAAHDanAyY/9P/1EALwAAAAAAMA
            AAADwAAAAAAAAAAAAAADAAAAA8AAAAAAAAAAAAAwcBAQcBAQcBAf9SAAwAAAABAQIEBAAB/1wACkBASEhQSEhQ/2QAJQABQ3JlYXRlZCBieSBPcGVuSlBFRyB2ZXJzaW9u
            IDIuNS40/5AACgAAAAABRQAB/5PH1HwRUFItpK+oyEHwVzzlz38QY8B1/sAAAABgQVHuU0QtKR7SoELSkXdVYFpvAJ8Sk+g8fycbYlz65d/XLv5ON8+0zDF3Dyu488HBDW
            yWngEtoCfMHzOSSBHpwAAAABhIS+XDQDOtBN3cKa7qlKDDNzdttR/ap9+CkBQAWBXgL/8t/nPlRZkJ1AAAwU7faetMDZQ1SrDMlAEZs+RBKZvT9EEpm9PzAtMEplTvHHAn
            uIh4WsovEDf8yNCh69ACh2M/f8yV/RHj65d+45/A+QOAK7DFHrawb8faJAArsMUd72tADhmAsB9iBlbr57/H2iIALFzG8vWv5YqwkJfBQ2WGLj/A+QYASnbFP/99RBgDCP
            9/w+oNAEp2xT+JC/I6AABhIS/H2iAASyLHP4hqonAAAGEeXwZCX//Z
            """,
        ["GrayAlpha"] = """
            AAAADGpQICANCocKAAAAFGZ0eXBqcDIgAAAAAGpwMiAAAABDanAyaAAAABZpaGRyAAAAPAAAADAAAgcHAAAAAAAPY29scgEAAAAAABEAAAAWY2RlZgACAAAAAAABAAEAAQ
            AAAAABG2pwMmP/T/9RACwAAAAAADAAAAA8AAAAAAAAAAAAAAAwAAAAPAAAAAAAAAAAAAIHAQEHAQH/UgAMAAAAAQACBAQAAf9cAApAQEhIUEhIUP9kACUAAUNyZWF0ZWQg
            YnkgT3BlbkpQRUcgdmVyc2lvbiAyLjUuNP+QAAoAAAAAAKAAAf+Tz7VcEVBQFSX9nkxF9x5W+bNnyRo9UzHDmAYNq1fQpghaUj2lQIWlIu6rIMqdYP8xJ7SoELSke0qBC0
            pF3VZAZS1+KJ7Ti/FE9pxfiiREvbwAGV8fj+g8fycbz7QYFABcr3JPx9ooACuwxR3vayWKsJCQy9B+Ej0JhsLfgMfaIgBKdsU//zCDOAAAMJCUeAhhH4D/2Q==
            """,
    };

    private static IdentityDocument Document(string image)
    {
        byte[] certificate = [1];
        string[] fields = ["E00000001", "TEST", "ION", "MDA", "MDA", "M", "900614", "350101", "", "", "", "", ""];
        using var copy = new MemoryStream();
        copy.Write([0x49, 0x44, 0x50, 1]);
        copy.Write(SHA256.HashData(certificate));
        foreach (var field in fields)
        {
            copy.WriteByte((byte)field.Length);
            copy.Write(Encoding.ASCII.GetBytes(field));
        }
        copy.Write(Convert.FromBase64String(s_images[image]));
        copy.Write(SHA256.HashData(copy.ToArray()));
        return IdentityDocument.FromSavedPreview(copy.ToArray(), certificate);
    }

    [Theory]
    [InlineData("Rgb")]
    [InlineData("RgbStream")]
    [InlineData("Gray")]
    [InlineData("GrayStream")]
    [InlineData("Palette")]
    public void A_photo_is_wrapped_as_it_is_and_keeps_its_own_colours(string image)
    {
        var document = Document(image);

        var page = PortraitPage.Of(document);

        Assert.NotNull(page);
        Assert.True(page.AsSpan().IndexOf(document.Portrait.Span) > 0);
        var text = Encoding.Latin1.GetString(page);
        Assert.Contains("/MediaBox[0 0 48 60]", text, StringComparison.Ordinal);
        Assert.Contains($"/Width 48/Height 60/Filter/JPXDecode/Length {document.Portrait.Length}>>", text, StringComparison.Ordinal);
        Assert.DoesNotContain("/ColorSpace", text, StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("Rgba")]
    [InlineData("RgbaStream")]
    [InlineData("GrayAlpha")]
    [InlineData("Ycc")]
    public void A_photo_Windows_would_draw_wrong_is_refused(string image) => Assert.Null(PortraitPage.Of(Document(image)));

#if WINDOWS
    [Theory]
    [InlineData("Rgb", 0xC82828, 0x2850C8)]
    [InlineData("RgbStream", 0xC82828, 0x2850C8)]
    [InlineData("Gray", 0x3C3C3C, 0xC8C8C8)]
    [InlineData("GrayStream", 0x3C3C3C, 0xC8C8C8)]
    [InlineData("Palette", 0xC82828, 0x2850C8)]
    public async Task Windows_exports_the_original_size_and_colours(string image, int left, int right)
    {
        var png = await MoldSign.App.Services.CardPortrait.PngAsync(Document(image));
        Assert.NotNull(png);
        using var output = new Windows.Storage.Streams.InMemoryRandomAccessStream();
        using var writer = new Windows.Storage.Streams.DataWriter(output.GetOutputStreamAt(0));
        writer.WriteBytes(png);
        await writer.StoreAsync();
        output.Seek(0);
        var decoder = await Windows.Graphics.Imaging.BitmapDecoder.CreateAsync(output);
        Assert.Equal((48u, 60u), (decoder.PixelWidth, decoder.PixelHeight));
        var pixels = (await decoder.GetPixelDataAsync(Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8,
            Windows.Graphics.Imaging.BitmapAlphaMode.Ignore, new Windows.Graphics.Imaging.BitmapTransform(),
            Windows.Graphics.Imaging.ExifOrientationMode.IgnoreExifOrientation,
            Windows.Graphics.Imaging.ColorManagementMode.DoNotColorManage)).DetachPixelData();

        void Near(int expected, int x)
        {
            var at = (30 * (int)decoder.PixelWidth + x) * 4;
            for (var channel = 0; channel < 3; channel++) Assert.InRange(pixels[at + channel] - ((expected >> (8 * channel)) & 0xFF), -3, 3);
        }
        Near(left, 12);
        Near(right, 36);
    }
#endif
}
