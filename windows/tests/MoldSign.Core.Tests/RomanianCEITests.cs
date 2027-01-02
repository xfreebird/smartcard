using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>
/// A Romanian identity card in a reader, with no setting anywhere: the card says which card it is, and the same
/// calls that sign with a Moldovan card sign with it (spec/country-profiles.md, "The card says which card it is" and
/// "One flow, adjusted by the card"). Synthetic card, key, PIN and card access number. A Romanian signature has no
/// timestamp: the fake authority is there to count that nothing was asked of it.
/// </summary>
public sealed class RomanianCEITests : IDisposable
{
    [Fact]
    public void PrintedCanRequiresOneUnambiguousNumber()
    {
        Assert.Equal("012345", IdentityDocumentRows.AccessNumber(["CAN 012345", "012345", "20280801"]));
        Assert.Null(IdentityDocumentRows.AccessNumber(["012345", "654321"]));
        Assert.Null(IdentityDocumentRows.AccessNumber(["AB012345", "0123457", "O12345"]));
    }

    private const string SyntheticPin = "012345";
    /// <summary>The number printed on the synthetic card. Not a PIN: it opens the contactless channel only.</summary>
    private const string SyntheticCan = "012345";
    private readonly string _folder = Directory.CreateTempSubdirectory().FullName;
    private readonly ECDsa _key = ECDsa.Create(ECCurve.NamedCurves.nistP384);
    private readonly TestIdentity _authority = new();
    private readonly FakePki _pki;
    private readonly byte[] _certificate;
    private readonly string _input;
    private readonly SigningService _service;
    private readonly Reader _reader;

    public RomanianCEITests()
    {
        _pki = new FakePki(_authority);
        _certificate = Certificate("Alice");
        _reader = new Reader(_certificate, _key);
        _service = new SigningService(() => _reader, _pki.Trust);
        _input = Write("contract.pdf", MinimalPdf());
    }

    private byte[] Certificate(string holder)
    {
        var request = new CertificateRequest("CN=" + holder, _key, HashAlgorithmName.SHA384);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        return cert.RawData;
    }

    private string Write(string name, byte[] bytes)
    {
        var path = Path.Combine(_folder, name);
        File.WriteAllBytes(path, bytes);
        return path;
    }

    public void Dispose()
    {
        _pki.Dispose();
        _authority.Dispose();
        _key.Dispose();
        Directory.Delete(_folder, recursive: true);
    }

    private string Sha1 => Convert.ToHexString(SHA1.HashData(_reader.Certificate));
    private string Sha256 => Convert.ToHexString(SHA256.HashData(_reader.Certificate));

    private SignResult Sign(ConsentProvider consent, SignatureFormat format = SignatureFormat.PadesT, PdfStampPlacement? stamp = null) =>
        _service.SignDocument(new(_input, format, stamp), XadesPackaging.Detached, consent, _reader.ReaderName, Sha1, Sha256, null);

    private static ConsentResult Approve(ConsentRequest _) => ConsentResult.WithPin(SyntheticPin);

    // MARK: - The card says which card it is

    [Fact]
    public void Card_is_recognised_without_a_setting_or_a_PIN()
    {
        var summary = _service.Certificate(_reader.ReaderName);
        Assert.True(summary.IsRomanianCEI);
        Assert.False(summary.IsUsbToken);
        Assert.Equal(_certificate, summary.Der);
        Assert.True(Assert.Single(_service.Certificates(_reader.ReaderName)).IsRomanianCEI);
        Assert.True(Assert.Single(_service.ListCards([_reader.ReaderName])).Certificate!.IsRomanianCEI);
        // Nothing that verifies, authenticates or signs: the fixture refuses every such command by throwing.
        Assert.All(_reader.Commands, command => Assert.Contains(command[1], new byte[] { 0xA4, 0xB0 }));
        Assert.Equal(0, _reader.Attempts);
    }

    [Fact]
    public void Country_follows_the_key_of_a_certificate()
    {
        Assert.True(CertificateSummary.FromDer(_certificate).IsRomanianCEI);
        Assert.False(CertificateSummary.FromDer(_authority.Certificate).IsRomanianCEI);
        using var other = ECDsa.Create(ECCurve.NamedCurves.nistP256);
        var request = new CertificateRequest("CN=Other curve", other, HashAlgorithmName.SHA256);
        using var cert = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        Assert.False(CertificateSummary.FromDer(cert.RawData).IsRomanianCEI);
    }

    [Fact]
    public void Card_that_says_it_is_Romanian_without_a_readable_certificate_stops_there()
    {
        Assert.True(RomanianCEIProfile.IsRomanian(_reader.Atr));
        Assert.False(RomanianCEIProfile.IsMoldovan(_reader.Atr));
        _reader.CertificateStatus = 0x6A82;
        var failure = Assert.Throws<CardException>(() => _service.Certificate(_reader.ReaderName));
        Assert.Equal(CardErrorKind.UnexpectedResponse, failure.Kind);
        // Never the Moldovan mutual authentication, a PIN or a signature.
        Assert.All(_reader.Commands, command => Assert.Contains(command[1], new byte[] { 0xA4, 0xB0 }));
        Assert.DoesNotContain(_reader.Commands, command => command[1] is 0x20 or 0x22 or 0x82 or 0x84 or 0x86 or 0x88 or 0x2A);
    }

    [Fact]
    public void Moldovan_card_that_names_itself_is_asked_nothing_else()
    {
        var card = new Recorder { Atr = Convert.FromHexString("3BDF96008131FE4580738421E0574D44415F415350810F78") };
        Assert.True(RomanianCEIProfile.IsMoldovan(card.Atr));
        var service = new SigningService(() => card);
        Assert.ThrowsAny<CardException>(() => service.Certificate(card.ReaderName));
        Assert.DoesNotContain(card.Commands, command => Convert.ToHexString(command) == "00A4020C02CE8E");
        // Its session starts with its usual first commands.
        Assert.Equal("00A4040010A000000077030C60000000FE0000050000", Convert.ToHexString(card.Commands[0]));
        Assert.Equal("00A4000C023F0000", Convert.ToHexString(card.Commands[1]));
        Assert.Equal(0, card.Exclusive);
    }

    [Fact]
    public void Unknown_card_is_asked_once_and_then_served_as_a_Moldovan_card()
    {
        var card = new Recorder { Atr = Convert.FromHexString("3B8F800180318065B0850300EF120FFE829000") };
        Assert.False(RomanianCEIProfile.IsMoldovan(card.Atr) || RomanianCEIProfile.IsRomanian(card.Atr));
        var service = new SigningService(() => card);
        var failure = Assert.ThrowsAny<CardException>(() => service.Certificate(card.ReaderName));
        Assert.NotEqual(CardErrorKind.CardChanged, failure.Kind);
        Assert.Single(card.Commands, command => Convert.ToHexString(command) == "00A4020C02CE8E");
        // The question is four read-only commands at most; the Moldovan session follows it.
        Assert.Equal("00A4020C02CE8E", Convert.ToHexString(card.Commands[2]));
        Assert.Equal("00A4040010A000000077030C60000000FE0000050000", Convert.ToHexString(card.Commands[3]));
        Assert.Equal("00A4000C023F0000", Convert.ToHexString(card.Commands[4]));
        Assert.DoesNotContain(card.Commands, command => command[1] is 0x20 or 0x2A);
    }

    [Fact]
    public void Transport_that_reports_no_answer_to_reset_is_served_as_before()
    {
        var card = new Recorder();
        var service = new SigningService(() => card);
        Assert.ThrowsAny<CardException>(() => service.Certificate(card.ReaderName));
        Assert.DoesNotContain(card.Commands, command => Convert.ToHexString(command) == "00A4020C02CE8E");
        Assert.Equal("00A4040010A000000077030C60000000FE0000050000", Convert.ToHexString(card.Commands[0]));
    }

    [Fact]
    public void Card_in_a_reader_that_is_not_local_is_never_asked()
    {
        var card = new Recorder { Local = false };
        Assert.Null(RomanianCEICard.Probe(card));
        Assert.Empty(card.Commands);
    }

    [Fact]
    public void Lost_connection_during_the_question_is_an_error_not_an_answer()
    {
        var card = new Recorder { LoseAt = 1 };
        var failure = Assert.Throws<CardException>(() => RomanianCEICard.Probe(card));
        Assert.Equal(CardErrorKind.CardNotResponding, failure.Kind);
        Assert.Equal(0, card.Exclusive);
    }

    // MARK: - One flow, adjusted by the card

    // scripts/ci/check_cei_tests.py asks for five cases of this class by name: this one,
    // Card_swap_after_approval_stops_before_VERIFY, Wrong_PIN_is_never_retried,
    // Chip_images_are_verified_and_bound_before_signing and Protected_chip_read_rejects_invalid_MAC_and_changed_certificate.
    /// <summary>
    /// A signature without a timestamp asks no service at all, and nothing of the Moldovan card is in it: the
    /// card in the reader signs, and the file is checked, with no network.
    /// </summary>
    [Fact]
    public void Contact_signs_and_verifies_without_Moldovan_services()
    {
        var input = Write("notes.txt", "notes for the meeting"u8.ToArray());
        var output = _service.SignDocument(new(input, SignatureFormat.XadesBes), XadesPackaging.Detached, Approve,
            _reader.ReaderName, Sha1, Sha256, null);
        Assert.Equal(1, _reader.Attempts);
        Assert.Equal(1, _reader.Signatures);
        var document = new System.Xml.XmlDocument { PreserveWhitespace = true };
        document.Load(Assert.Single(output.OutputFiles));
        var carried = document.GetElementsByTagName("X509Certificate", "http://www.w3.org/2000/09/xmldsig#")
            .Cast<System.Xml.XmlNode>().Select(node => Convert.FromBase64String(node.InnerText)).ToArray();
        // The signer alone: no Moldovan authority, and a synthetic issuer is not one of the two CEI authorities.
        Assert.Equal(_reader.Certificate, Assert.Single(carried));
        var report = Assert.Single(_service.Verify(output.OutputFiles[0], [input]));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.False(report.ChainTrusted);
        Assert.Null(report.TimestampTime);
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
    }

    [Fact]
    public void Signs_a_PDF_without_a_timestamp_and_asks_no_timestamp_service()
    {
        var steps = new List<SigningStep>();
        _service.Progress += (_, step) => steps.Add(step);
        var output = Sign(request =>
        {
            Assert.True(request.Certificate.IsRomanianCEI);
            // The person is told what is made: a PDF signature, not one with a timestamp.
            Assert.Equal("PAdES-B-B", request.Format);
            return ConsentResult.WithPin(SyntheticPin);
        });
        Assert.Equal("PAdES-B-B", output.Format);
        Assert.Equal(1, _reader.Attempts);
        Assert.Equal(1, _reader.Signatures);
        // The first form of the signing command: the key is chosen and asked to sign, the PIN went once.
        Assert.Equal(["002000050C303132333435FFFFFFFFFFFF", "002241A4098004FF20080084018E"], _reader.Sent.Take(2));
        Assert.StartsWith("0088000030", _reader.Sent[2]);
        Assert.Equal(3, _reader.Sent.Count);
        Assert.Equal(1, _reader.Unpowered);
        Assert.Equal(0, _reader.Exclusive);
        // Nothing about the signature is sent anywhere, and the progress has no timestamp step.
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
        Assert.Equal([SigningStep.Connecting, SigningStep.Authenticating, SigningStep.ReadingCertificate, SigningStep.VerifyingPin,
            SigningStep.Signing, SigningStep.Writing, SigningStep.Done], steps);
        var bytes = File.ReadAllBytes(Assert.Single(output.OutputFiles));
        var text = Encoding.Latin1.GetString(bytes);
        Assert.DoesNotContain("/Location(Moldova)", text);
        Assert.DoesNotContain("MoldSign Signature", text);
        // Neither Moldovan authority is in the signature (its bytes are written in hex).
        foreach (var authority in ChainCertificates.All)
            Assert.DoesNotContain(Convert.ToHexString(authority), text, StringComparison.OrdinalIgnoreCase);
        Assert.Contains(Convert.ToHexString(_reader.Certificate), text, StringComparison.OrdinalIgnoreCase);
        var report = Assert.Single(Validator.ValidatePdf(bytes));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Equal("PAdES-B-B", report.Level);
        Assert.Null(report.TimestampTime);
        Assert.Null(report.TimestampImprintValid);
        // A synthetic issuer is not one of the two CEI authorities.
        Assert.False(report.ChainTrusted);
        bytes[7] = (byte)'6';
        Assert.False(Assert.Single(Validator.ValidatePdf(bytes)).ContentIntact);
    }

