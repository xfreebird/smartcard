using MoldSign.Desktop.Identity;

namespace MoldSign.Core.Tests;

/// <summary>Typed and recognized access fields. Fictional rows; the check digits are fixed independently of the parser.</summary>
public class IdentityEntryTests
{
    private const string Upper = "IDMDAT0000000030000000000000<<";
    private const string Middle = "9912315F3501014MDA<<<<<<<<<<<4";

    private static IdentityDocumentFields Fields(string[][] rows, bool fast = false) => IdentityDocumentRows.Fields(rows, fast);

    private static void Refused(string[][] rows, bool fast = false, IdentityRowsFailure failure = IdentityRowsFailure.UnreadableRows) =>
        Assert.Equal(failure, Assert.Throws<IdentityRowsException>(() => Fields(rows, fast)).Failure);

    [Fact]
    public void ReadsOnlyTheCheckedMoldovanRows()
    {
        var fields = Fields([["Other text"], [Upper, Upper.ToLowerInvariant()], ["9912315F 3501014MDA<<<<<<<<<<<4", Middle]]);
        Assert.Equal(new IdentityDocumentFields("T00000000", "991231", "350101", "0000000000000"), fields);
        Assert.Equal(fields, Fields([[Upper.Replace("IDMDA", "I<MDA")], [Middle]]));
        Assert.Equal("IdentityDocumentFields(<redacted>)", fields.ToString());
        // Padding is part of the checked field and removed only for review.
        Assert.Equal("A1234567", Fields([["IDMDAA1234567<60000000000000<<"], ["9912315F3501014MDA<<<<<<<<<<<8"]]).DocumentNumber);
    }

    [Fact]
    public void FastRecognitionNormalizesOnlyTheFinalCheckGlyph()
    {
        const string first = "IDMDAA1234567<60000000000000<<", second = "9912315F3501014MDA<<<<<<<<<<<8";
        var asLetter = second[..^1] + "B";
        Assert.Equal(Fields([[first], [second]]), Fields([[first], [asLetter]], fast: true));
        Refused([[first], [asLetter]]);
        foreach (var glyph in (string[])["", "O", "I", "S", "Z", "X", "0", "<", "88"]) Refused([[first], [second[..^1] + glyph]], fast: true);
        Refused([[first.Replace("0000000000000", "O000000000000")], [asLetter]], fast: true);
        Refused([[first], [second.Replace("350101", "35O101")]], fast: true);
        Refused([[Upper, "IDMDAT0000000140000000000000<<"], [Middle, "9912315F3501014MDA<<<<<<<<<<<Z"]], true, IdentityRowsFailure.AmbiguousRows);
    }

    [Fact]
    public void EveryCheckDigitCountsAndNothingIsGuessed()
    {
        // The composite digit is right for each of the first three altered digits.
        foreach (var (a, b) in ((string, string)[])[
                     ("IDMDAT0000000040000000000000<<", "9912315F3501014MDA<<<<<<<<<<<1"), (Upper, "9912316F3501014MDA<<<<<<<<<<<7"),
                     (Upper, "9912315F3501015MDA<<<<<<<<<<<5"), (Upper, "9912315F3501014MDA<<<<<<<<<<<3"),
                     (Upper.Replace("IDMDA", "P<MDA"), Middle), (Upper.Replace("IDMDA", "IDUTO"), Middle), (Upper, Middle.Replace("MDA", "UTO")),
                     (Upper, Middle.Replace("F", "Z")), ("IDMDAT0000000030O00000000000<<", "9912315F3501014MDA<<<<<<<<<<<8"),
                     (Upper.Replace("T0", "TO"), Middle), (Upper + ".", Middle), (Upper[..^1], Middle), (Upper, Middle + "\n"),
                     // Valid checks cannot make an impossible date valid.
                     (Upper, "9902314F3501014MDA<<<<<<<<<<<4"), (Upper, "9912315F3502295MDA<<<<<<<<<<<4")])
            Refused([[a], [b]]);
        Assert.Equal("000229", Fields([[Upper], ["0002299F3501014MDA<<<<<<<<<<<8"]]).BirthDate);
    }

