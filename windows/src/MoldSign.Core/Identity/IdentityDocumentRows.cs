using System.Text;

namespace MoldSign.Core;

/// <summary>What an explicit chip read needs. In memory only; <see cref="ToString"/> says nothing about the holder.</summary>
/// <param name="DocumentNumber">One to nine characters, without padding.</param>
/// <param name="BirthDate">YYMMDD.</param>
/// <param name="ExpiryDate">YYMMDD.</param>
/// <param name="HolderId">The personal number printed in the scanned rows; null for manual entry.</param>
public sealed record IdentityDocumentFields(string DocumentNumber, string BirthDate, string ExpiryDate, string? HolderId = null)
{
    public override string ToString() => "IdentityDocumentFields(<redacted>)";

    /// <summary>
    /// The access fields of a saved copy, for reading its card again. The caller has already opened the copy with
    /// this exact certificate. Null when it belongs to another holder or issuer, or its number is not a standard one.
    /// </summary>
    public static IdentityDocumentFields? From(IdentityDocument document, ReadOnlyMemory<byte> certificateDer) =>
        document.IssuingState == "MDA" && (document.PersonalNumber is null || document.MatchesSigningCertificate(certificateDer))
        && certificateDer.Length is >= 1 and <= 4096
        && TravelDocumentReader.ValidInput(document.DocumentNumber, document.BirthDate, document.ExpiryDate)
            ? new IdentityDocumentFields(document.DocumentNumber, document.BirthDate, document.ExpiryDate)
            : null;
}

public enum IdentityRowsFailure { UnreadableRows, AmbiguousRows }

public sealed class IdentityRowsException(IdentityRowsFailure failure) : Exception(failure.ToString())
{
    public IdentityRowsFailure Failure { get; } = failure;
}

/// <summary>
/// Validates the machine-readable lines of a Moldovan TD1 card before offering the transcription for review.
/// Device-specific recognition stays in the apps, which pass in the text they recognized.
/// </summary>
public static class IdentityDocumentRows
{
#if !LEGACY
    /// <summary>One distinct printed CAN. Other numbers and ambiguous scans require manual entry.</summary>
    public static string? AccessNumber(IEnumerable<string> candidates)
    {
        string? match = null;
        foreach (var candidate in candidates)
        {
            var text = candidate.Trim();
            var value = text.StartsWith("CAN ", StringComparison.Ordinal) ? text[4..] : text;
            if (!RomanianCEIProfile.AcceptsCan(value)) continue;
            if (match is not null && match != value) return null;
            match = value;
        }
        return match;
    }
#endif

    private const int MaxRows = 128;

    /// <param name="rows">Per recognized row, up to four readings, best first.</param>
    /// <param name="fast">
    /// The text comes from a fast character recognizer, which can return a letter for the final, numeric-only composite
    /// check digit. That glyph alone is normalized: document data is never repaired, no missing character is filled in
    /// and no digit is supplied from the checksum.
    /// </param>
    /// <exception cref="IdentityRowsException"/>
    public static IdentityDocumentFields Fields(IReadOnlyList<IReadOnlyList<string>> rows, bool fast = false,
                                                CancellationToken cancellation = default)
    {
        static IdentityRowsException Unreadable() => new(IdentityRowsFailure.UnreadableRows);
        if (rows.Count > MaxRows) throw Unreadable();
        List<(int Row, byte[] Bytes)> upper = [], middle = [];
        for (var row = 0; row < rows.Count; row++)
        {
            if (rows[row].Count > 4) throw Unreadable();
            foreach (var reading in rows[row])
            {
                if (reading.Length > 64 || !Ascii.IsValid(reading)) continue;
                var bytes = Encoding.ASCII.GetBytes(reading.ToUpperInvariant().Replace(" ", "", StringComparison.Ordinal));
                if (bytes.Length != 30 || !bytes.All(b => b == '<' || char.IsAsciiLetterUpper((char)b) || char.IsAsciiDigit((char)b))) continue;
                if ((bytes.AsSpan().StartsWith("IDMDA"u8) || bytes.AsSpan().StartsWith("I<MDA"u8))
                    && Digits(bytes, 15, 28) && Checked(bytes, 5, 14)) upper.Add((row, bytes));
                else if (bytes.AsSpan(15, 3).SequenceEqual("MDA"u8) && bytes[7] is (byte)'F' or (byte)'M' or (byte)'<'
                         && Digits(bytes, 0, 6) && Digits(bytes, 8, 14) && Checked(bytes, 0, 6) && Checked(bytes, 8, 14)) middle.Add((row, bytes));
            }
        }
        if (upper.Count > 16 || middle.Count > 16) throw Unreadable();
        IdentityDocumentFields? unique = null;
        foreach (var (i, a) in upper)
        {
            foreach (var (j, b) in middle)
            {
                if (i == j) continue;
                cancellation.ThrowIfCancellationRequested();
                byte[] composite = [.. a.AsSpan(5, 25), .. b.AsSpan(0, 7), .. b.AsSpan(8, 7), .. b.AsSpan(18, 11)];
                if (IdentityDocument.Check(composite) != (fast ? CompositeDigit(b[29]) : b[29])) continue;
                // Strip right padding only after the checks over the exact printed field.
                var result = new IdentityDocumentFields(Encoding.ASCII.GetString(a, 5, 9).TrimEnd('<'), Encoding.ASCII.GetString(b, 0, 6),
                                                        Encoding.ASCII.GetString(b, 8, 6), Encoding.ASCII.GetString(a, 15, 13));
                if (!TravelDocumentReader.ValidInput(result.DocumentNumber, result.BirthDate, result.ExpiryDate)) continue;
                if (unique is not null && unique != result) throw new IdentityRowsException(IdentityRowsFailure.AmbiguousRows);
                unique = result;
            }
        }
        return unique ?? throw Unreadable();
    }

    private static bool Digits(byte[] bytes, int start, int end) => !bytes.AsSpan(start, end - start).ContainsAnyExceptInRange((byte)'0', (byte)'9');

    private static bool Checked(byte[] bytes, int start, int end) => IdentityDocument.Check(bytes.AsSpan(start, end - start)) == bytes[end];

    private static byte CompositeDigit(byte glyph) => glyph switch
    {
        (byte)'O' => (byte)'0',
        (byte)'I' => (byte)'1',
        (byte)'Z' => (byte)'2',
        (byte)'S' => (byte)'5',
        (byte)'B' => (byte)'8',
        _ => glyph,
    };
}
