using Fields = System.Collections.Generic.Dictionary<string, object>;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    private static int CheckPreview()
    {
        try
        {
            var files = (Fields)Load("manifest.json")["files"];
            var pdf = Convert.FromBase64String((string)((Fields)files["object-streams"])["pdfBase64"]);
            var rendered = PdfRenderer.Render(pdf, 0);
            Require(rendered.PageCount == 2 && rendered.Width == 595 && rendered.Height == 842 &&
                rendered.Image.PixelWidth > 0 && rendered.Image.PixelHeight > 0, "native preview");
            Console.WriteLine($"PDF preview rendered {rendered.Image.PixelWidth} by {rendered.Image.PixelHeight} pixels.");
            return 0;
        }
        catch (Exception error)
        {
            Console.Error.WriteLine($"PDF preview failed ({error.GetType().Name}).");
            return 1;
        }
    }
}
