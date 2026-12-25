using System.Globalization;
using MoldSign.Core;
using MoldSign.Core.Protection;

namespace MoldSign.Cli;

/// <summary>One explicit travel-document read. No signing session, saved credentials, PIN or automatic retry.</summary>
internal static class IdentityCommand
{
    private static DateOnly Date(string line)
    {
        if (!DateOnly.TryParseExact(line, "dd MM yyyy", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)
            || date.Year < 1900) throw new UsageException("Use a valid DD MM YYYY date for birth and expiry.");
        return date;
    }

    public static int Run(CliHost host, CliOptions options)
    {
        if (options.PhotoOut is { } output && Path.Exists(output)) throw new UsageException("Choose a new photo file.");
        var redirected = host.IsInputRedirected();
        if (redirected && !options.MrzStdin || !redirected && options.Mode == CliMode.Silent)
            throw new UsageException("Use --mrz-stdin to pipe three lines on standard input.");
        string Field(string prompt)
        {
            // Even with --mrz-stdin, never echo document data typed directly in a console.
            var value = redirected ? host.In.ReadLine() : host.PromptHidden(prompt);
            if (value is not { Length: > 0 and <= 32 })
                throw new UsageException("Provide document number, birth date and expiry on separate lines.");
            return value.Trim();
        }
        var number = Field("Document number: ").ToUpperInvariant();
        var birth = Date(Field("Date of birth (DD MM YYYY): "));
        var expiry = Date(Field("Document expiry (DD MM YYYY): "));
        var birthCode = birth.ToString("yyMMdd", CultureInfo.InvariantCulture);
        var expiryCode = expiry.ToString("yyMMdd", CultureInfo.InvariantCulture);
        if (!TravelDocumentReader.ValidInput(number, birthCode, expiryCode))
            throw new UsageException("Check the document number and both dates.");
        IdentityDocument document;
        try
        {
            using var card = host.Cards.ConnectIdentity(options.Reader);
            if (TokenRecognizer.Family(card.Atr) is not null)
                throw new UsageException("USB signing tokens do not contain eID travel documents.");
            document = TravelDocumentReader.Read(card, number, birthCode, expiryCode);
        }
        catch (TravelDocumentException e)
        {
            throw new UsageException(e.Failure == TravelDocumentFailure.IntegrityFailed
                ? "Chip integrity check failed. No details or photo were exported."
                : "The chip could not be read. Check the card and printed details.");
        }
        if (options.PhotoOut is { } path) ProtectedFileIO.SaveNew(path, document.Portrait.ToArray());
        void Show(string label, string? value)
        {
            if (!string.IsNullOrWhiteSpace(value)) host.Out.WriteLine($"{label}: {value}");
        }
        if (DateOnly.TryParseExact(document.FullBirthDate, "yyyyMMdd", CultureInfo.InvariantCulture,
            DateTimeStyles.None, out var fullBirth)) birth = fullBirth;
        Show("Surname", document.Surname);
        Show("Given names", document.GivenNames);
        Show("Document number", document.DocumentNumber);
        Show("Personal number", document.PersonalNumber);
        Show("Date of birth", birth.ToString("dd MM yyyy", CultureInfo.InvariantCulture));
        Show("Document expiry", expiry.ToString("dd MM yyyy", CultureInfo.InvariantCulture));
        Show("Sex", document.Sex);
        Show("Nationality", document.Nationality);
        Show("Issuing country", document.IssuingState);
        Show("Place of birth", document.BirthPlace);
        Show("Address", document.Address);
        if (options.PhotoOut != null) host.Out.WriteLine("Photo saved in the original chip format.");
        return ExitCodes.Success;
    }
}
