using System.Globalization;
using System.Numerics;
using System.Text;
using System.Text.Json.Nodes;
using MoldSign.Core;

namespace MoldSign.Desktop.Mcp;

/// <summary>Allowlisted PDF report fields for local clients. Never serialize the verifier's full display report.</summary>
internal static class AppMcpVerification
{
    private const int MaxSignatures = 100;
    private const int MaxNameScalars = 200;

    internal static JsonObject Describe(IReadOnlyList<VerificationReport> reports, string hash)
    {
        var signatures = new JsonArray();
        for (var i = 0; i < Math.Min(reports.Count, MaxSignatures); i++)
            signatures.Add(Signature(reports[i], i + 1));
        var fields = new JsonObject
        {
            ["status"] = Status(Validator.OverallVerdict(reports)),
            ["input_sha256"] = hash,
            ["signature_count"] = reports.Count.ToString(CultureInfo.InvariantCulture),
            ["mode"] = "offline",
            ["revocation_checked"] = false,
            ["timestamp_signature_checked"] = false,
            ["signatures"] = signatures,
        };
        if (reports.Count > MaxSignatures) fields["signatures_truncated"] = true;
        return fields;
    }

    private static string Status(Verdict? verdict) => verdict switch
    {
        Verdict.Valid => "valid",
        Verdict.Invalid => "invalid",
        Verdict.Indeterminate => "unconfirmed",
        _ => "no_recognized_signature",
    };

    private static JsonObject Signature(VerificationReport report, int index)
    {
        var entry = new JsonObject
        {
            ["index"] = index,
            ["kind"] = report.Kind,
            ["status"] = Status(report.Verdict),
            ["content_intact"] = report.ContentIntact,
            ["signature_valid"] = report.SignatureValid,
            ["chain_trusted"] = report.ChainTrusted,
        };
        if (report.Level.Length > 0) entry["level"] = report.Level;
        // Signer can fall back to another subject field when the CN is missing.
        if (DisplayName(report.CertificateDetails.GetValueOrDefault("Subject · Name")) is { } signer)
            entry["signer_name"] = signer;
        if (Time(report.SigningTime) is { } signing) entry["signing_time"] = signing;
        if (Time(report.TimestampTime) is { } timestamp) entry["timestamp_time"] = timestamp;
        if (Certificate(report) is { Count: > 0 } certificate) entry["certificate"] = certificate;
        return entry;
    }

    private static JsonObject Certificate(VerificationReport report)
    {
        var details = report.CertificateDetails;
        var certificate = new JsonObject();
        if (DisplayName(details.GetValueOrDefault("Issuer · Name")) is { } issuer) certificate["issuer"] = issuer;
        // Serial numbers in the display dictionary are big-endian hex. Bound nonstandard values before conversion.
        if (details.GetValueOrDefault("Serial number") is { Length: > 0 and <= 256 } serial &&
            serial.Length % 2 == 0 && serial.All(char.IsAsciiHexDigit))
#if NETFRAMEWORK
            certificate["serial_number"] = new BigInteger([.. Enumerable.Reverse(Convert.FromHexString(serial)), (byte)0])
#else
            certificate["serial_number"] = new BigInteger(Convert.FromHexString(serial), isUnsigned: true, isBigEndian: true)
#endif
                .ToString(CultureInfo.InvariantCulture);
        if (details.GetValueOrDefault("SHA-256 fingerprint") is { Length: 64 } hash && hash.All(char.IsAsciiHexDigit))
            certificate["sha256"] = hash.ToUpperInvariant();
        if (report.CertificateNotBefore is { } start) certificate["valid_from"] = Utc(start);
        if (report.CertificateNotAfter is { } end) certificate["valid_until"] = Utc(end);
        return certificate;
    }

    private static string Utc(DateTimeOffset instant) =>
        instant.UtcDateTime.ToString("yyyy-MM-dd'T'HH:mm:ss'Z'", CultureInfo.InvariantCulture);

    private static string? Time(string? value) =>
        DateTimeOffset.TryParseExact(value, "O", CultureInfo.InvariantCulture, DateTimeStyles.None, out var time) ? Utc(time) : null;

    private static string? DisplayName(string? value)
    {
        if (string.IsNullOrWhiteSpace(value)) return null;
        var name = new StringBuilder();
        var digits = 0;
        var count = 0;
        foreach (var rune in value!.EnumerateRunes())
        {
            if (Rune.GetUnicodeCategory(rune) is UnicodeCategory.Control or UnicodeCategory.Format or
                UnicodeCategory.LineSeparator or UnicodeCategory.ParagraphSeparator || AppMcpText.IsIgnorable(rune)) continue;
            if (count == 0 && Rune.IsWhiteSpace(rune)) continue;
            // Decline encoded attribute fallbacks, joined CNs, DNs, email addresses and embedded personal numbers.
            if (rune.Value is '#' or ';' or '=' or '@') return null;
            digits = Rune.IsDigit(rune) ? digits + 1 : 0;
            if (digits >= 13) return null;
            if (count++ < MaxNameScalars) name.Append(rune.ToString());
        }
        return name.Length == 0 ? null : name.ToString().TrimEnd();
    }
}
