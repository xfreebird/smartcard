using System.Security.Cryptography.Xml;
using System.Text;
using System.Xml;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class LegacySigningTests
{
    [Theory]
    [InlineData(LegacySignatureFormat.XadesBes, XadesPackaging.Detached, "XAdES-BES")]
    [InlineData(LegacySignatureFormat.XadesBes, XadesPackaging.Enveloping, "XAdES-BES")]
    [InlineData(LegacySignatureFormat.XadesT, XadesPackaging.Detached, "XAdES-T")]
    [InlineData(LegacySignatureFormat.XadesT, XadesPackaging.Enveloping, "XAdES-T")]
    [InlineData(LegacySignatureFormat.XadesC, XadesPackaging.Detached, "XAdES-C")]
    [InlineData(LegacySignatureFormat.XadesC, XadesPackaging.Enveloping, "XAdES-C")]
    public void Xml_signs_only_the_snapshot_and_the_specified_level(
        LegacySignatureFormat format, XadesPackaging packaging, string level)
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var original = "Știință și cultură <&>"u8.ToArray();
        var input = files.Write("example.txt", original);
        var output = Path.Combine(files.DirectoryPath, "signature.xml");
        var service = Service(signer, pki, () => new SimulatedIDPrime(signer));
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var steps = new List<SigningStep>();
        service.Progress = step =>
        {
            steps.Add(step);
            // The input was captured before connecting. A subsequent path read would sign different bytes.
            if (step == SigningStep.Connecting) File.WriteAllText(input, "changed after selection");
        };
        service.SignFile(input, output, selected, _ => SimulatedIDPrime.UserPin, new(format, packaging),
            expectedInputSha256: LegacySigningService.InputSha256(input));
        var timestamped = format != LegacySignatureFormat.XadesBes;
        var complete = format == LegacySignatureFormat.XadesC;
        Assert.Equal(1, signer.SignCalls);
        Assert.Equal(timestamped ? 1 : 0, pki.TimestampRequests);
        Assert.Equal(complete ? 1 : 0, pki.OcspRequests);
        Assert.Equal(complete ? 2 : 0, pki.CrlRequests);
        var expected = new List<SigningStep> { SigningStep.Connecting, SigningStep.ReadingCertificate,
            SigningStep.VerifyingPin, SigningStep.Signing };
        if (timestamped) expected.Add(SigningStep.Timestamping);
        if (complete) expected.Add(SigningStep.Revocation);
        expected.AddRange([SigningStep.Writing, SigningStep.Done]);
        Assert.Equal(expected, steps);

        var xml = XadesXml.Parse(File.ReadAllBytes(output));
        var signature = xml.DocumentElement!;
        var info = XadesXml.Child(signature, "SignedInfo");
        Assert.Equal(XadesXml.RsaSha256, XadesXml.Child(info, "SignatureMethod").GetAttribute("Algorithm"));
        Assert.Equal(complete ? 2 : 0, xml.GetElementsByTagName("OCSPRef", XadesXml.Xades).Count);
        Assert.Equal(complete ? 2 : 0, xml.GetElementsByTagName("CRLRef", XadesXml.Xades).Count);
        VerificationReport report;
        if (packaging == XadesPackaging.Detached)
        {
            // The matching file is beside the signature. It must still be supplied explicitly.
            var missing = Assert.Single(LegacyVerification.VerifyFile(output));
            Assert.Equal("example.txt", Assert.Single(missing.MissingDetachedReferences));
            Assert.Equal(Verdict.Invalid, missing.Verdict);
            Assert.Equal(Verdict.Invalid, Assert.Single(LegacyVerification.VerifyFile(output, [input])).Verdict);
            File.WriteAllBytes(input, original);
            report = Assert.Single(LegacyVerification.VerifyFile(output, [input]));
        }
        else
        {
            var standard = new SignedXml(xml);
            standard.LoadXml(signature);
            Assert.True(standard.CheckSignature(signer.Key));
            report = Assert.Single(LegacyVerification.VerifyFile(output));
            var payload = signature.ChildNodes.OfType<XmlElement>().Single(e => e.HasAttribute("Encoding"));
            Assert.Equal(original, Convert.FromBase64String(payload.InnerText));
            payload.InnerText = Convert.ToBase64String("tamper"u8);
            var changed = Validator.ValidateXades(Encoding.UTF8.GetBytes(xml.OuterXml), new Dictionary<string, byte[]>());
            Assert.Equal(Verdict.Invalid, Assert.Single(changed).Verdict);
        }
        Assert.True(report.SignatureValid && report.ContentIntact, report.Notes);
        Assert.Equal(level, report.Level);
        Assert.Equal(timestamped ? true : (bool?)null, report.TimestampImprintValid);
        Assert.False(report.TimestampSignatureValidated || report.RevocationValidated || report.ChainTrusted);
        Assert.Equal(Verdict.Indeterminate, report.Verdict); // synthetic CA is outside the production trust path
    }

    [Fact]
    public void Eid_stamp_binds_the_preview_and_covers_the_reason_and_widget()
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer);
        using var files = new TestFiles();
        var original = MinimalPdf();
        var input = files.Write("example.pdf", original);
        var output = Path.Combine(files.DirectoryPath, "signed.pdf");
        var service = Service(signer, pki, () => new Eid(signer));
        var selected = Assert.Single(service.Certificates(EidReader));
        var options = new LegacySigningOptions(Stamp: new PdfStampPlacement(Language: PdfStampLanguage.En,
            Emblem: PdfStampEmblem.None).BoundTo(original), Reason: PdfSignatureReason.Approved);

        File.WriteAllBytes(input, MinimalPdf(existingAcro: true));
        var error = Assert.Throws<CardException>(() => service.SignFile(input, output, selected,
            _ => throw new InvalidOperationException("Unexpected consent"), options));
        Assert.Equal(CardErrorKind.Format, error.Kind);
        Assert.False(File.Exists(output));
        Assert.Equal(0, signer.SignCalls + pki.TimestampRequests);

        File.WriteAllBytes(input, original);
        var steps = new List<SigningStep>();
        service.Progress = steps.Add;
        service.SignFile(input, output, selected, _ => new string('0', 4), options);
        var signed = File.ReadAllBytes(output);
        VerifyPdf(original, signed, signer);
        Assert.Equal([SigningStep.Connecting, SigningStep.Authenticating, SigningStep.ReadingCertificate,
            SigningStep.VerifyingPin, SigningStep.Signing, SigningStep.Timestamping, SigningStep.Writing, SigningStep.Done], steps);
        var pdf = Encoding.Latin1.GetString(signed);
        Assert.Contains("/Subtype /Widget", pdf);
        Assert.Contains("/AP << /N", pdf);
        Assert.Contains("/Reason(Approved)", pdf);
        var index = pdf.IndexOf("Approved", StringComparison.Ordinal);
        signed[index] ^= 1;
        Assert.Equal(Verdict.Invalid, Assert.Single(Validator.ValidatePdf(signed)).Verdict);
    }

    [Theory]
    [InlineData("key", CardErrorKind.CardChanged, 0)]
    [InlineData("lost", CardErrorKind.CardNotResponding, 1)]
    [InlineData("tsa", CardErrorKind.Network, 1)]
    public void Xml_failure_never_retries_or_downgrades(string mode, CardErrorKind kind, int attempts)
    {
        using var signer = new TestIdentity();
        using var pki = new FakePki(signer) { FailFirstTimestamp = mode == "tsa" };
        using var files = new TestFiles();
        var input = files.Write("input.bin", [1, 2, 3]);
        var output = Path.Combine(files.DirectoryPath, "signed.xml");
        SimulatedIDPrime? token = null;
        var service = Service(signer, pki, () => token = new SimulatedIDPrime(signer) { LosePinAnswer = mode == "lost" });
        service.ExperimentalTokens = true;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var approvals = 0;
        var error = Assert.Throws<CardException>(() => service.SignFile(input, output, selected, _ =>
        {
            approvals++;
            if (mode == "key") token!.Files[5][1]++;
            return SimulatedIDPrime.UserPin;
        }, new(LegacySignatureFormat.XadesC)));
        Assert.Equal(kind, error.Kind);
        Assert.Equal(1, approvals);
        Assert.Equal(attempts, token!.PinAttempts);
        Assert.Equal(mode == "tsa" ? 1 : 0, pki.TimestampRequests);
        Assert.Equal(0, pki.OcspRequests + pki.CrlRequests);
        Assert.Equal([input], Directory.GetFiles(files.DirectoryPath));
    }
}
