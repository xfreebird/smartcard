using System.Globalization;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using MoldSign.Core;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // A genuine image XObject in a new revision of the synthetic object-stream PDF.
    // Its one MiB of binary data reproduces the slow whole-document CLR 4 regex path.
    private static void CheckImagePdf(byte[] original, byte[] certificate, RSA key, Timestamp timestamp)
    {
        var document = new PdfStructure(original);
        var page = StampPdf.Pages(document, document.Catalog())[0];
        var update = new PdfIncrement(document);
        var image = update.Allocate();
        var contents = update.Allocate();
        var pixels = new byte[1024 * 1024];
        for (var i = 0; i < pixels.Length; i++) pixels[i] = unchecked((byte)i);
        Encoding.ASCII.GetBytes("endobj\n7 1 obj <</ByteRange [0 2 500 3]/Contents<00>>> endobj").CopyTo(pixels, 0);
        update.Put(image, "<</Type/XObject/Subtype/Image/Width 1024/Height 1024/ColorSpace/DeviceGray" +
            "/BitsPerComponent 8/Length 1048576>>\nstream\n" + Encoding.GetEncoding(28591).GetString(pixels) + "\nendstream");
        const string draw = "q 128 0 0 128 24 24 cm /FixtureImage Do Q";
        update.Put(contents, "<</Length " + draw.Length.ToString(CultureInfo.InvariantCulture) + ">>\nstream\n" + draw + "\nendstream");
        var objects = PdfDict.Empty.With("/FixtureImage", PdfValue.Ref(image, 0));
        var resources = PdfDict.Empty.With("/XObject", PdfValue.Dict(objects));
        update.Put(page.Number, page.Dict.With("/Resources", PdfValue.Dict(resources))
            .With("/Contents", PdfValue.Ref(contents, 0)).Serialized);
        byte[] input = [.. original, .. update.Finish(original.Length - document.Origin)];
        using var http = new HttpClient(timestamp);
        var signer = new PadesSigner(new TrustServices(http));
        var signed = signer.Sign(input, certificate, info =>
            key.SignHash(info.Skip(info.Length - 32).ToArray(), HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        Require(timestamp.Calls == 1 && signed.Length > pixels.Length, "image PDF signing");
        CheckOfflineVerification(signed);
    }

    // Use the same validator as the app on the PDF the CLR 4 signer just created.
    // The independent Bouncy Castle check alone would miss Windows CMS decode errors.
    private static void CheckOfflineVerification(byte[] signed)
    {
        var reports = Validator.ValidatePdf(signed);
        Require(reports.Count == 1, "one PDF verification report");
        var report = reports[0];
        Require(!report.VerificationIncomplete && report.CertificateDetails.Count > 0 &&
            report.Signer.Length != 0 && report.SigningTime.Length != 0 && !string.IsNullOrEmpty(report.TimestampTime),
            "complete PDF verification metadata");
        Require(report.Level == "PAdES-B-T", "PDF CMS and timestamp decoding");
        Require(report.ContentIntact, "PDF signed content");
        Require(report.SignatureValid, "PDF RSA signature");
        Require(report.TimestampImprintValid == true, "PDF timestamp imprint");
        Require(!report.TimestampSignatureValidated && !report.RevocationValidated, "offline PDF verification limits");
        Require(!report.ChainTrusted && report.Verdict == Verdict.Indeterminate &&
            Validator.OverallVerdict(reports) == Verdict.Indeterminate, "untrusted synthetic PDF issuer");

        var changed = (byte[])signed.Clone();
        changed[7] ^= 1; // One signed byte, leaving the signature and byte ranges untouched.
        var modified = Validator.ValidatePdf(changed).Single();
        Require(modified.SignatureValid && !modified.ContentIntact && modified.Verdict == Verdict.Invalid,
            "changed PDF content");
        var appended = Validator.ValidatePdf([.. signed, (byte)'\n']).Single();
        Require(appended.SignatureValid && !appended.ContentIntact && appended.Verdict == Verdict.Invalid,
            "uncovered PDF suffix");
    }
}