    /// <summary>This app adds none, and a document signed elsewhere may carry one: the validators report it.</summary>
    [Fact]
    public void Timestamp_another_program_put_on_a_Romanian_signature_is_still_read()
    {
        byte[] Token(byte[] stamped) => _pki.Trust.GetTimestampToken(SHA256.HashData(stamped));
        byte[] Raw(byte[] digest) => _key.SignHash(digest, DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        var pdf = new PadesSigner(_pki.Trust).SignRomanian(MinimalPdf(), _certificate,
            digest => RomanianCEICard.DerSignature(Raw(digest)), timestamp: Token);
        var report = Assert.Single(Validator.ValidatePdf(pdf));
        Assert.True(report.ContentIntact && report.SignatureValid, report.Notes);
        Assert.Equal("PAdES-B-T", report.Level);
        Assert.NotNull(report.TimestampTime);
        Assert.True(report.TimestampImprintValid);
        Assert.Equal(1, _pki.TimestampRequests);

        var input = Write("notes.txt", "notes for the meeting"u8.ToArray());
        var xades = new XadesSigner(_pki.Trust);
        foreach (var packaging in (XadesPackaging[])[XadesPackaging.Detached, XadesPackaging.Enveloping])
        {
            var xml = Write($"{packaging}.xml", xades.SignRomanian([input], XadesFormat.T, packaging, _certificate, Raw, Token));
            var other = Assert.Single(_service.Verify(xml, packaging == XadesPackaging.Detached ? [input] : []));
            Assert.True(other.ContentIntact && other.SignatureValid, other.Notes);
            Assert.NotNull(other.TimestampTime);
        }
        Assert.Equal(3, _pki.TimestampRequests);
        // Without a token handed in, the signer makes the plain form only and asks nobody.
        Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() =>
            xades.SignRomanian([input], XadesFormat.T, XadesPackaging.Detached, _certificate, Raw)).Kind);
        Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() =>
            xades.SignRomanian([input], XadesFormat.C, XadesPackaging.Detached, _certificate, Raw, Token)).Kind);
        Assert.Equal(3, _pki.TimestampRequests);
        // Neither did the card sign anything for this.
        Assert.Equal(0, _reader.Attempts + _reader.Signatures);
    }

    /// <summary>
    /// One PIN entry for the batch; a reader session, the certificate check and VERIFY for each document. No
    /// timestamp service is asked. The caller names the card, as the app does.
    /// </summary>
    [Fact]
    public void Batch_asks_for_the_PIN_once_and_verifies_it_for_every_document() => SignBatch(namesTheCard: true);

    /// <summary>The same for a caller that names no card: the batch is named for the card that signs before anyone is asked.</summary>
    [Fact]
    public void Batch_without_a_named_card_is_named_for_the_card_that_signs() => SignBatch(namesTheCard: false);

    private void SignBatch(bool namesTheCard)
    {
        var second = Write("annex.pdf", MinimalPdf());
        var third = Write("notes.txt", "notes"u8.ToArray());
        var card = _service.Certificate(_reader.ReaderName);
        var consents = 0;
        // The batch as the app makes it: what the person chose, adjusted for the card that signs.
        SigningDocumentJob[] jobs = [new(_input, SignatureFormat.PadesT), new(second, SignatureFormat.PadesT),
            new SigningDocumentJob(third, SignatureFormats.Default(third)).For(card)];
        Assert.Equal(SignatureFormat.XadesBes, jobs[2].Format);
        var result = new DocumentBatchSigner(_service).Sign(jobs, _reader.ReaderName, Sha1, XadesPackaging.Detached, request =>
            {
                consents++;
                // The whole selection, each document by the name of what this card makes of it.
                Assert.Equal([$"{_input} · PAdES-B-B", $"{second} · PAdES-B-B", $"{third} · XAdES-BES"], request.Documents);
                Assert.Equal("PAdES-B-B / XAdES-BES", request.Format);
                return ConsentResult.WithPin(SyntheticPin);
            }, selectedCertificate: namesTheCard ? card : null);
        Assert.Null(result.Error);
        Assert.Equal(3, result.Completed.Count);
        Assert.Equal(["PAdES-B-B", "PAdES-B-B", "XAdES-BES"], result.Completed.Select(signed => signed.Format));
        Assert.Equal(1, consents);
        // A reader session, the certificate check and VERIFY for each document.
        Assert.Equal(3, _reader.Attempts);
        Assert.Equal(3, _reader.Signatures);
        Assert.Equal(3, _reader.Unpowered);
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
        Assert.All(result.Completed.Take(2), signed =>
        {
            var report = Assert.Single(Validator.ValidatePdf(File.ReadAllBytes(signed.OutputFiles[0])));
            Assert.True(report.SignatureValid);
            Assert.Null(report.TimestampTime);
        });
        var xml = Assert.Single(_service.Verify(result.Completed[2].OutputFiles[0], [third]));
        Assert.True(xml.SignatureValid);
        Assert.Null(xml.TimestampTime);
    }

    /// <summary>A selection a person approved is never named again, and only the same documents in the same order are.</summary>
    [Fact]
    public void Formats_of_a_batch_are_named_for_the_card_only_before_an_approval()
    {
        var card = _service.Certificate(_reader.ReaderName);
        var shown = new List<string>();
        ConsentRequest Request(string document, string format) => new()
            { Requester = "Tu", Documents = [document], Format = format, Certificate = card };
        using var batch = new BatchConsentSession(card.Sha1, "Tu", [new("a.pdf", "PAdES-T"), new("b.pdf", "PAdES-T")], request =>
        {
            shown.Add(request.Format);
            return ConsentResult.WithPin(SyntheticPin);
        });
        // Other documents, or another order, are not this batch.
        batch.NameFormats([new("b.pdf", "PAdES-B-B"), new("a.pdf", "PAdES-B-B")]);
        batch.NameFormats([new("a.pdf", "PAdES-B-B")]);
        batch.NameFormats([new("a.pdf", "PAdES-B-B"), new("b.pdf", "PAdES-B-B")]);
        Assert.False(batch.Request(Request("a.pdf", "PAdES-B-B")).IsCancelled);
        Assert.Equal(["PAdES-B-B"], shown);
        batch.NameFormats([new("a.pdf", "PAdES-T"), new("b.pdf", "PAdES-T")]);
        Assert.False(batch.Request(Request("b.pdf", "PAdES-B-B")).IsCancelled);
        Assert.Single(shown);
    }

    [Fact]
    public void Wrong_PIN_is_never_retried()
    {
        var second = Write("annex.pdf", MinimalPdf());
        _reader.Status = 0x63C1;
        var result = new DocumentBatchSigner(_service).Sign(
            [new(_input, SignatureFormat.PadesT), new(second, SignatureFormat.PadesT)],
            _reader.ReaderName, Sha1, XadesPackaging.Detached, Approve);
        var failure = Assert.IsType<CardException>(result.Error);
        Assert.Equal(CardErrorKind.WrongPin, failure.Kind);
        Assert.Equal(1, failure.RemainingAttempts);
        Assert.Empty(result.Completed);
        Assert.Equal(1, _reader.Attempts);
        Assert.Equal(0, _reader.Signatures);
        // After the refusal nothing more is sent: no key is chosen and nothing is asked to sign.
        Assert.Single(_reader.Sent);
        Assert.Equal(1, _reader.Unpowered);
        Assert.Equal(0, _pki.TimestampRequests);
        Assert.Equal(2, Directory.GetFiles(_folder).Length);
    }

    [Fact]
    public void Card_swap_after_approval_stops_before_VERIFY()
    {
        var failure = Assert.Throws<CardException>(() => Sign(_ =>
        {
            _reader.Certificate = Certificate("Bob");
            return ConsentResult.WithPin(SyntheticPin);
        }));
        Assert.Equal(CardErrorKind.CardChanged, failure.Kind);
        Assert.Equal(0, _reader.Attempts);
    }

    [Fact]
    public void Another_card_than_the_chosen_one_stops_before_consent()
    {
        var consents = 0;
        var failure = Assert.Throws<CardException>(() => _service.SignDocument(new(_input, SignatureFormat.PadesT),
            XadesPackaging.Detached, _ => { consents++; return ConsentResult.WithPin(SyntheticPin); }, _reader.ReaderName,
            Convert.ToHexString(SHA1.HashData(_authority.Certificate)), null, null));
        Assert.Equal(CardErrorKind.CardChanged, failure.Kind);
        Assert.Equal(0, consents + _reader.Attempts);
    }

    // MARK: - The signing PIN

    /// <summary>
    /// The signing PIN is six to twelve printable ASCII characters; the number printed on the card is exactly six
    /// digits and has its own check. The form that keeps a PIN on this computer follows the same rule.
    /// </summary>
    [Fact]
    public void Signing_PIN_and_CAN_have_separate_rules()
    {
        string[] pins = ["246810", "24681012", "Ab3$ef", "a b c d e f ", "246810246810"];
        string[] refused = ["", "2468", "24681", "2468102468101", "１２３４５６", "١٢٣٤٥٦", "246810\n", "parolă"];
        Assert.All(pins, pin => Assert.True(RomanianCEIProfile.AcceptsSigningPin(pin), pin));
        Assert.All(refused, pin => Assert.False(RomanianCEIProfile.AcceptsSigningPin(pin), pin));
        Assert.False(RomanianCEIProfile.AcceptsSigningPin(null));

        // The number printed on the card is exactly six digits, whatever the PIN may be.
        Assert.True(RomanianCEIProfile.AcceptsCan("246810"));
        string[] notNumbers = ["", "2468", "24681012", "Ab3$ef", "１２３４５６", "١٢٣٤٥٦", "24681 ", "246810\n"];
        Assert.All(notNumbers, can => Assert.False(RomanianCEIProfile.AcceptsCan(can), can));
        Assert.False(RomanianCEIProfile.AcceptsCan(null));
        // What a PIN may be never opens the contactless channel: nothing is sent to the card for it.
        foreach (var can in (string[])["Ab3$ef", "24681012", "246810246810"])
        {
            var peer = new CeiTravelPeer();
            Assert.Throws<IdentityDocumentException>(() => CeiPace.Open(peer, can, default));
            Assert.Equal(0, peer.Commands);
        }

        // "Save PIN" and "Change saved PIN" of a Romanian card: the same 6 to 12 characters, typed twice.
        var kind = MoldSign.Desktop.SavedPinKind.RomanianSigning;
        Assert.All(pins, pin => Assert.True(MoldSign.Desktop.SavedPinForm.CanSave(kind, pin, pin), pin));
        Assert.All(refused, pin => Assert.False(MoldSign.Desktop.SavedPinForm.IsValid(kind, pin), pin));
        Assert.False(MoldSign.Desktop.SavedPinForm.CanSave(kind, "Ab3$ef", "Ab3$eg"));
        Assert.Equal("ro_pin_hint", MoldSign.Desktop.SavedPinForm.ProblemKey(kind, "12345", ""));
        Assert.Equal("card_pin_mismatch", MoldSign.Desktop.SavedPinForm.ProblemKey(kind, "Ab3$ef", "Ab3$eg"));
        Assert.Null(MoldSign.Desktop.SavedPinForm.ProblemKey(kind, "Ab3$efgh90", "Ab3$efgh90"));
        Assert.Equal("ro_signing_pin", MoldSign.Desktop.SavedPinForm.LabelKey(kind));
        // A Moldovan card's form is as it was: 4 to 8 digits.
        var moldovan = MoldSign.Desktop.SavedPinKind.IdentityCard;
        Assert.True(MoldSign.Desktop.SavedPinForm.IsValid(moldovan, "1234"));
        Assert.False(MoldSign.Desktop.SavedPinForm.IsValid(moldovan, "Ab3$ef"));
        Assert.False(MoldSign.Desktop.SavedPinForm.IsValid(moldovan, "246810246810"));

        // The replacement of a saved PIN asks for the kind of the card it is for.
        var vault = new TokenPinIdentityTests.Vault();
        vault.Save(SyntheticPin, Sha1);
        var change = MoldSign.Desktop.SavedPinReplacement.ForCard(vault, Sha1, () => true, romanian: true)!;
        Assert.Equal(kind, change.Kind);
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Invalid, change.Save("1234", "1234"));
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Saved, change.Save("Ab3$efgh90", "Ab3$efgh90"));
        Assert.Equal("Ab3$efgh90", vault.Values[Sha1]);
        Assert.Equal(moldovan, MoldSign.Desktop.SavedPinReplacement.ForCard(vault, Sha1, () => true)!.Kind);
    }

    [Fact]
    public void PIN_outside_the_rule_never_reaches_the_card()
    {
        foreach (var pin in (string[])["", "1234", "12345", "1234567890123", "12345é", "123456\n", "１２３４５６"])
        {
            _reader.Pin = pin;
            var failure = Assert.Throws<CardException>(() => Sign(_ => ConsentResult.WithPin(pin)));
            Assert.True(failure.Kind == CardErrorKind.InvalidPinFormat, $"{pin.Length} characters: {failure.Kind}");
        }
        Assert.Equal(0, _reader.Attempts);
        Assert.Empty(_reader.Sent);
        Assert.Equal(0, _pki.TimestampRequests);
        Assert.Equal([Path.GetFileName(_input)], Directory.GetFiles(_folder).Select(Path.GetFileName));
    }

    /// <summary>ASCII, filled to twelve bytes with FF, whatever the PIN holds: once for a card that takes the first form.</summary>
    [Fact]
    public void Signing_PIN_may_be_longer_than_six_and_hold_letters()
    {
        foreach (var (pin, sent) in ((string, string)[])[("Ab3$efgh90", "41623324656667683930FFFF"),
                     ("246810246810", "323436383130323436383130"), ("a b c ", "612062206320FFFFFFFFFFFF")])
        {
            var reader = new Reader(_certificate, _key) { Pin = pin };
            var digest = Enumerable.Repeat((byte)0x31, 48).ToArray();
            Assert.True(_key.VerifyHash(digest, CardSignature(reader, digest, pin), DSASignatureFormat.Rfc3279DerSequence), sent);
            Assert.Equal(["002000050C" + sent], reader.Sent.Where(command => command.StartsWith("0020", StringComparison.Ordinal)));
            Assert.Equal(1, reader.Signatures);
        }
        // And through the whole path, from the consent to the signed PDF.
        _reader.Pin = "Ab3$efgh90";
        var output = Sign(_ => ConsentResult.WithPin("Ab3$efgh90"));
        Assert.True(Assert.Single(Validator.ValidatePdf(File.ReadAllBytes(output.OutputFiles[0]))).SignatureValid);
        Assert.Equal(["002000050C41623324656667683930FFFF"], _reader.Sent.Where(command => command.StartsWith("0020", StringComparison.Ordinal)));
    }

    // MARK: - What the card is sent

    private static IReadOnlyList<string> Selections => [.. CeiSigningForm.Signing.Select(form => Convert.ToHexString(form.Selection))];

    /// <summary>One signature straight from the card object, as the signing service asks for it after consent.</summary>
    private byte[] CardSignature(Reader reader, byte[] digest, string pin = SyntheticPin) =>
        RomanianCEICard.Probe(reader)!.Sign(digest, CertificateSummary.FromDer(reader.Certificate), pin);

    [Fact]
    public void Forms_of_the_signing_command_are_the_four_of_the_contract_in_their_order()
    {
        Assert.Equal(["002241A4098004FF20080084018E", "002241B6098004FF15080084018E", "002241B60384018E", "002241B60680010484018E"], Selections);
        Assert.Equal(["00880000", "002A9E9A", "002A9E9A", "002A9E9A"], CeiSigningForm.Signing.Select(form => Convert.ToHexString(form.Header)));
        Assert.Equal([false, true, true, true], CeiSigningForm.Signing.Select(form => form.AsksPinAgain));
    }

    /// <summary>
    /// Each later form alone: the earlier ones are refused, then the key is chosen, the PIN the card has accepted
    /// goes once more, and the card signs.
    /// </summary>
    [Fact]
    public void Card_that_refuses_a_form_is_asked_the_next_with_the_PIN_it_just_accepted()
    {
        for (var index = 1; index < Selections.Count; index++)
        {
            var reader = new Reader(_certificate, _key) { Accepted = [Selections[index]] };
            var digest = Enumerable.Repeat((byte)index, 48).ToArray();
            var signature = CardSignature(reader, digest);
            Assert.True(_key.VerifyHash(digest, signature, DSASignatureFormat.Rfc3279DerSequence), $"form {index + 1}");
            var sent = reader.Sent;
            Assert.Equal(Selections.Take(index + 1), sent.Skip(1).Take(index + 1));
            Assert.Equal(index + 4, sent.Count);
            Assert.StartsWith("00200005", sent[^2]);
            Assert.StartsWith("002A9E9A30", sent[^1]);
            // The same PIN both times, and never the command of a form the card refused.
            Assert.Equal(2, reader.Attempts);
            Assert.Equal(sent[0], sent[^2]);
            Assert.Equal(0, reader.Count(0x88));
            Assert.Equal(1, reader.Signatures);
            Assert.Equal(1, reader.Unpowered);
            Assert.Equal(0, reader.Exclusive);
        }
    }

    [Fact]
    public void Card_that_takes_no_form_got_the_PIN_once_and_signed_nothing()
    {
        var reader = new Reader(_certificate, _key) { Accepted = [] };
        var failure = Assert.Throws<CardException>(() => CardSignature(reader, new byte[48]));
        // The card's last refusal reaches the caller, as a status and not as a PIN error.
        Assert.Equal(CardErrorKind.UnexpectedStatus, failure.Kind);
        Assert.Equal((ushort)0x6A80, failure.StatusWord);
        Assert.Equal(Selections, reader.Sent.Skip(1));
        Assert.Equal(1, reader.Attempts);
        Assert.Equal(0, reader.Count(0x2A) + reader.Count(0x88) + reader.Signatures);
        Assert.Equal(1, reader.Unpowered);

        foreach (var size in new[] { 0, 95, 97 })
        {
            reader = new Reader(_certificate, _key) { Accepted = [Selections[0], Selections[1]], Answer = _ => new byte[size] };
            failure = Assert.Throws<CardException>(() => CardSignature(reader, new byte[48]));
            Assert.Equal(CardErrorKind.UnexpectedResponse, failure.Kind);
            Assert.Equal(1, reader.Count(0x22));
            Assert.Equal(1, reader.Count(0x88));
            Assert.Equal(1, reader.Attempts);
        }
    }

    /// <summary>The key was chosen and the card then refuses the signature command itself: that form is over, the next is asked.</summary>
    [Fact]
    public void Card_that_refuses_the_signature_command_of_a_form_is_asked_the_next_form()
    {
        var reader = new Reader(_certificate, _key) { Accepted = [Selections[0], Selections[2]], Unsupported = [0x88] };
        var digest = Enumerable.Repeat((byte)9, 48).ToArray();
        Assert.True(_key.VerifyHash(digest, CardSignature(reader, digest), DSASignatureFormat.Rfc3279DerSequence));
        var sent = reader.Sent;
        Assert.Equal(7, sent.Count);
        Assert.StartsWith("00200005", sent[0]);
        Assert.Equal(Selections[0], sent[1]);
        Assert.StartsWith("0088000030", sent[2]);
        Assert.Equal([Selections[1], Selections[2], sent[0]], sent.Skip(3).Take(3));
        Assert.StartsWith("002A9E9A30", sent[6]);
        Assert.Equal(1, reader.Signatures);
        // With no later form to take it, the refusal of the signature command is what the caller is told.
        reader = new Reader(_certificate, _key) { Unsupported = [0x88] };
        var failure = Assert.Throws<CardException>(() => CardSignature(reader, digest));
        Assert.Equal(CardErrorKind.UnexpectedStatus, failure.Kind);
        Assert.Equal((ushort)0x6A80, failure.StatusWord);
        reader = new Reader(_certificate, _key) { Accepted = [Selections[3]], Unsupported = [0x2A] };
        failure = Assert.Throws<CardException>(() => CardSignature(reader, digest));
        Assert.Equal(CardErrorKind.UnexpectedStatus, failure.Kind);
        Assert.Equal((ushort)0x6D00, failure.StatusWord);
        Assert.Equal(2, reader.Attempts);
        Assert.Equal(0, reader.Signatures);
    }

    /// <summary>The key is chosen and the card then refuses the PIN it accepted a moment ago: nothing more is sent.</summary>
    [Fact]
    public void PIN_refused_on_the_second_ask_stops_at_once()
    {
        foreach (var (status, kind, remaining) in ((ushort, CardErrorKind, int?)[])[(0x63C2, CardErrorKind.WrongPin, 2),
                     (0x63C0, CardErrorKind.PinBlocked, 0), (0x6983, CardErrorKind.PinBlocked, 0), (0x6982, CardErrorKind.UnexpectedStatus, null)])
        {
            var reader = new Reader(_certificate, _key) { Accepted = [Selections[1], Selections[2], Selections[3]], LaterStatus = status };
            var failure = Assert.Throws<CardException>(() => CardSignature(reader, new byte[48]));
            Assert.True(failure.Kind == kind && failure.RemainingAttempts == remaining, $"{status:X4}: {failure.Kind}, {failure.RemainingAttempts}");
            Assert.Equal(2, reader.Attempts);
            // The first form was refused, the second chosen; after the PIN's refusal no other form is tried.
            Assert.Equal(2, reader.Count(0x22));
            Assert.Equal(0, reader.Count(0x2A) + reader.Count(0x88) + reader.Signatures);
            Assert.StartsWith("00200005", reader.Sent[^1]);
            Assert.Equal(1, reader.Unpowered);
            Assert.Equal(0, reader.Exclusive);
        }
    }

    [Fact]
    public void Foreign_signature_or_a_lost_connection_stops_without_another_form()
    {
        // Ninety-six bytes that are not this certificate's signature are not a reason to try another form.
        var reader = new Reader(_certificate, _key) { Accepted = [.. Selections], Answer = _ => Enumerable.Repeat((byte)7, 96).ToArray() };
        var failure = Assert.Throws<CardException>(() => CardSignature(reader, new byte[48]));
        Assert.Equal(CardErrorKind.UnexpectedResponse, failure.Kind);
        Assert.Equal(1, reader.Count(0x22));
        Assert.Equal(1, reader.Attempts);
        Assert.Equal(1, reader.Unpowered);
        // The signature of another card's key is no better.
        using var other = ECDsa.Create(ECCurve.NamedCurves.nistP384);
        reader = new Reader(_certificate, _key) { Accepted = [.. Selections], Answer = digest => other.SignHash(digest, DSASignatureFormat.IeeeP1363FixedFieldConcatenation) };
        Assert.Equal(CardErrorKind.UnexpectedResponse, Assert.Throws<CardException>(() => CardSignature(reader, new byte[48])).Kind);
        Assert.Equal(1, reader.Count(0x22));
        // Through the whole path no file is written for it.
        _reader.Answer = _ => Enumerable.Repeat((byte)7, 96).ToArray();
        Assert.Equal(CardErrorKind.UnexpectedResponse, Assert.Throws<CardException>(() => Sign(Approve)).Kind);
        Assert.Single(Directory.GetFiles(_folder));

        // A lost connection while the card signs ends the operation too.
        reader = new Reader(_certificate, _key) { Accepted = [.. Selections], Answer = _ => throw new CardException(CardErrorKind.CardNotResponding, "The card left the reader") };
        Assert.Equal(CardErrorKind.CardNotResponding, Assert.Throws<CardException>(() => CardSignature(reader, new byte[48])).Kind);
        Assert.Equal(1, reader.Count(0x22));
        Assert.Equal(1, reader.Attempts);
        Assert.Equal(1, reader.Unpowered);
        Assert.Equal(0, reader.Exclusive);
    }

    // MARK: - Other files

    [Fact]
    public void Other_files_are_signed_as_plain_XAdES_with_the_key_of_the_card()
    {
        var steps = new List<SigningStep>();
        _service.Progress += (_, step) => steps.Add(step);
        foreach (var packaging in (XadesPackaging[])[XadesPackaging.Detached, XadesPackaging.Enveloping])
        {
            var input = Write($"notes-{packaging}.txt", "notes for the meeting"u8.ToArray());
            var output = _service.SignDocument(new(input, SignatureFormat.XadesBes), packaging, Approve, _reader.ReaderName, Sha1, Sha256, null);
            Assert.Equal("XAdES-BES", output.Format);
            var xml = File.ReadAllText(Assert.Single(output.OutputFiles));
            Assert.Contains("http://www.w3.org/2001/04/xmldsig-more#ecdsa-sha384", xml);
            Assert.Contains("http://www.w3.org/2001/04/xmldsig-more#sha384", xml);
            Assert.DoesNotContain("rsa-sha", xml);
            Assert.DoesNotContain("SignatureTimeStamp", xml);
            IReadOnlyList<string> documents = packaging == XadesPackaging.Detached ? [input] : [];
            var report = Assert.Single(_service.Verify(output.OutputFiles[0], documents));
            Assert.True(report.ContentIntact, report.Notes);
            Assert.True(report.SignatureValid, report.Notes);
            Assert.False(report.ChainTrusted);
            Assert.Null(report.TimestampTime);
            if (packaging == XadesPackaging.Detached)
            {
                File.WriteAllText(input, "notes for another meeting");
                Assert.False(Assert.Single(_service.Verify(output.OutputFiles[0], documents)).ContentIntact);
            }
            else
            {
                var value = xml.IndexOf("<ds:SignatureValue", StringComparison.Ordinal);
                var start = xml.IndexOf('>', value) + 1;
                var changed = xml[..start] + (xml[start] == 'A' ? 'B' : 'A') + xml[(start + 1)..];
                var tampered = Write("tampered.xml", Encoding.UTF8.GetBytes(changed));
                Assert.False(Assert.Single(_service.Verify(tampered, documents)).SignatureValid);
            }
        }
        Assert.Equal(2, _reader.Attempts);
        Assert.Equal(2, _reader.Signatures);
        // No service is asked anything and the progress has neither of their steps.
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
        Assert.DoesNotContain(SigningStep.Timestamping, steps);
        Assert.DoesNotContain(SigningStep.Revocation, steps);
    }

    /// <summary>
    /// The forms with a timestamp belong to the Moldovan services: refused before the card's certificate is
    /// compared, before consent and before a PIN, and no service is asked.
    /// </summary>
    [Fact]
    public void XAdES_with_time_or_validation_data_is_refused_before_a_PIN()
    {
        var input = Write("notes.txt", "notes"u8.ToArray());
        var consents = 0;
        ConsentResult Count(ConsentRequest _) { consents++; return ConsentResult.WithPin(SyntheticPin); }
        SignatureFormat[] formats = [SignatureFormat.XadesT, SignatureFormat.XadesC];
        foreach (var format in formats)
        {
            var failure = Assert.Throws<CardException>(() => _service.SignDocument(new(input, format),
                XadesPackaging.Detached, Count, _reader.ReaderName, Sha1, Sha256, null));
            Assert.True(failure.Kind == CardErrorKind.Format, $"{format}: {failure.Kind}");
            Assert.Contains("not available for a Romanian identity card", failure.Message);
            // Also for a caller that names another card: the refusal comes first.
            Assert.Equal(CardErrorKind.Format, Assert.Throws<CardException>(() => _service.SignDocument(new(input, format),
                XadesPackaging.Enveloping, Count, _reader.ReaderName, Convert.ToHexString(SHA1.HashData(_authority.Certificate)), null, null)).Kind);
        }
        Assert.Equal(0, consents + _reader.Attempts + _reader.Signatures);
        Assert.All(_reader.Commands, command => Assert.Contains(command[1], new byte[] { 0xA4, 0xB0 }));
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
        Assert.Equal([Path.GetFileName(_input), "notes.txt"], Directory.GetFiles(_folder).Select(Path.GetFileName).Order());
        // In a batch that was not adjusted for the card, such documents are the ones that fail; the others are signed.
        var other = Write("more.txt", "more notes"u8.ToArray());
        var failed = new List<string>();
        var result = new DocumentBatchSigner(_service).Sign([new(input, formats[0]), new(_input, SignatureFormat.PadesT), new(other, formats[1])],
            _reader.ReaderName, Sha1, XadesPackaging.Detached, Approve, failed: (job, _) => failed.Add(job.Path));
        Assert.Null(result.Error);
        Assert.Equal([input, other], failed);
        Assert.Equal("PAdES-B-B", Assert.Single(result.Completed).Format);
        Assert.Equal(1, _reader.Attempts);
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);
    }

    /// <summary>What the apps offer for a Romanian card, and what a choice it cannot make becomes before signing.</summary>
    [Fact]
    public void Formats_offered_for_a_Romanian_card_need_no_timestamp()
    {
        Assert.Equal([SignatureFormat.PadesT, SignatureFormat.XadesBes], SignatureFormats.Allowed("contract.pdf", romanian: true));
        Assert.Equal([SignatureFormat.XadesBes], SignatureFormats.Allowed("notes.txt", romanian: true));
        Assert.Equal(SignatureFormat.PadesT, SignatureFormats.Default("contract.pdf", romanian: true));
        Assert.Equal(SignatureFormat.XadesBes, SignatureFormats.Default("notes.txt", romanian: true));
        Assert.Equal(SignatureFormat.XadesBes, SignatureFormats.ForCard(SignatureFormat.XadesT, romanian: true));
        Assert.Equal(SignatureFormat.XadesBes, SignatureFormats.ForCard(SignatureFormat.XadesC, romanian: true));
        Assert.Equal(SignatureFormat.XadesBes, SignatureFormats.ForCard(SignatureFormat.XadesBes, romanian: true));
        Assert.Equal(SignatureFormat.PadesT, SignatureFormats.ForCard(SignatureFormat.PadesT, romanian: true));
        // Named for what it is: nobody is told of a timestamp that is not there.
        Assert.Equal("PAdES-B-B", SignatureFormats.Label(SignatureFormat.PadesT, romanian: true));
        Assert.Equal("XAdES-BES", SignatureFormats.Label(SignatureFormat.XadesBes, romanian: true));

        // A Moldovan card is offered and given what it always was.
        Assert.Equal(SignatureFormats.Allowed("contract.pdf"), SignatureFormats.Allowed("contract.pdf", romanian: false));
        Assert.Equal(SignatureFormats.Allowed("notes.txt"), SignatureFormats.Allowed("notes.txt", romanian: false));
        Assert.Contains(SignatureFormat.XadesC, SignatureFormats.Allowed("notes.txt"));
        Assert.Equal(SignatureFormat.XadesT, SignatureFormats.Default("notes.txt", romanian: false));
        foreach (var format in Enum.GetValues<SignatureFormat>())
        {
            Assert.Equal(format, SignatureFormats.ForCard(format, romanian: false));
            Assert.Equal(SignatureFormats.Label(format), SignatureFormats.Label(format, romanian: false));
        }
        Assert.Equal("PAdES-T", SignatureFormats.Label(SignatureFormat.PadesT, romanian: false));
    }

    [Fact]
    public void Digest_from_elsewhere_and_Moldovan_card_operations_end_before_a_PIN()
    {
        var consents = 0;
        ConsentResult Count(ConsentRequest _) { consents++; return ConsentResult.WithPin(SyntheticPin); }
        CardErrorKind Kind(Action call) => Assert.Throws<CardException>(call).Kind;
        Assert.Equal(CardErrorKind.CardChanged, Kind(() => _service.SignDigestInfo(new byte[51], Count, reader: _reader.ReaderName)));
        Assert.Equal(CardErrorKind.CardChanged, Kind(() => _service.SignCmsForHash(new byte[32], Count, reader: _reader.ReaderName)));
        Assert.Equal(CardErrorKind.CardChanged, Kind(() => _service.PinStatus(_reader.ReaderName)));
        Assert.Equal(CardErrorKind.CardChanged, Kind(() => _service.ChangePin("11111111", "22222222", _reader.ReaderName)));
        Assert.Equal(CardErrorKind.CardChanged, Kind(() => _service.EncryptionIdentities(_reader.ReaderName)));
        Assert.Equal(0, consents + _reader.Attempts + _reader.Signatures);
        Assert.All(_reader.Commands, command => Assert.Contains(command[1], new byte[] { 0xA4, 0xB0 }));
    }

    [Fact]
    public async Task Windows_negotiates_CEI_and_signs_an_MCP_PDF_over_the_encrypted_link()
    {
        var identity = new PhoneSignerIdentityKey();
        var (computer, phone) = MemoryLink.Pair();
        var testPhone = new TestPhone();
        var served = new TestPhoneSession(phone, testPhone, [identity.PublicKey], _certificate);
        var peer = new PhoneSignerPeer(testPhone.Identity.PublicPoint, testPhone.Name, DateTimeOffset.UtcNow);
        var session = await PhoneSignerComputerSession.OpenAsync(computer, identity, peer, "Test PC", TestTimeouts.Patient);
        try
        {
            Assert.Equal(1, served.CeiSigning);
            Assert.Equal(_certificate, session.Certificate);
            var hash = Convert.ToHexStringLower(SHA256.HashData(_certificate));
            var info = PhoneSignerDigestPolicy.CeiRequest(new byte[48]);
            Assert.False(new PhoneSignerSignRequest("b", 0, ["a.pdf"], hash, info, origin: "https://example.org").IsWellFormed);
            Assert.False(PhoneSignerDigestPolicy.IsCeiRequest(info[..^1]));
            served.OnMessage = async (message, remote) =>
            {
                var request = Assert.IsType<PhoneSignerMessage.Sign>(message).Request;
                Assert.Null(request.Origin);
                Assert.Equal(hash, request.CertificateSha256);
                Assert.True(PhoneSignerDigestPolicy.IsCeiRequest(request.DigestInfo));
                var signature = _key.SignHash(request.DigestInfo[19..], DSASignatureFormat.Rfc3279DerSequence);
                await remote.SendAsync(new PhoneSignerMessage.Signature(request.Id, signature, _certificate));
            };
            var job = new PhoneAgentRequest(_service, session, _certificate);
            var pdf = await Task.Run(() => job.SignPdf(MinimalPdf(), "a.pdf", _ => { }, () => { }));
            Assert.NotEmpty(pdf);
            Assert.Equal(0, _pki.TimestampRequests);
        }
        finally { session.Close(); }
    }

    [Fact]
    public void Paired_CEI_verifies_PDF_and_plain_XML_without_a_timestamp()
    {
        var asked = 0;
        byte[] Phone(byte[] info)
        {
            asked++;
            Assert.True(PhoneSignerDigestPolicy.IsCeiRequest(info));
            Assert.Equal("3041300D060960864801650304020205000430", Convert.ToHexString(info[..19]));
            return _key.SignHash(info[19..], DSASignatureFormat.Rfc3279DerSequence);
        }
        Assert.Throws<CardException>(() => _service.SignPdfRemote(MinimalPdf(), _certificate, _ => new byte[96]));
        Assert.Throws<CardException>(() => _service.SignXadesRemote([_input], XadesFormat.Bes, XadesPackaging.Detached, _certificate, Phone));
        Assert.Throws<ArgumentException>(() => _service.SignRemote(_input, SignatureFormat.XadesT, XadesPackaging.Detached, _certificate, Phone));
        Assert.Equal(0, asked);
        Assert.NotEmpty(_service.SignPdfRemote(MinimalPdf(), _certificate, Phone));
        var result = _service.SignRemote(_input, SignatureFormat.PadesT, XadesPackaging.Detached, _certificate, Phone);
        Assert.Single(result.OutputFiles);
        var xml = _service.SignRemote(_input, SignatureFormat.XadesBes, XadesPackaging.Enveloping, _certificate, Phone);
        Assert.Contains("ecdsa-sha384", File.ReadAllText(Assert.Single(xml.OutputFiles)));
        Assert.Equal(3, asked);
        Assert.Equal(0, _pki.TimestampRequests);
    }

    [Fact]
    public void Mixed_signatures_of_a_Moldovan_and_a_Romanian_card_validate_independently()
    {
        var first = new PadesSigner(_pki.Trust).Sign(MinimalPdf(), _authority.Certificate, _authority.Sign);
        var both = _service.SignPdfBytes(first, Approve, reader: _reader.ReaderName);
        var reports = Validator.ValidatePdf(both);
        Assert.Equal(2, reports.Count);
        Assert.All(reports, report => Assert.True(report.ContentIntact && report.SignatureValid, report.Notes));
        // The Moldovan signature keeps its timestamp; the Romanian one has none, and asked for none.
        Assert.Equal(["PAdES-B-T", "PAdES-B-B"], reports.Select(report => report.Level));
        Assert.Equal([true, false], reports.Select(report => report.TimestampTime is not null));
        Assert.Equal(1, _pki.TimestampRequests);
        // And the other way round: the Moldovan signature over a document a Romanian card signed.
        var romanian = _service.SignPdfBytes(MinimalPdf(), Approve, reader: _reader.ReaderName);
        Assert.Equal(1, _pki.TimestampRequests);
        var counter = new PadesSigner(_pki.Trust).Sign(romanian, _authority.Certificate, _authority.Sign);
        Assert.All(Validator.ValidatePdf(counter), report => Assert.True(report.ContentIntact && report.SignatureValid, report.Notes));
        Assert.Equal([false, true], Validator.ValidatePdf(counter).Select(report => report.TimestampTime is not null));
        Assert.Equal(2, _pki.TimestampRequests);
    }

    // MARK: - Trust

    [Fact]
    public void Only_the_two_bundled_authorities_make_a_signer_trusted()
    {
        Assert.True(RomanianTrust.Verifies(RomanianTrust.Root, RomanianTrust.Root));
        Assert.True(RomanianTrust.Verifies(RomanianTrust.Subordinate, RomanianTrust.Root));
        Assert.False(RomanianTrust.Verifies(RomanianTrust.Root, RomanianTrust.Subordinate));
        Assert.False(RomanianTrust.IsTrusted(_certificate));
        Assert.Empty(RomanianTrust.IssuersOf(_certificate));
        Assert.False(RomanianTrust.IsTrusted(_authority.Certificate));
        Assert.False(RomanianTrust.IsTrusted(ChainCertificates.MdqSign));
        Assert.False(RomanianTrust.IsTrusted([.. _certificate, 0]));

        // An authority of the same name with another key issues nothing that counts.
        using var real = X509CertificateLoader.LoadCertificate(RomanianTrust.Subordinate);
        using var key = ECDsa.Create(ECCurve.NamedCurves.nistP384);
        var authority = new CertificateRequest(real.SubjectName, key, HashAlgorithmName.SHA384);
        authority.CertificateExtensions.Add(new X509BasicConstraintsExtension(true, false, 0, true));
        using var impostor = authority.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(2));
        var leaf = new CertificateRequest("CN=Holder", _key, HashAlgorithmName.SHA384);
        using var issued = leaf.Create(impostor, DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1), [1, 2, 3, 4]);
        Assert.Equal(real.SubjectName.RawData, issued.IssuerName.RawData);
        Assert.False(RomanianTrust.IsTrusted(issued.RawData));
        Assert.Empty(RomanianTrust.IssuersOf(issued.RawData));

        // The Moldovan authorities are never written beside a Romanian signer.
        var signed = _service.SignPdfBytes(MinimalPdf(), Approve, reader: _reader.ReaderName);
        Assert.Equal(-1, signed.AsSpan().IndexOf(ChainCertificates.MdqSign.AsSpan(0, 64)));
        var hex = Convert.ToHexString(ChainCertificates.MdqSign.AsSpan(0, 64)).ToLowerInvariant();
        Assert.DoesNotContain(hex, Encoding.Latin1.GetString(signed), StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void Card_signature_with_leading_zeros_is_written_and_read_back()
    {
        var raw = new byte[96];
        raw[47] = 1; raw[49] = 0x80; raw[95] = 0x7F;
        var der = RomanianCEICard.DerSignature(raw);
        Assert.Equal(raw, RomanianCEICard.RawSignature(der));
        RandomNumberGenerator.Fill(raw);
        raw[0] = 0; raw[48] = 0xFF;
        Assert.Equal(raw, RomanianCEICard.RawSignature(RomanianCEICard.DerSignature(raw)));
        var signature = _key.SignHash(SHA384.HashData("x"u8), DSASignatureFormat.IeeeP1363FixedFieldConcatenation);
        Assert.True(_key.VerifyHash(SHA384.HashData("x"u8), RomanianCEICard.DerSignature(signature), DSASignatureFormat.Rfc3279DerSequence));
        Assert.Throws<CardException>(() => RomanianCEICard.DerSignature(new byte[95]));
        Assert.Throws<CardException>(() => RomanianCEICard.RawSignature([0x30, 0]));
    }

    // MARK: - The stamp

    [Fact]
    public void Stamp_of_a_Romanian_card_has_no_Moldovan_symbols()
    {
        var date = DateTimeOffset.FromUnixTimeSeconds(1_800_000_000);
        long next = 10;
        var romanian = StampPdf.Artwork(new PdfStampPlacement(Language: PdfStampLanguage.Ro) { IsRomanian = true },
            PdfSignatureReason.Standard.ForCard(true).Text(PdfStampLanguage.Ro), "ALICE", date, () => next++);
        Assert.StartsWith("q 0.08 0.21 0.44 rg 0 0 3 96 re f 0 g\n", romanian.Content);
        Assert.DoesNotContain("/E Do", romanian.Content);
        var moldovan = StampPdf.Artwork(new PdfStampPlacement(Language: PdfStampLanguage.Ro),
            PdfSignatureReason.Standard.Text(PdfStampLanguage.Ro), "ALICE", date, () => next++);
        Assert.DoesNotContain("0.08 0.21 0.44", moldovan.Content);
        // The coat of arms is never drawn for a Romanian card, whatever the placement names.
        Assert.Equal(PdfStampEmblemKind.None, new PdfStampPlacement { IsRomanian = true }.EffectiveEmblem.Kind);
        Assert.Equal(PdfStampEmblemKind.None, new PdfStampPlacement(Emblem: PdfStampEmblem.CoatOfArms) { IsRomanian = true }.EffectiveEmblem.Kind);
        Assert.Equal(PdfStampEmblemKind.CoatOfArms, new PdfStampPlacement().EffectiveEmblem.Kind);
        Assert.Equal("Semnătură electronică", PdfSignatureReason.Standard.ForCard(true).Text(PdfStampLanguage.Ro));
        Assert.Equal("Electronic signature", PdfSignatureReason.Standard.ForCard(true).Text(PdfStampLanguage.En));
        Assert.Equal("MoldSign Signature", PdfSignatureReason.Standard.ForCard(false).Text(PdfStampLanguage.Ro));
        Assert.Equal(PdfSignatureReason.Approved.Text(PdfStampLanguage.Ro), PdfSignatureReason.Approved.ForCard(true).Text(PdfStampLanguage.Ro));
        Assert.Equal(PdfSignatureReason.Standard.StoredValue, PdfSignatureReason.Standard.ForCard(true).StoredValue);

        // A stamp prepared without knowing the card is drawn for the card that signs.
        var output = Sign(Approve, stamp: new PdfStampPlacement(Language: PdfStampLanguage.Ro));
        var bytes = File.ReadAllBytes(Assert.Single(output.OutputFiles));
        Assert.True(Assert.Single(Validator.ValidatePdf(bytes)).SignatureValid);
        var drawn = TestPdf.HexStreams(Encoding.Latin1.GetString(bytes));
        Assert.Contains(drawn, stream => stream.Contains("0.08 0.21 0.44 rg", StringComparison.Ordinal));
        Assert.DoesNotContain(drawn, stream => stream.Contains("/E Do", StringComparison.Ordinal));
    }

    // MARK: - Photo and handwritten signature

    [Fact]
    public void Protected_chip_read_rejects_invalid_MAC_and_changed_certificate()
    {
        var peer = new CeiTravelPeer();
        _service.IdentityConnect = _ => peer;
        var images = _service.ReadRomanianImages(peer.ReaderName, peer.Certificate, SyntheticCan, default);
        Assert.NotNull(images.Handwriting);
        Assert.Equal("ROU", images.Document!.IssuingState);
        Assert.True(images.Signer.IsRomanianCEI);
        var details = RomanianCEIImages.Restore(images.Signer, images.Save(false), null);
        Assert.Null(details.Handwriting);
        Assert.Equal(images.Document.Portrait.ToArray(), details.Document!.Portrait.ToArray());
        var custom = RomanianCEIImages.Restore(images.Signer, null, images.Save(true));
        Assert.Null(custom.Document);
        Assert.Equal(images.Handwriting, custom.Handwriting);
        Assert.Throws<IdentityDocumentException>(() => RomanianCEIImages.Restore(images.Signer with { Der = _certificate }, null, images.Save(true)));
        Assert.Throws<IdentityDocumentException>(() => _service.ReadRomanianImages(peer.ReaderName, _certificate, SyntheticCan, default));
        var invalid = new CeiTravelPeer { BadMac = true };
        _service.IdentityConnect = _ => invalid;
        Assert.Throws<IdentityDocumentException>(() => _service.ReadRomanianImages(invalid.ReaderName, invalid.Certificate, SyntheticCan, default));
        Assert.Equal(0, peer.VerifyCount + invalid.VerifyCount);
    }

    // MARK: - The read through a reader is an attempt, and the card decides

    /// <summary>
    /// The whole way of the handwritten signature on a computer: read through a reader with the number printed on the
    /// card, kept as that card's own stamp picture, placed on a PDF, and signed by the same card. The read sends no
    /// PIN; the signature sends the signing PIN once.
    /// </summary>
    [Fact]
    public void Read_through_a_reader_gives_a_signature_that_is_saved_placed_and_signed_with_no_PIN_for_the_read()
    {
        var chip = new CeiTravelPeer();
        _service.IdentityConnect = _ => chip;
        var images = _service.ReadRomanianImages(chip.ReaderName, chip.Certificate, SyntheticCan, default);
        Assert.Equal("ROU", images.Document!.IssuingState);
        Assert.NotNull(images.Handwriting);
        Assert.Equal(chip.Certificate, images.Signer.Der);
        Assert.Equal(0, chip.VerifyCount);

        // Kept beside the card's certificate, sealed, and opened again for that card only.
        var store = Directory.CreateDirectory(Path.Combine(_folder, "cards")).FullName;
        var cards = new MoldSign.Desktop.SavedCards(store, new TokenPinIdentityTests.Vault(),
            bytes => [0xEE, .. bytes.Select(value => (byte)(value ^ 0x5A))], bytes => [.. bytes.Skip(1).Select(value => (byte)(value ^ 0x5A))]);
        Assert.True(cards.SaveInk(chip.Certificate, images.Save(true)));
        Assert.True(File.Exists(Path.Combine(store, images.Signer.Sha1 + ".cei-ink")));
        Assert.False(cards.HasDetails(images.Signer.Sha1));
        var kept = RomanianCEIImages.Restore(images.Signer, null, cards.LoadInk(images.Signer.Sha1));
        Assert.Equal(images.Handwriting, kept.Handwriting);
        Assert.Null(kept.Document);

        // The card that signs is the card that was read: the fixture's certificate has the public test key 1.
        using var fixture = X509CertificateLoader.LoadCertificate(chip.Certificate);
        using var published = fixture.GetECDsaPublicKey()!;
        using var key = ECDsa.Create(new ECParameters
        {
            Curve = ECCurve.NamedCurves.nistP384, D = [.. new byte[47], 1], Q = published.ExportParameters(false).Q,
        });
        var card = new Reader(chip.Certificate, key);
        var service = new SigningService(() => card, _pki.Trust);
        // The app turns the picture into a stamp's raster; two pixels stand for it here.
        var png = PdfStampEmblem.EncodeRaster(2, 1, [255, 255, 255, 255, 0, 0, 0, 255])!;
        var placement = kept.Placement(PdfStampEmblem.Raster(png));
        Assert.True(placement.IsHandwritten);
        var output = service.SignDocument(new(_input, SignatureFormat.PadesT, placement), XadesPackaging.Detached, Approve, card.ReaderName,
            images.Signer.Sha1, Convert.ToHexString(SHA256.HashData(chip.Certificate)), null);
        var signed = File.ReadAllBytes(Assert.Single(output.OutputFiles));
        Assert.Contains("/SMask", Encoding.Latin1.GetString(signed));
        var report = Assert.Single(Validator.ValidatePdf(signed));
        Assert.True(report.SignatureValid);
        Assert.Null(report.TimestampTime);
        Assert.Equal(1, card.Attempts);
        Assert.Equal(0, chip.VerifyCount);
        Assert.Equal(0, _pki.TimestampRequests);

        // A card that holds none gives the photo and no signature: nothing to keep.
        Assert.Throws<IdentityDocumentException>(() => new RomanianCEIImages(images.Document, null, images.Signer).Save(true));
    }

    /// <summary>The image read of a chip through a reader, with what it ended as and what the chip was sent.</summary>
    private (Exception? Failure, CeiTravelPeer Chip) ReadImages(CeiTravelPeer chip, string can = SyntheticCan)
    {
        _service.IdentityConnect = _ => chip;
        var failure = Record.Exception(() => _service.ReadRomanianImages(chip.ReaderName, chip.Certificate, can, default));
        // Whatever the card said, the read never sends a PIN.
        Assert.Equal(0, chip.VerifyCount);
        return (failure, chip);
    }

    private static void AssertContactlessOnly(Exception? failure, ushort status)
    {
        var refusal = Assert.IsType<CardException>(failure);
        Assert.Equal(CardErrorKind.ContactlessOnly, refusal.Kind);
        Assert.Equal((ushort?)status, refusal.StatusWord);
    }

    [Fact]
    public void Card_that_refuses_the_card_access_file_through_a_reader_says_so_and_is_sent_no_PIN()
    {
        // Each of the three commands before the number is used: SELECT of the MF, SELECT and READ BINARY of EF.CardAccess.
        foreach (var (refused, status, sent) in new (string Command, ushort Status, int Sent)[]
                 {
                     ("00A4000C023F00", 0x6A82, 1), ("00A4020C02011C", 0x6A82, 2), ("00B0000004", 0x6982, 3), ("00A4020C02011C", 0x6D00, 2),
                 })
        {
            var (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Convert.ToHexString(apdu) == refused ? status : null });
            AssertContactlessOnly(failure, status);
            // One attempt: nothing is asked after the refusal, and nothing twice.
            Assert.Equal(sent, chip.Commands);
        }
    }

    [Fact]
    public void Card_that_refuses_the_travel_application_through_a_reader_says_so_and_is_sent_no_PIN()
    {
        // The channel was agreed with the right number, and the card will not open the application inside it: it
        // says so under the MAC, or with the status word alone.
        var open = ReadImages(new CeiTravelPeer()).Chip.Commands;
        foreach (var bare in new[] { false, true })
        {
            var (failure, chip) = ReadImages(new CeiTravelPeer { TravelStatus = 0x6A82, BareTravelStatus = bare });
            AssertContactlessOnly(failure, 0x6A82);
            // SELECT MF, SELECT and two reads of EF.CardAccess, MSE:SET AT, four steps, and the one SELECT that was refused.
            Assert.Equal(10, chip.Commands);
            Assert.True(chip.Commands < open);
        }

        // A card that says an answer waits is asked for it; when none does, that refusal is the card's word.
        AssertContactlessOnly(ReadImages(new CeiTravelPeer { TravelStatus = 0x6105, BareTravelStatus = true }).Failure, 0x6F00);

        // Success in two bytes is not what the protocol says, and an answer that does not verify is not the card's
        // word at all: both stay the failure they were.
        Assert.IsType<IdentityDocumentException>(ReadImages(new CeiTravelPeer { TravelStatus = 0x9000, BareTravelStatus = true }).Failure);
        Assert.IsType<IdentityDocumentException>(ReadImages(new CeiTravelPeer { TravelStatus = 0x6A82, BadMac = true }).Failure);
        Assert.IsType<IdentityDocumentException>(ReadImages(new CeiTravelPeer { TravelStatus = 0x6A82, OuterStatus = 0x6A86 }).Failure);
    }

    [Fact]
    public void Card_that_refuses_to_agree_the_channel_through_a_reader_says_so_unless_it_refuses_the_number()
    {
        static bool Setup(byte[] apdu) => Convert.ToHexString(apdu.AsSpan(0, 4)) == "0022C1A4";
        static bool Step(byte[] apdu) => apdu[1] == 0x86;

        var (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Setup(apdu) ? 0x6A80 : null });
        AssertContactlessOnly(failure, 0x6A80);
        Assert.Equal(5, chip.Commands);
        (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Step(apdu) ? 0x6985 : null });
        AssertContactlessOnly(failure, 0x6985);
        Assert.Equal(6, chip.Commands);
        var steps = 0;
        (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Step(apdu) && ++steps == 3 ? 0x6982 : null });
        AssertContactlessOnly(failure, 0x6982);
        Assert.Equal(8, chip.Commands);

        // 63xx is the card's word about the number: it stays the failure it was, and the card is not asked again.
        foreach (var status in new ushort[] { 0x6300, 0x63C1, 0x63C0 })
        {
            (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Setup(apdu) ? status : null });
            Assert.IsType<IdentityDocumentException>(failure);
            Assert.Equal(5, chip.Commands);
            (failure, chip) = ReadImages(new CeiTravelPeer { Refuses = apdu => Step(apdu) ? status : null });
            Assert.IsType<IdentityDocumentException>(failure);
            Assert.Equal(6, chip.Commands);
        }
    }

    [Fact]
    public void Wrong_number_through_a_reader_stays_a_wrong_number()
    {
        // Six digits that are not this card's: the card answers 6300 to the last step, as it does over NFC.
        var (failure, chip) = ReadImages(new CeiTravelPeer(), "543210");
        Assert.IsType<IdentityDocumentException>(failure);
        // SELECT MF, SELECT and two reads of EF.CardAccess, MSE:SET AT and the four steps: once, and no more.
        Assert.Equal(9, chip.Commands);

        // A card whose own proof is not the one the number gives is not believed either.
        (failure, chip) = ReadImages(new CeiTravelPeer { WrongProof = true });
        Assert.IsType<IdentityDocumentException>(failure);
        Assert.Equal(9, chip.Commands);

        // A lost connection stays a lost connection.
        (failure, _) = ReadImages(new CeiTravelPeer { Refuses = _ => throw new CardException(CardErrorKind.CardNotResponding, "gone") });
        Assert.Equal(CardErrorKind.CardNotResponding, Assert.IsType<CardException>(failure).Kind);

        // The same card, the right number: read.
        Assert.Null(ReadImages(new CeiTravelPeer()).Failure);
    }

    [Fact]
    public void Answer_that_waits_in_the_card_is_asked_for_and_is_not_a_refusal()
    {
        // A reader that speaks T=0 gives 61xx first: GET RESPONSE brings the answer.
        var direct = ReadImages(new CeiTravelPeer()).Chip.Commands;
        var (failure, chip) = ReadImages(new CeiTravelPeer { AnswersWait = true });
        Assert.Null(failure);
        Assert.True(chip.Commands > direct);
    }

    /// <summary>
    /// What the card says about a command travels under the MAC. Outside the protected answer a card says success or
    /// repeats it; any other status there is not believed, and the answer is refused.
    /// </summary>
    [Theory]
    [InlineData(0x9000, null, true)]
    [InlineData(0x6982, null, true)]
    [InlineData(0x6982, 0x6982, true)]
    [InlineData(0x9000, 0x6982, false)]
    [InlineData(0x6A82, 0x6982, false)]
    [InlineData(0x6982, 0x6100, false)]
    public void Status_outside_the_protected_answer_is_success_or_repeats_the_one_under_the_MAC(int inside, int? outside, bool believed)
    {
        var peer = new CeiTravelPeer();
        using var channel = CeiPace.Open(peer, SyntheticCan, default);
        Assert.Equal(0x9000, channel.Send(0xA4, 0x0400, Convert.FromHexString("A0000002471001")).Status);
        peer.ProtectedStatus = (ushort)inside;
        peer.OuterStatus = (ushort?)outside;
        if (believed) Assert.Equal(inside, channel.Send(0xA4, 0x020C, [0x01, 0x1E]).Status);
        else Assert.Throws<IdentityDocumentException>(() => channel.Send(0xA4, 0x020C, [0x01, 0x1E]));
        Assert.Equal(0, peer.VerifyCount);
    }

    [Fact]
    public void Paired_images_require_valid_signed_files_and_the_selected_certificate()
    {
        using var vectors = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec/vectors/cei-images.json")));
        byte[] Bytes(string key) => Convert.FromHexString(vectors.RootElement.GetProperty(key).GetString()!);
        var card = CertificateSummary.FromDer(Bytes("certificate"));
        using var stream = new MemoryStream();
        stream.Write("CEI1"u8);
        stream.Write(SHA256.HashData(card.Der));
        foreach (var name in new[] { "sod", "dg1", "dg2", "dg7" })
        {
            var file = Bytes(name);
            stream.Write(BitConverter.GetBytes(System.Net.IPAddress.HostToNetworkOrder(file.Length)));
            stream.Write(file);
        }
        var bytes = stream.ToArray();
        var images = RomanianCEIImages.FromPhone(bytes, card);
        Assert.Equal(Bytes("jpeg"), images.Document!.Portrait.ToArray());
        Assert.Equal(Bytes("jpeg"), images.Handwriting);
        Assert.Throws<IdentityDocumentException>(() => RomanianCEIImages.FromPhone(bytes, CertificateSummary.FromDer(_certificate)));
        Assert.Throws<IdentityDocumentException>(() => RomanianCEIImages.FromPhone([.. bytes, 0], card));
        foreach (var index in new[] { 4, 36, bytes.Length - 1 })
        {
            var bad = bytes.ToArray();
            bad[index] ^= 1;
            Assert.Throws<IdentityDocumentException>(() => RomanianCEIImages.FromPhone(bad, card));
        }
    }

    [Fact]
    public void Chip_images_are_verified_and_bound_before_signing()
    {
        using var vectors = System.Text.Json.JsonDocument.Parse(File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec/vectors/cei-images.json")));
        byte[] Bytes(string key) => Convert.FromHexString(vectors.RootElement.GetProperty(key).GetString()!);
        var dg7 = Bytes("dg7");
        IdentityDocumentIntegrity.Verify(Bytes("sod"), Bytes("dg1"), Bytes("dg2"), null, dg7, romanian: true);
        Assert.Equal(Bytes("jpeg"), IdentityDocument.ReadHandwriting(dg7));
        var document = new IdentityDocument(Bytes("dg1"), Bytes("dg2"), null);
        Assert.Equal("ROU", document.IssuingState);
        var images = new RomanianCEIImages(document, Bytes("jpeg"), _service.Certificate(_reader.ReaderName));
        var png = PdfStampEmblem.EncodeRaster(2, 1, [255, 255, 255, 255, 0, 0, 0, 255])!;
        var placement = images.Placement(PdfStampEmblem.Raster(png));
        Assert.True(placement.IsHandwritten);
        Assert.Contains("/SMask", Encoding.Latin1.GetString(placement.Preview("Alice")));
        Assert.Null(placement.ReusedFor(File.ReadAllBytes(_input)));
        var output = Sign(Approve, stamp: placement);
        var bytes = File.ReadAllBytes(Assert.Single(output.OutputFiles));
        Assert.Contains("/SMask", Encoding.Latin1.GetString(bytes));
        var report = Assert.Single(Validator.ValidatePdf(bytes));
        Assert.True(report.SignatureValid);
        Assert.Null(report.TimestampTime);
        Assert.Equal(1, _reader.Attempts);

        // Another card never draws it: the request ends before consent and a PIN.
        _reader.Certificate = Certificate("Other");
        var consents = 0;
        var failure = Assert.Throws<CardException>(() => Sign(_ => { consents++; return ConsentResult.WithPin(SyntheticPin); }, stamp: placement));
        Assert.Equal(CardErrorKind.Format, failure.Kind);
        Assert.Equal(0, consents);
        Assert.Equal(1, _reader.Attempts);
        Assert.Equal(0, _pki.TimestampRequests);
        // Nor does a Moldovan card.
        Assert.Throws<CardException>(() => new PadesSigner(_pki.Trust).Sign(MinimalPdf(), _authority.Certificate, _authority.Sign, placement));

        dg7[^3] ^= 1;
        Assert.Throws<IdentityDocumentException>(() => IdentityDocumentIntegrity.Verify(Bytes("sod"), Bytes("dg1"), Bytes("dg2"), null, dg7, romanian: true));
        Assert.Throws<IdentityDocumentException>(() => IdentityDocumentIntegrity.Verify(Bytes("sod"), Bytes("dg1"), Bytes("dg2"), null, romanian: true));
    }

    [Fact]
    public void Queued_document_follows_the_card_that_signs_it()
    {
        var romanian = _service.Certificate(_reader.ReaderName);
        var other = CertificateSummary.FromDer(Certificate("Other"));
        var moldovan = CertificateSummary.FromDer(_authority.Certificate);
        var png = PdfStampEmblem.EncodeRaster(2, 1, [255, 255, 255, 255, 0, 0, 0, 255])!;
        var ink = new RomanianCEIImages(null, [1], romanian).Placement(PdfStampEmblem.Raster(png));
        var stamp = new PdfStampPlacement(Page: 2, Reason: PdfSignatureReason.Approved);

        // What a Romanian card cannot make becomes the plain form, which needs no timestamp service; nothing else
        // of the choice changes.
        var job = new SigningDocumentJob("a.xml", SignatureFormat.XadesC);
        Assert.Equal(SignatureFormat.XadesBes, job.For(romanian).Format);
        Assert.Equal(SignatureFormat.XadesBes, (job with { Format = SignatureFormat.XadesT }).For(romanian).Format);
        Assert.Equal(job with { Format = SignatureFormat.XadesBes }, job.For(romanian));
        Assert.Equal(job, job.For(moldovan));
        Assert.Equal(job with { Format = SignatureFormat.XadesT }, (job with { Format = SignatureFormat.XadesT }).For(moldovan));
        var pdf = new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, stamp);
        Assert.Equal(pdf, pdf.For(romanian));
        Assert.Equal(pdf, pdf.For(moldovan));

        // The handwritten signature stays with the card it was read from and goes for any other card.
        var signed = new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, ink);
        Assert.Same(ink, signed.For(romanian).Stamp);
        Assert.Null(signed.For(other).Stamp);
        Assert.Null(signed.For(moldovan).Stamp);

        // One more picture of the same stamp: the place, the pages and the reason stay.
        var chosen = stamp.WithHandwritingOf(ink);
        Assert.True(chosen.IsHandwritten);
        Assert.False(chosen.ShowsAppName);
        Assert.Equal(stamp, chosen with { Emblem = stamp.Emblem, ShowsAppName = stamp.ShowsAppName, HandwritingCertificate = null });
        Assert.Same(ink, new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, ink).For(romanian).Stamp);
        Assert.NotNull(new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, chosen).For(romanian).Stamp);
        Assert.Null(new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, chosen).For(other).Stamp);
        // Another picture takes it off, with what bound it to the card; a stamp without one changes nothing.
        var back = chosen.WithPicture(PdfStampEmblem.None);
        Assert.False(back.IsHandwritten);
        Assert.NotNull(new SigningDocumentJob("a.pdf", SignatureFormat.PadesT, back).For(moldovan).Stamp);
        Assert.Same(stamp, stamp.WithHandwritingOf(stamp));
    }

    [Fact]
    public void Stamp_of_a_Romanian_card_does_not_change_what_other_cards_are_offered()
    {
        var romanian = _service.Certificate(_reader.ReaderName);
        var png = PdfStampEmblem.EncodeRaster(2, 1, [255, 255, 255, 255, 0, 0, 0, 255])!;
        var ink = new RomanianCEIImages(null, [1], romanian).Placement(PdfStampEmblem.Raster(png));
        var picture = Path.Combine(_folder, MoldSign.Desktop.StampPreferences.PictureFileName);
        var stamps = new MoldSign.Desktop.StampPreferences(new MoldSign.Desktop.DesktopPreferences(), picture);

        // The handwritten signature is never the picture of later stamps, nor a file beside the settings.
        stamps.Remember(new PdfStampPlacement(Reason: PdfSignatureReason.Approved).WithHandwritingOf(ink));
        Assert.Equal(PdfSignatureReason.Approved, stamps.Reason);
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamps.Emblem);
        Assert.True(stamps.ShowsAppName);
        Assert.Equal([Path.GetFileName(_input)], Directory.GetFiles(_folder).Select(Path.GetFileName));

        // A Romanian card's stamp has no coat of arms: that is not the person choosing "no picture".
        stamps.Remember(new PdfStampPlacement(Emblem: PdfStampEmblem.None, ShowsAppName: false) { IsRomanian = true });
        Assert.Equal(PdfStampEmblem.CoatOfArms, stamps.Emblem);
        Assert.False(stamps.ShowsAppName);
        // The same choice for a Moldovan card is one.
        stamps.Remember(new PdfStampPlacement(Emblem: PdfStampEmblem.None));
        Assert.Equal(PdfStampEmblem.None, stamps.Emblem);
    }

    [Fact]
    public void PIN_change_of_the_Moldovan_card_is_not_offered_for_a_Romanian_card()
    {
        var romanian = new WalletCard(_reader.ReaderName, 1, 1, _service.Certificate(_reader.ReaderName));
        Assert.Null(MoldSign.Desktop.CardPinChangeTarget.Capture(romanian, false, false));
        var moldovan = romanian with { Certificate = CertificateSummary.FromDer(_authority.Certificate) };
        Assert.NotNull(MoldSign.Desktop.CardPinChangeTarget.Capture(moldovan, false, false));
        // The card is not asked anything for it either: no command beyond reading the certificate.
        Assert.DoesNotContain(_reader.Commands, command => command[1] is 0x20 or 0x24 or 0xCB);
    }

    private sealed class OneReader(Reader reader, CeiTravelPeer? chip = null) : MoldSign.Cli.ICardAccess
    {
        public IReadOnlyList<SmartCardReaderInfo> ListReaders() => [new SmartCardReaderInfo(reader.ReaderName, true)];
        public ICardTransport Connect(string? readerName) => reader;
        public ICardTransport ConnectIdentity(string? readerName) => chip ?? (ICardTransport)reader;
    }

    [Fact]
    public void Cli_exports_both_images_with_only_the_can()
    {
        var chip = new CeiTravelPeer();
        var photo = Path.Combine(_folder, "photo.bin");
        var ink = Path.Combine(_folder, "ink.bin");
        var cards = new OneReader(new Reader(chip.Certificate, _key), chip);
        int Run(string[] args) => MoldSign.Cli.CliApp.Run(args, new MoldSign.Cli.CliHost
        {
            In = new StringReader(SyntheticCan), Out = TextWriter.Null, Error = Console.Error,
            Trust = _pki.Trust, Cards = cards, IsInputRedirected = () => true,
            PromptHidden = _ => throw new InvalidOperationException(), GetEnvironmentVariable = _ => null
        });
        Assert.NotEqual(0, Run(["card", "--can-stdin", "--mrz-stdin"]));
        Assert.NotEqual(0, Run(["card", "--can-stdin", "--photo-out", photo, "--handwriting-out", photo]));
        string[] command = ["card", "--can-stdin", "--photo-out", photo, "--handwriting-out", ink];
        Assert.Equal(0, Run(command));
        Assert.NotEmpty(File.ReadAllBytes(photo));
        Assert.Equal(File.ReadAllBytes(photo), File.ReadAllBytes(ink));
        Assert.NotEqual(0, Run(command));
    }

    private (int Code, string Out, string Prompt) Command(string[] args, string? pin = SyntheticPin, bool typed = false)
    {
        var output = new StringWriter();
        var prompt = "";
        var code = MoldSign.Cli.CliApp.Run(args, new MoldSign.Cli.CliHost
        {
            In = TextReader.Null, Out = output, Error = TextWriter.Null, Trust = _pki.Trust, Cards = new OneReader(_reader),
            IsInputRedirected = () => false,
            PromptHidden = text => { prompt = text; return typed ? pin : null; },
            GetEnvironmentVariable = name => name == "MSIGN_PIN" && !typed ? pin : null,
        });
        return (code, output.ToString(), prompt);
    }

    [Fact]
    public void Command_line_works_with_whichever_card_is_in_the_reader()
    {
        // No country option anywhere: the card is recognised.
        Assert.Contains("card present", Command(["readers"]).Out);
        var shown = Command(["cert"]);
        Assert.Equal(0, shown.Code);
        Assert.Contains("Holder:  Alice", shown.Out);
        Assert.Equal(0, _reader.Attempts);

        var pdf = Path.Combine(_folder, "signed.pdf");
        Assert.Equal(0, Command(["sign", _input, pdf]).Code);
        var report = Assert.Single(Validator.ValidatePdf(File.ReadAllBytes(pdf)));
        Assert.True(report.SignatureValid);
        Assert.Null(report.TimestampTime);
        Assert.Equal(1, _reader.Attempts);

        // A person at the terminal is asked for the PIN this card takes: as long as twelve characters, letters too.
        _reader.Pin = "Ab3$efgh90";
        var asked = Command(["xades", "XAdES-BES", _input, Path.Combine(_folder, "signed.xml")], pin: _reader.Pin, typed: true);
        Assert.Equal(0, asked.Code);
        Assert.Equal("Signing PIN (6-12 characters) for Alice: ", asked.Prompt);
        Assert.Equal(2, _reader.Attempts);
        Assert.Equal(2, _reader.Signatures);
        Assert.Null(Assert.Single(_service.Verify(Path.Combine(_folder, "signed.xml"), [_input])).TimestampTime);
        _reader.Pin = SyntheticPin;

        // What this card cannot make, and what belongs to the Moldovan card, ends without a PIN asked or sent.
        foreach (var refused in new string[][]
                 {
                     ["xades", "XAdES-T", _input, Path.Combine(_folder, "timed.xml")],
                     ["xades", "XAdES-C", _input, Path.Combine(_folder, "complete.xml")],
                     ["sign-hex", "3031300D060960864801650304020105000420" + new string('0', 64)],
                     ["cms-for-hash", new string('0', 64)],
                     ["pin", "status"],
                 })
        {
            var ended = Command(refused, typed: true);
            Assert.True(ended.Code == MoldSign.Cli.ExitCodes.UsageOrUnexpected, string.Join(' ', refused[..2]));
            Assert.Equal("", ended.Prompt);
        }
        Assert.Equal(2, _reader.Attempts);
        Assert.False(File.Exists(Path.Combine(_folder, "timed.xml")));
        Assert.False(File.Exists(Path.Combine(_folder, "complete.xml")));
        // No run of the command line asked a timestamp, status or revocation service anything for this card.
        Assert.Equal(0, _pki.TimestampRequests + _pki.OcspRequests + _pki.CrlRequests);

        // A wrong PIN is reported as for any card and never tried again.
        _reader.Status = 0x63C2;
        Assert.Equal(MoldSign.Cli.ExitCodes.WrongPin, Command(["sign", _input, Path.Combine(_folder, "wrong.pdf")]).Code);
        Assert.Equal(3, _reader.Attempts);
    }

    // MARK: - Fixtures

    /// <summary>
    /// The contact side of a synthetic CEI, with the state a card keeps (the Swift tests' <c>ROContactFixture</c>):
    /// whether the PIN was accepted, which key was chosen with which template, and the PIN forgotten when the
    /// signature key is chosen with template B6 or the power is taken away. It takes the first form of the signing
    /// command unless a test says otherwise. Anything it does not know throws.
    /// </summary>
    [Fact]
    public void HubAuthenticationBindsTheCardAndUsesOnlyOnePinAttempt()
    {
        var approved = CertificateSummary.FromDer(_certificate);
        foreach (var status in new ushort[] { 0x9000, 0x63C2 })
        {
            var reader = new Reader(_certificate, _key) { Authentication = true, Pin = "0246", Status = status,
                Accepted = ["002241A4098004FF200800840181"] };
            var card = new RomanianCEICard(reader);
            if (status == 0x9000) Assert.NotEmpty(card.AuthenticateHub(new byte[48], approved, reader.Pin, default));
            else Assert.Equal(CardErrorKind.WrongPin, Assert.Throws<CardException>(() =>
                card.AuthenticateHub(new byte[48], approved, reader.Pin, default)).Kind);
            Assert.Throws<CardException>(() => card.AuthenticateHub(new byte[48], approved, reader.Pin, default));
            Assert.Equal(1, reader.Attempts);
            Assert.Equal(status == 0x9000 ? 1 : 0, reader.Signatures);
        }
        var swapped = new Reader(Certificate("Changed"), _key) { Authentication = true };
        Assert.Throws<CardException>(() => new RomanianCEICard(swapped).AuthenticateHub(new byte[48], approved, "0246", default));
        Assert.Equal(0, swapped.Attempts);
        Assert.ThrowsAny<CryptographicException>(() => RomanianHub.ValidateClient(_certificate));
    }

    [Fact]
    public void HubHandoffAcceptsOnlyOneOfficialRedirect()
    {
        const string valid = "https://hub.mai.gov.ro/session";
        static Uri Parse(string url) => RomanianHub.Redirect(Encoding.ASCII.GetBytes(
            $"HTTP/1.1 302 Found\r\nLocation: {url}\r\nSet-Cookie: ignored=test\r\n\r\n"));
        Assert.Equal(valid, Parse(valid).AbsoluteUri);
        foreach (var url in new[] { "https://hub.mai.gov.ro.example.org/", "http://hub.mai.gov.ro/",
                 "https://hub.mai.gov.ro@other.org/", valid + "\r\nLocation: " + valid })
            Assert.Throws<InvalidDataException>(() => Parse(url));
    }

    private sealed class Reader(byte[] certificate, ECDsa key) : ICardTransport
    {
        public bool Authentication { get; init; }
        public string ReaderName => "Synthetic CEI";
        public bool IsLocalReader => true;
        /// <summary>The fifteen historical bytes of a CEI, in a frame like a contact reader's.</summary>
        public byte[]? Atr { get; set; } = Convert.FromHexString("3B8F8001" + "80738421E055697800008083079000" + "14");
        public byte[] Certificate { get; set; } = certificate;
        /// <summary>The PIN the test gives. Every VERIFY must carry exactly it: ASCII, filled to twelve bytes with FF.</summary>
        public string Pin { get; set; } = SyntheticPin;
        /// <summary>VERIFY commands the card received.</summary>
        public int Attempts { get; private set; }
        public int Signatures { get; private set; }
        /// <summary>What VERIFY answers.</summary>
        public ushort Status { get; set; } = 0x9000;
        /// <summary>The answer to a PIN sent after the first one of a session; null: the same answer.</summary>
        public ushort? LaterStatus { get; set; }
        /// <summary>What SELECT of the certificate file answers.</summary>
        public ushort CertificateStatus { get; set; } = 0x9000;
        /// <summary>The key choices (MANAGE SECURITY ENVIRONMENT) this card takes; every other one is refused with 6A80.</summary>
        public HashSet<string> Accepted { get; set; } = [Convert.ToHexString(CeiSigningForm.Signing[0].Selection)];
        /// <summary>What the signature command returns for a digest; null: the signature of the card's key.</summary>
        public Func<byte[], byte[]>? Answer { get; set; }
        /// <summary>Signature commands (by instruction) this card does not know: it answers 6D00.</summary>
        public HashSet<byte> Unsupported { get; set; } = [];
        /// <summary>Sessions that ended with the card's power taken away.</summary>
        public int Unpowered { get; private set; }
        /// <summary>Marks of exclusive use that are still open.</summary>
        public int Exclusive { get; private set; }
        public List<byte[]> Commands { get; } = [];
        private bool _verified;
        private byte? _chosen;
        private int _pins;
        public void Dispose() { }

        public void BeginExclusive() => Exclusive++;
        public void BeginExclusive(bool required) => BeginExclusive();
        public void EndExclusive() => Exclusive--;
        public void EndExclusive(bool unpower)
        {
            EndExclusive();
            if (!unpower) return;
            // Without power the card forgets the PIN and the key.
            Unpowered++;
            (_verified, _chosen, _pins) = (false, null, 0);
        }

        /// <summary>The commands of a signature in the order they came: VERIFY, the key choices and the signature commands.</summary>
        public List<string> Sent => [.. Commands.Where(command => command[1] is 0x20 or 0x22 or 0x2A or 0x88).Select(Convert.ToHexString)];
        public int Count(byte instruction) => Commands.Count(command => command[1] == instruction);

        public byte[] Transmit(byte[] apdu)
        {
            // A copy: the card object clears the command that carried the PIN as soon as it was sent.
            Commands.Add([.. apdu]);
            switch (apdu[1])
            {
                case 0xA4:
                    if (apdu[2] != 2) break;
                    Assert.Equal(Authentication ? "00A4020C02CE81" : "00A4020C02CE8E", Convert.ToHexString(apdu));
                    return [(byte)(CertificateStatus >> 8), (byte)CertificateStatus];
                case 0xB0:
                    var offset = (apdu[2] << 8) | apdu[3];
                    return [.. Certificate.AsSpan(offset, apdu[4]), 0x90, 0];
                case 0x20:
                    Attempts++;
                    // No other program's command may come between these: the card is held for them.
                    Assert.Equal(1, Exclusive);
                    Assert.Equal((Authentication ? "002000030C" : "002000050C") + Convert.ToHexString(Encoding.ASCII.GetBytes(Pin)).PadRight(24, 'F'), Convert.ToHexString(apdu));
                    var status = ++_pins > 1 ? LaterStatus ?? Status : Status;
                    _verified = status == 0x9000;
                    return [(byte)(status >> 8), (byte)status];
                case 0x22:
                    Assert.Equal(1, Exclusive);
                    // The signing PIN opens the signing key only.
                    Assert.Equal(Authentication ? 0x81 : 0x8E, apdu[^1]);
                    if (!Accepted.Contains(Convert.ToHexString(apdu))) { _chosen = null; return [0x6A, 0x80]; }
                    _chosen = apdu[3];
                    // The signature key asks for the PIN again, for every signature.
                    if (_chosen == 0xB6) _verified = false;
                    break;
                case 0x2A or 0x88:
                    Assert.Equal(apdu[1] == 0x88 ? "00880000" : "002A9E9A", Convert.ToHexString(apdu.AsSpan(0, 4)));
                    Assert.Equal(48, apdu[4]);
                    Assert.Equal(54, apdu.Length);
                    if (Unsupported.Contains(apdu[1])) return [0x6D, 0x00];
                    if (_chosen != (apdu[1] == 0x88 ? 0xA4 : 0xB6)) return [0x69, 0x85];
                    if (!_verified) return [0x69, 0x82];
                    _verified = false;
                    Signatures++;
                    var digest = apdu.AsSpan(5, 48).ToArray();
                    return [.. Answer?.Invoke(digest) ?? key.SignHash(digest, DSASignatureFormat.IeeeP1363FixedFieldConcatenation), 0x90, 0];
                default: throw new InvalidOperationException("Unexpected command");
            }
            return [0x90, 0];
        }
    }

    /// <summary>
    /// A card that is not a CEI: it has the two applications and no certificate file CE8E, as a Moldovan card does,
    /// and refuses what a Moldovan session asks next.
    /// </summary>
    private sealed class Recorder : ICardTransport
    {
        public string ReaderName => "Synthetic reader";
        public bool Local { get; init; } = true;
        public bool IsLocalReader => Local;
        public byte[]? Atr { get; init; }
        public int? LoseAt { get; init; }
        /// <summary>Marks of exclusive use that are still open.</summary>
        public int Exclusive { get; private set; }
        public List<byte[]> Commands { get; } = [];
        public void Dispose() { }
        public void BeginExclusive() => Exclusive++;
        public void EndExclusive() => Exclusive--;

        public byte[] Transmit(byte[] apdu)
        {
            if (Commands.Count == LoseAt) throw new CardException(CardErrorKind.CardNotResponding, "The card left the reader");
            Commands.Add(apdu);
            return apdu[1] == 0xA4 && apdu[2] == 4 ? [0x90, 0] : [0x6A, 0x82];
        }
    }
}
