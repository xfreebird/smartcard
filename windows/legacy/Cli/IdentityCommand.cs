using System.Globalization;
using MoldSign.Core;
using MoldSign.Core.Protection;

namespace MoldSign.Cli;

/// <summary>One explicit travel-document read. No signing session, saved credentials, PIN or automatic retry.</summary>
internal static class IdentityCommand
{
    private static string DateCode(string line)
    {
        if (!DateTime.TryParseExact(line, "dd MM yyyy", CultureInfo.InvariantCulture, DateTimeStyles.None, out var date)
            || date.Year < 1900) throw new UsageException("Use a valid DD MM YYYY date for birth and expiry.");
        return date.ToString("yyMMdd", CultureInfo.InvariantCulture);
    }

    public static int Run(CliHost host, CliOptions options)
    {
        if (options.PhotoOut is { } output) CliApp.CheckOutput(output);
        var redirected = host.IsInputRedirected();
        if (redirected && !options.MrzStdin || !redirected && options.Mode == CliMode.Silent)
            throw new UsageException("Use --mrz-stdin to pipe three lines on standard input.");
        string Field(string prompt)
        {
            // Even with --mrz-stdin, never echo document data typed directly in a console.
            var value = redirected ? PinSource.ReadLine(host.In, 32) : host.PromptHidden(prompt);
            if (value is not { Length: > 0 and <= 32 })
                throw new UsageException("Provide document number, birth date and expiry on separate lines.");
            return value.Trim();
        }
        var number = Field("Document number: ");
        if (number.Any(c => c > 0x7f)) throw new UsageException("Check the printed document number.");
        number = number.ToUpperInvariant();
        var birthCode = DateCode(Field("Date of birth (DD MM YYYY): "));
        var expiryCode = DateCode(Field("Document expiry (DD MM YYYY): "));
        if (!TravelDocumentReader.ValidInput(number, birthCode, expiryCode))
            throw new UsageException("Check the document number and both dates.");
        // Do not send printed-field authentication to the first of several cards.
        // The connector receives an exact name even when only one card is present.
        var readers = host.Cards.ListReaders(withoutConnecting: true);
        if (options.Reader == null && readers.Count(item => item.CardPresent) > 1)
            throw new UsageException("Several cards are inserted. Choose one with --reader NAME.");
        var reader = CliApp.ResolveReader(readers, options.Reader, exact: true);
        IdentityDocument document;
        try
        {
            document = LegacySigningService.ReadCliIdentity(host.Cards.ConnectIdentity, reader,
                options.SigningCertificate, number, birthCode, expiryCode);
        }
        catch (TravelDocumentException e)
        {
            throw new UsageException(e.Failure switch
            {
                TravelDocumentFailure.ReaderBusy => "Another program is using the reader.",
                TravelDocumentFailure.WrongCard => "The card, certificate or holder does not match.",
                TravelDocumentFailure.ConnectionLost => "The reader connection ended or the card did not respond.",
                TravelDocumentFailure.IntegrityFailed => "Chip integrity check failed. No details or photo were exported.",
                _ => "The chip could not be read. Check the card and printed details."
            });
        }
        if (options.PhotoOut is { } path)
        {
            var portrait = document.Portrait.ToArray();
            try { ProtectedFileIO.SaveNew(path, portrait); }
            finally { Array.Clear(portrait, 0, portrait.Length); }
        }
        void Show(string label, string? value)
        {
            if (!string.IsNullOrWhiteSpace(value)) host.Out.WriteLine($"{label}: {value}");
        }
        Show("Surname", document.Surname);
        Show("Given names", document.GivenNames);
        Show("Document number", document.DocumentNumber);
        Show("Personal number", document.PersonalNumber);
        // DG1 and BAC use two-digit years. Only DG11 can supply the birth century.
        if (DateTime.TryParseExact(document.FullBirthDate, "yyyyMMdd", CultureInfo.InvariantCulture,
            DateTimeStyles.None, out var fullBirth))
            Show("Date of birth", fullBirth.ToString("dd MM yyyy", CultureInfo.InvariantCulture));
        else
            Show("Date of birth (YYMMDD)", document.BirthDate);
        Show("Document expiry (YYMMDD)", document.ExpiryDate);
        Show("Sex", document.Sex);
        Show("Nationality", document.Nationality);
        Show("Issuing country", document.IssuingState);
        Show("Place of birth", document.BirthPlace);
        Show("Address", document.Address);
        if (options.PhotoOut != null) host.Out.WriteLine("Photo saved in the original chip format.");
        return ExitCodes.Success;
    }
}
