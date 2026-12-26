using System.Globalization;
using MoldSign.Core;

namespace MoldSign.Desktop.Identity;

/// <summary>Typed entry of the three printed fields a chip read needs. The person reviews them before any card session starts.</summary>
public static class IdentityEntry
{
    /// <summary>
    /// The printed form is day-first: <c>31.12.1999</c>, <c>31/12/99</c>, <c>31-12-99</c>, <c>31 12 1999</c> or
    /// <c>31121999</c>. The result keeps the two-digit year the chip requires. Null when anything is not valid.
    /// </summary>
    public static IdentityDocumentFields? Manual(string documentNumber, string birthDate, string expiryDate)
    {
        if (documentNumber.Length > 64) return null;
        var number = documentNumber.Trim();
        // Before upper-casing: it can turn other letters into ASCII ones.
        if (!number.All(char.IsAscii)) return null;
        number = number.ToUpperInvariant().Replace(" ", "", StringComparison.Ordinal);
        return number.All(char.IsAsciiLetterOrDigit) && Date(birthDate) is { } birth && Date(expiryDate) is { } expiry
               && TravelDocumentReader.ValidInput(number, birth, expiry)
            ? new IdentityDocumentFields(number, birth, expiry)
            : null;
    }

    private static string? Date(string text)
    {
        if (text.Length > 32) return null;
        var value = text.Trim();
        string[] parts;
        if (value.Length == 8 && value.All(char.IsAsciiDigit)) parts = [value[..2], value[2..4], value[4..]];
        else if (value.IndexOfAny(['.', '/', '-']) is >= 0 and var at)
#if NETFRAMEWORK
            parts = value.Split(value[at]).Select(part => part.Trim()).ToArray();
#else
            parts = value.Split(value[at], StringSplitOptions.TrimEntries);
#endif
        else parts = value.Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length != 3 || !parts.All(part => part.All(char.IsAsciiDigit))
            || parts[0].Length is not (1 or 2) || parts[1].Length is not (1 or 2) || parts[2].Length is not (2 or 4)) return null;
        int day = int.Parse(parts[0], CultureInfo.InvariantCulture), month = int.Parse(parts[1], CultureInfo.InvariantCulture),
            year = int.Parse(parts[2], CultureInfo.InvariantCulture);
        // A four-digit year can disambiguate a leap day before conversion to the chip's year.
        if (parts[2].Length == 4 && (year == 0 || (day == 29 && month == 2 && year % 100 == 0 && year % 400 != 0))) return null;
#if NETFRAMEWORK
        return FormattableString.Invariant($"{year % 100:00}{month:00}{day:00}");
#else
        return string.Create(CultureInfo.InvariantCulture, $"{year % 100:00}{month:00}{day:00}");
#endif
    }
}

/// <summary>The document's dates as printed on the card, day first.</summary>
public static class IdentityDates
{
    /// <summary>
    /// <paramref name="text"/> is YYYYMMDD (DG11) or YYMMDD (DG1, the printed rows). A six-digit birth date takes the most
    /// recent matching birthday that is not in the future; a six-digit expiry date is in this century. Anything else
    /// comes back unchanged.
    /// </summary>
#if NETFRAMEWORK
    public static string Printed(string text, bool expiry = false, string separator = ".", DateTime? today = null)
#else
    public static string Printed(string text, bool expiry = false, string separator = ".", DateOnly? today = null)
#endif
    {
        if (text.Length is not (6 or 8) || !text.All(char.IsAsciiDigit)) return text;
        string day = text[^2..], month = text[^4..^2], year = text[..^4];
        if (text.Length == 6 && expiry) year = "20" + year;
        else if (text.Length == 6)
        {
#if NETFRAMEWORK
            var now = today ?? DateTime.Today;
#else
            var now = today ?? DateOnly.FromDateTime(DateTime.Now);
#endif
            int yy = int.Parse(year, CultureInfo.InvariantCulture), mm = int.Parse(month, CultureInfo.InvariantCulture),
                dd = int.Parse(day, CultureInfo.InvariantCulture);
            var candidate = now.Year - now.Year % 100 + yy;
            if ((candidate, mm, dd).CompareTo((now.Year, now.Month, now.Day)) > 0) candidate -= 100;
            // A century year can have a leap day only when it is a multiple of 400.
            if (yy == 0 && mm == 2 && dd == 29) candidate -= candidate % 400;
            year = candidate.ToString("0000", CultureInfo.InvariantCulture);
        }
        return string.Join(separator, day, month, year);
    }
}
