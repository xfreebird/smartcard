using static MoldSign.Core.Tests.IdentityFixtures;

namespace MoldSign.Core.Tests;

/// <summary>Port of the Swift core's IdentityDocumentTests: parsing, bounds and the saved copy.</summary>
public class IdentityDocumentTests
{
    private static readonly byte[] s_certificate = [0x30, 3, 2, 1, 1];
    private static readonly byte[] s_otherCertificate = [0x30, 3, 2, 1, 2];

    private static void Refused(Action action) => Assert.Throws<IdentityDocumentException>(action);

    private static byte[] Changed(byte[] data, int offset, byte value)
    {
        var copy = (byte[])data.Clone();
        copy[offset] = value;
        return copy;
    }

    private static byte[] Flipped(byte[] data, int offset, byte mask = 0xFF) => Changed(data, offset, (byte)(data[offset] ^ mask));

    private static byte[] Details() => Tlv(0x6B,
        Tlv(0x5C, [0x5F, 14, 0x5F, 16, 0x5F, 43, 0x5F, 17, 0x5F, 66]),
        Tlv(0x5F0E, Utf8("ȘABLON<<ANNA<MARIA")), Tlv(0x5F10, Utf8("TEST-123")), Tlv(0x5F2B, Utf8("19740812")),
        Tlv(0x5F11, Utf8("Oraș<UTO")), Tlv(0x5F42, Utf8("Strada Exemplu 1<Șablon<UTO")));

    [Fact]
    public void ReadsTheIcaoExampleAndAJpegWithFeaturePoints()
    {
        var document = Parse(second: Dg2(Record(Face(Jpeg, points: 2))));
        Assert.Equal("D23145890", document.DocumentNumber);
        Assert.Equal("ERIKSSON", document.Surname);
        Assert.Equal("ANNA MARIA", document.GivenNames);
        Assert.Equal("UTO", document.Nationality);
        Assert.Equal("UTO", document.IssuingState);
        Assert.Equal("740812", document.BirthDate);
        Assert.Equal("120415", document.ExpiryDate);
        Assert.Equal("F", document.Sex);
        Assert.Equal(Jpeg, document.Portrait.ToArray());
        Assert.False(document.PortraitIsJpeg2000);
        Assert.Null(document.Address);
        Assert.Null(document.PersonalNumber);
        Assert.Equal("IdentityDocument(<redacted>)", document.ToString());
    }

