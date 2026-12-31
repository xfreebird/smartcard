namespace MoldSign.Core;

/// <summary>What Sign shows about the signatures a PDF already has. The verdicts are the validator's own.</summary>
public static class ExistingSigners
{
    public const int ShownAtFirst = 3;

    public static Verdict Status(VerificationReport report)
    {
        ArgumentNullException.ThrowIfNull(report);
#if LEGACY
        if (report.VerificationIncomplete) return Verdict.Indeterminate;
#endif
        return report.Verdict;
    }

    /// <summary>The rows before "Show all": every signature with a problem, then the newest, in document order.</summary>
    public static IReadOnlyList<int> Visible(IReadOnlyList<VerificationReport> reports, bool all)
    {
        ArgumentNullException.ThrowIfNull(reports);
        var every = Enumerable.Range(0, reports.Count).ToArray();
        if (all || reports.Count <= ShownAtFirst) return every;
        var problems = every.Where(index => Status(reports[index]) != Verdict.Valid).ToArray();
        var newest = Enumerable.Reverse(every).Except(problems).Take(Math.Max(0, ShownAtFirst - problems.Length));
        return problems.Concat(newest).OrderBy(index => index).ToArray();
    }

    /// <summary>
    /// The person about to sign has a valid signature here: the same personal number or the same certificate, never
    /// the same name.
    /// </summary>
    public static bool Includes(byte[]? signer, IReadOnlyList<VerificationReport> reports)
    {
        ArgumentNullException.ThrowIfNull(reports);
        if (signer is not { Length: > 0 }) return false;
        var valid = reports.Where(report => Status(report) == Verdict.Valid).ToArray();
        if (valid.Length == 0) return false;
        VerificationReport self;
        try { self = Validator.Describe(signer); }
        catch (Exception error) when (error is System.Security.Cryptography.CryptographicException or System.Formats.Asn1.AsnContentException or ArgumentException) { return false; }
        return valid.Any(report => self.SignerIDNP is { } person && person == report.SignerIDNP ||
            string.Equals(report.CertificateSha256, self.CertificateSha256, StringComparison.OrdinalIgnoreCase));
    }

    public static string? Name(VerificationReport report) =>
        string.IsNullOrWhiteSpace(report.Signer) || report.Signer == "?" ? null : report.Signer;

    /// <summary>The company without the IDNO that MDQSign appends to it.</summary>
    public static string? Company(VerificationReport report) =>
        report.CertificateDetails.TryGetValue("Subject · Organization", out var company) &&
        CertificateOrganization.Display(company) is { Length: > 0 } name ? name : null;

    /// <summary>The time of a timestamp that belongs to this signature, else the signer's own.</summary>
    public static string Time(VerificationReport report) =>
        report is { TimestampImprintValid: true, TimestampTime: { } time } ? time : report.SigningTime;
}