    [Fact]
    public void NeedsOneDistinctChoiceInTwoRowsWithinBounds()
    {
        const IdentityRowsFailure ambiguous = IdentityRowsFailure.AmbiguousRows;
        Refused([[Upper, "IDMDAT0000000140000000000000<<"], [Middle, "9912315F3501014MDA<<<<<<<<<<<2"]], failure: ambiguous);
        Refused([[Upper, "IDMDAT0000000030000000000001<<"], [Middle, "9912315F3501014MDA<<<<<<<<<<<7"]], failure: ambiguous);
        Refused([[Upper, Middle]]);
        Refused([[Upper]]);
        Refused([]);
        Refused([[Upper], [Middle], .. Enumerable.Repeat((string[])["-"], 128)]);
        Refused([[Upper, Upper, Upper, Upper, Upper], [Middle]]);
        Refused([.. Enumerable.Repeat((string[])[Upper], 17), [Middle]]);
        Assert.Throws<OperationCanceledException>(() => IdentityDocumentRows.Fields([[Upper], [Middle]], cancellation: new CancellationToken(true)));
    }

    [Fact]
    public void ManualEntryNormalizesNumbersAndDates()
    {
        foreach (var text in (string[])["29.02.2000", "29/2/2000", "29-02-00", "29 2 2000", "29022000", " 29 / 02 / 00 "])
            Assert.Equal(new IdentityDocumentFields("T00000000", "000229", "350101"), IdentityEntry.Manual(" t000 00000 ", text, "1.1.35"));
        foreach (var number in (string[])["", "  ", "A/123", "A123456789", "A123<", "Å12345678", "ß12345", "ı1234"])
            Assert.Null(IdentityEntry.Manual(number, "31.12.99", "1.1.35"));
        foreach (var date in (string[])["", "31.12", "29.2.1900", "29.02.01", "00012020", "1.13.99", "31.04.2000", "10..10.99", "11.01/2020",
                     "01.01.0000", "2020-01-01", "1.1.+1", "01.01.200", "010199", new string('1', 33)])
        {
            Assert.Null(IdentityEntry.Manual("T00000000", date, "1.1.35"));
            Assert.Null(IdentityEntry.Manual("T00000000", "31.12.99", date));
        }
    }

    [Fact]
    public void PrintedDatesInferTheCenturyAndRoundTrip()
    {
        var today = new DateOnly(2026, 4, 14);
        foreach (var (text, printed) in ((string, string)[])[("19200414", "14.04.1920"), ("200414", "14.04.2020"), ("260414", "14.04.2026"),
                     ("260415", "15.04.1926"), ("260501", "01.05.1926"), ("000229", "29.02.2000"), ("991231", "31.12.1999"), ("?", "?")])
            Assert.Equal(printed, IdentityDates.Printed(text, today: today));
        Assert.Equal("29.02.2000", IdentityDates.Printed("000229", today: new DateOnly(2101, 1, 1)));
        Assert.Equal("15 03 2035", IdentityDates.Printed("350315", expiry: true, separator: " "));
        Assert.Equal("15 03 2035", IdentityDates.Printed("20350315", expiry: true, separator: " "));
        var fields = IdentityEntry.Manual("T00000000", IdentityDates.Printed("991231", today: today), IdentityDates.Printed("350101", expiry: true))!;
        Assert.Equal(("991231", "350101"), (fields.BirthDate, fields.ExpiryDate));
    }

    [Fact]
    public void ASavedCopySuppliesTheFieldsOfItsOwnCardOnly()
    {
        const string id = "0000000000001";
        byte[] Zone(string state) => IdentityFixtures.Dg1(IdentityFixtures.Zone.Replace("UTO", state));
        var details = IdentityFixtures.Tlv(0x6B, IdentityFixtures.Tlv(0x5F10, IdentityFixtures.Utf8(id)));
        byte[] own = IdentityFixtures.Certificate(IdentityFixtures.Attribute(5, id)), other = IdentityFixtures.Certificate(IdentityFixtures.Attribute(5, "0000000000002"));
        var document = IdentityFixtures.Parse(Zone("MDA"), details: details);
        Assert.Equal(new IdentityDocumentFields("D23145890", "740812", "120415"), IdentityDocumentFields.From(document, own));
        Assert.Null(IdentityDocumentFields.From(document, other));
        Assert.Null(IdentityDocumentFields.From(IdentityFixtures.Parse(Zone("UTO"), details: details), own));
        // The personal number is optional on a copy read here and bound to its certificate.
        Assert.NotNull(IdentityDocumentFields.From(IdentityFixtures.Parse(Zone("MDA")), other));
    }
}