    [Fact]
    public void ReadsALongDocumentNumberAndALeapDay()
    {
        var document = Parse(Dg1("I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + Names));
        Assert.Equal("ABCDE012345678", document.DocumentNumber);
        Assert.Equal("000229", document.BirthDate);
        Assert.Equal("<", document.Sex);
    }

    [Fact]
    public void KeepsTheFirstJpeg2000ImageAsStored()
    {
        foreach (var sample in (byte[][])[Jp2, Jp2[85..]])
        {
            var document = Parse(second: Dg2(Record([.. Face(sample, format: 1), .. Face(Jpeg)], 2), tag: 0x7F2E));
            Assert.Equal(sample, document.Portrait.ToArray());
            Assert.True(document.PortraitIsJpeg2000);
        }
    }

    [Fact]
    public void ReadsOptionalDetailsAndAPackedDate()
    {
        var document = Parse(details: Details());
        Assert.Equal("ȘABLON ANNA MARIA", document.FullName);
        Assert.Equal("TEST-123", document.PersonalNumber);
        Assert.Equal("Oraș, UTO", document.BirthPlace);
        Assert.Equal("Strada Exemplu 1, Șablon, UTO", document.Address);
        Assert.Equal("19740812", document.FullBirthDate);
        Assert.Equal("19740812", Parse(details: Tlv(0x6B, Tlv(0x5F2B, [0x19, 0x74, 0x08, 0x12]))).FullBirthDate);
    }

    [Fact]
    public void RefusesBadZoneCharactersLengthsCheckDigitsAndDates()
    {
        var zone = Utf8(Zone);
        byte[] Group(byte[] bytes) => Tlv(0x61, Tlv(0x5F1F, bytes));
        foreach (var index in (int[])[0, 2, 37, 45, 59, 60]) Refused(() => Parse(Group(Changed(zone, index, 48))));
        // The overall digit is correct for each altered field digit.
        foreach (var (index, composite) in ((int, int)[])[(14, 7), (36, 0), (44, 7)])
            Refused(() => Parse(Group(Changed(Changed(zone, index, 48), 59, (byte)(48 + composite)))));
        Refused(() => Parse(Dg1(Zone + "<")));
        Refused(() => Parse(Dg1(Zone[..^1])));
        foreach (var second in (string[])["7402315<1204159UTO<<<<<<<<<<<8", "7408122<1204311UTO<<<<<<<<<<<6"])
            Refused(() => Parse(Dg1("I<UTOABCDE01234<<<<<<<<<<<<<<<" + second + Names)));
    }

    [Fact]
    public void RefusesMalformedOrConflictingDetails()
    {
        var item = Tlv(0x5F10, Utf8("TEST"));
        foreach (var details in (byte[][])[[.. item, .. item], [.. Tlv(0x5C, [0x5F, 0x11]), .. item], Tlv(0x5F2B, Utf8("19740813")),
                     Tlv(0x5F11, [0xFF]), Tlv(0x5F42, [65, 0, 66]), Tlv(0x5F0E, Utf8(new string('A', 100)))])
            Refused(() => Parse(details: Tlv(0x6B, details)));
    }

    [Fact]
    public void RefusesBadLengthsCountsImageOffsetsAndFormats()
    {
        var original = Record(Face(Jpeg));
        foreach (var index in (int[])[0, 5, 8, 11, 13, 14, 17, 18, 19, 34, 35, 36, 38, 46]) Refused(() => Parse(second: Dg2(Flipped(original, index))));
        Refused(() => Parse(second: Dg2(original, count: 2)));
        Refused(() => Parse(second: Dg2(original, tag: 0x5F40)));
        Refused(() => Parse(second: Dg2([.. original, 0])));
        Refused(() => Parse(second: Dg2(Record(Face(Jpeg), 2))));
        Refused(() => Parse(second: Photo(Jp2)));
        Refused(() => Parse(second: Photo([0, .. Jpeg])));
        foreach (var index in (int[])[0, 33, 51, 77, 86, 94, 98, Jp2.Length - 1])
            Refused(() => Parse(second: Dg2(Record(Face(Flipped(Jp2, index), format: 1)))));
    }

    [Fact]
    public void RefusesTruncationIndefiniteLengthsTrailingDataAndOversize()
    {
        var data = Photo();
        for (var count = 0; count < data.Length; count++) Refused(() => Parse(second: data[..count]));
        foreach (var corrupt in (byte[][])[[0x75, 0x80], [0x75, 0x84, 255, 255, 255, 255], [.. data, 0], new byte[256 * 1024 + 1]])
            Refused(() => Parse(second: corrupt));
        Refused(() => Parse(new byte[129]));
        Refused(() => Parse(details: new byte[16_385]));
    }

    [Fact]
    public void ASavedCopyKeepsEveryFieldAndOnlyTheSelectedPortrait()
    {
        var unrelated = Utf8("UNUSED-DG11-ELEMENT");
        var details = Tlv(0x6B, Tlv(0x5F0E, Utf8("ȘABLON<<ANNA<MARIA")), Tlv(0x5F10, Utf8("TEST-123")), Tlv(0x5F2B, [0x19, 0x74, 0x08, 0x12]),
                          Tlv(0x5F11, Utf8("Oraș<UTO")), Tlv(0x5F42, Utf8("Strada Exemplu 1<Șablon<UTO")), Tlv(0x5F12, unrelated));
        foreach (var image in (byte[][])[Jp2, Jp2[85..]])
        {
            var original = Parse(second: Dg2(Record([.. Face(image, format: 1), .. Face(Jpeg)], 2)), details: details);
            var bytes = original.SavedPreview(s_certificate);
            foreach (var absent in (byte[][])[unrelated, Jpeg, Utf8(Zone)]) Assert.Equal(-1, IndexOf(bytes, absent));
            var restored = IdentityDocument.FromSavedPreview(bytes, s_certificate);
            Assert.Equal(Fields(original), Fields(restored));
            Assert.Equal(image, restored.Portrait.ToArray());
            Assert.Equal(bytes, restored.SavedPreview(s_certificate));
        }
    }

    private static string?[] Fields(IdentityDocument d) =>
        [d.DocumentNumber, d.Surname, d.GivenNames, d.Nationality, d.IssuingState, d.Sex, d.BirthDate, d.ExpiryDate,
         d.BirthPlace, d.Address, d.PersonalNumber, d.FullName, d.FullBirthDate];

    [Fact]
    public void ASavedCopyOpensOnlyWithItsOwnCertificateEvenForTheSameName()
    {
        var first = Parse();
        var second = Parse(Dg1("I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + Names), Dg2(Record(Face(Jp2, format: 1))));
        byte[] firstCopy = first.SavedPreview(s_certificate), secondCopy = second.SavedPreview(s_otherCertificate);
        Refused(() => IdentityDocument.FromSavedPreview(firstCopy, s_otherCertificate));
        Refused(() => IdentityDocument.FromSavedPreview(secondCopy, s_certificate));
        Assert.Equal(first.DocumentNumber, IdentityDocument.FromSavedPreview(firstCopy, s_certificate).DocumentNumber);
        Assert.Equal(second.DocumentNumber, IdentityDocument.FromSavedPreview(secondCopy, s_otherCertificate).DocumentNumber);
    }

    [Fact]
    public void ASavedCopyAllowsMissingDetails()
    {
        var original = Parse(Dg1("I<UTOABCDE0123<456786<<<<<<<<<" + "0002299<3902286UTO<<<<<<<<<<<4" + new string('A', 30)));
        var restored = IdentityDocument.FromSavedPreview(original.SavedPreview(s_certificate), s_certificate);
        Assert.Equal("ABCDE012345678", restored.DocumentNumber);
        Assert.Equal("", restored.GivenNames);
        Assert.All(Fields(restored)[8..], Assert.Null);
    }

    [Fact]
    public void ASavedCopyFitsTheLargestCardFilesAndTheLongestFormattedPlace()
    {
        // Legal JPEG application segments change neither the encoded image nor its dimensions.
        static byte[] Segment(int count) => [0xFF, 0xE2, .. Big(count - 2, 2), .. new byte[count - 4]];
        byte[] padding = [.. Enumerable.Repeat(Segment(65_400), 4).SelectMany(s => s)];
        byte[] Group() => Photo([.. Jpeg[..2], .. padding, .. Jpeg[2..]]);
        padding = [.. padding, .. Segment(256 * 1024 - Group().Length)];
        var photo = Group();
        Assert.Equal(256 * 1024, photo.Length);
        var place = Utf8(string.Join('<', Enumerable.Repeat("X", 50)));
        byte[] known = [.. Tlv(0x5F11, place), .. Tlv(0x5F42, place)];
        var details = Tlv(0x6B, known, Tlv(0x5F12, new byte[16_384 - known.Length - 9]));
        Assert.Equal(16_384, details.Length);
        var original = Parse(second: photo, details: details);
        var saved = original.SavedPreview(s_certificate);
        Assert.True(saved.Length <= 257 * 1024);
        var restored = IdentityDocument.FromSavedPreview(saved, s_certificate);
        Assert.Equal(148, restored.BirthPlace!.Length);
        Assert.Equal(Fields(original), Fields(restored));
        Assert.True(original.Portrait.Span.SequenceEqual(restored.Portrait.Span));
    }

    [Fact]
    public void ALocalCopyKeepsItsFingerprintAndRefusesDamage()
    {
        var saved = Parse().SavedPreview(s_certificate);
        var local = new IdentityDocument.LocalPreview(saved);
        Assert.Equal("D23145890", local.Document.DocumentNumber);
        Assert.True(local.Matches(s_certificate));
        Assert.False(local.Matches(s_otherCertificate));
        Assert.False(local.Matches([]));
        Assert.Equal("LocalPreview(<redacted>)", local.ToString());
        foreach (var bad in (byte[][])[[], saved[..^1], new byte[257 * 1024 + 1]]) Refused(() => _ = new IdentityDocument.LocalPreview(bad));
    }

    [Fact]
    public void ASavedCopyRefusesCorruptionTruncationAndOversize()
    {
        var original = Parse();
        var saved = original.SavedPreview(s_certificate);
        foreach (var invalid in (byte[][])[[], new byte[4097]])
        {
            Refused(() => original.SavedPreview(invalid));
            Refused(() => IdentityDocument.FromSavedPreview(saved, invalid));
        }
        for (var offset = 0; offset < saved.Length; offset++)
        {
            Refused(() => IdentityDocument.FromSavedPreview(saved.AsMemory(0, offset), s_certificate));
            Refused(() => IdentityDocument.FromSavedPreview(Flipped(saved, offset, 1), s_certificate));
            Refused(() => _ = new IdentityDocument.LocalPreview(Flipped(saved, offset, 1)));
        }
        foreach (var bad in (byte[][])[[.. saved, 0], new byte[257 * 1024 + 1]]) Refused(() => IdentityDocument.FromSavedPreview(bad, s_certificate));
    }

    [Fact]
    public void ASavedCopyRefusesMalformedContentsUnderACorrectChecksum()
    {
        var original = Parse(second: Dg2(Record(Face(Jp2, format: 1))),
                             details: Tlv(0x6B, Tlv(0x5F2B, Utf8("19740812")), Tlv(0x5F42, Utf8("SAMPLE"))));
        var body = original.SavedPreview(s_certificate)[..^32];
        int photo = IndexOf(body, Jp2), surname = IndexOf(body, Utf8("ERIKSSON")), address = IndexOf(body, Utf8("SAMPLE")),
            birth = IndexOf(body, Utf8("19740812")), expiry = IndexOf(body, Utf8("120415"));
        // Version, oversized length, forbidden character, control, invalid UTF-8, inconsistent date,
        // impossible month, JP2 dimensions, codestream size and final marker.
        foreach (var (offset, value) in ((int, byte)[])[(3, 2), (36, 255), (surname, 48), (address, 0), (address, 255),
                     (birth + 7, 51), (expiry + 2, 57), (photo + 51, 255), (photo + 94, 255), (body.Length - 1, 0)])
        {
            var bytes = Changed(body, offset, value);
            byte[] malformed = [.. bytes, .. System.Security.Cryptography.SHA256.HashData(bytes)];
            Refused(() => IdentityDocument.FromSavedPreview(malformed, s_certificate));
            Refused(() => _ = new IdentityDocument.LocalPreview(malformed));
        }
    }

    [Fact]
    public void TheHolderIdNeedsOneCompleteSubjectAttribute()
    {
        byte[] name = Attribute(3, "EXAMPLE,serialNumber=FORGED"), id = Attribute(5, "TEST123");
        Assert.Equal("TEST123", CertificateHolder.SubjectSerialNumber(Certificate(name, id)));
        foreach (var bad in (byte[][])[name, [.. id, .. id], [.. id, .. Attribute(5, "OTHER")], Attribute(5, ""), Attribute(5, "ID", tag: 0x04),
                     [.. id, .. Hex.Decode("310301")], Hex.Decode("3106300406205504")])
            Assert.Null(CertificateHolder.SubjectSerialNumber(Certificate(bad)));
        Assert.Null(CertificateHolder.SubjectSerialNumber(ReadOnlyMemory<byte>.Empty));
    }

    [Fact]
    public void ASharedCopyMustNameTheCertificateHolder()
    {
        const string id = "0000000000001";
        var document = Parse(Dg1(Zone.Replace("UTO", "MDA")), details: Tlv(0x6B, Tlv(0x5F10, Utf8(id))));
        Assert.True(document.MatchesSigningCertificate(Certificate(Attribute(5, id))));
        Assert.False(document.MatchesSigningCertificate(Certificate(Attribute(5, "0000000000002"))));
        Assert.False(document.MatchesSigningCertificate(Certificate(Attribute(3, id))));
        Assert.False(Parse(details: Tlv(0x6B, Tlv(0x5F10, Utf8(id)))).MatchesSigningCertificate(Certificate(Attribute(5, id))));
        Assert.False(Parse(Dg1(Zone.Replace("UTO", "MDA"))).MatchesSigningCertificate(Certificate(Attribute(5, id))));
    }
}
