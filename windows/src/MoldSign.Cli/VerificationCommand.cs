using MoldSign.Core;

namespace MoldSign.Cli;

/// <summary>Offline verification. The CLI never supplies a URL or an arbitrary path from the XML to the filesystem.</summary>
internal static class VerificationCommand
{
    private const int MaximumBytes = 64 * 1024 * 1024;

    // Reuse the desktop app's bounded, no-reparse-point file access. The command owns the directory selection.
    internal static byte[] ReadFile(string file, int limit = MaximumBytes)
    {
        var full = Path.GetFullPath(file);
        using var directory = new McpTrustedRoot(Path.GetDirectoryName(full) ?? throw new IOException());
        return directory.Read(Path.GetFileName(full), limit);
    }

    private static IReadOnlyList<VerificationReport> ValidateXml(byte[] xml, string directory)
    {
        var files = new Dictionary<string, byte[]>(StringComparer.Ordinal);
        var initial = Validator.ValidateXades(xml, files);
        var names = initial.Where(r => r.SignatureValid).SelectMany(r => r.MissingDetachedReferences)
            .Distinct(StringComparer.Ordinal).Take(33).ToArray();
        if (names.Length == 0) return initial;
        if (names.Length > 32) throw new IOException("Too many detached references.");
        var remaining = MaximumBytes - xml.Length;
        using var root = new McpTrustedRoot(Path.GetFullPath(directory));
        foreach (var name in names)
        {
            // One local filename only, never a device, stream, directory or link.
            if (name is "" or "." or ".." || name.Contains('/') || name.Contains('\\') || name.Contains(':')) continue;
            try
            {
                var bytes = root.Read(name, remaining);
                files.Add(name, bytes);
                remaining -= bytes.Length;
            }
            catch (McpException e) when (e.Code == "PATH_DENIED") { /* Report missing originals as incomplete. */ }
        }
        return files.Count == 0 ? initial : Validator.ValidateXades(xml, files);
    }

    internal static int Run(CliHost host, IReadOnlyList<string> args, bool json)
    {
        int Fail(string code, string message)
        {
            if (json) CliApp.WriteJsonError(host, code, message);
            host.Error.WriteLine($"error: {message}");
            return ExitCodes.UsageOrUnexpected;
        }
        if (args.Count is < 1 or > 2 || json && args.Any(a => a.StartsWith('-')))
            return Fail("INVALID_ARGUMENT", "Use esemnbun verify [--json] <file.pdf|signature.xml> [documents_directory].");
        var extension = Path.GetExtension(args[0]).ToLowerInvariant();
        if (extension is not (".pdf" or ".xml"))
            return Fail("UNSUPPORTED", "Verification accepts PDF and XML files.");
        if (extension == ".pdf" && args.Count != 1)
            return Fail("INVALID_ARGUMENT", "A documents directory is only used with XML signatures.");
        IReadOnlyList<VerificationReport> reports;
        try
        {
            var bytes = ReadFile(args[0]);
            reports = extension == ".pdf" ? Validator.ValidatePdf(bytes) :
                ValidateXml(bytes, args.Count == 2 ? args[1] : Directory.GetCurrentDirectory());
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException or McpException or NotSupportedException)
        {
            return Fail("INPUT_UNREADABLE", "The input could not be read as a regular local file within the size limit.");
        }
        var invalid = reports.Any(r => !r.SignatureValid || r.TimestampImprintValid == false ||
            !r.ContentIntact && r.MissingDetachedReferences.Count == 0);
        var status = reports.Count == 0 ? "no_recognized_signature" : invalid ? "invalid" :
            reports.Any(r => r.MissingDetachedReferences.Count != 0) ? "incomplete" :
            reports.All(r => r.ChainTrusted) ? "valid" : "unconfirmed";
        if (json) CliApp.WriteJson(host, writer =>
        {
            writer.WriteBoolean("ok", true);
            writer.WriteStartObject("data");
            writer.WriteString("status", status);
            writer.WriteString("mode", "offline");
            writer.WriteBoolean("revocationChecked", false);
            writer.WriteNumber("signatureCount", reports.Count);
            writer.WriteStartArray("signatures");
            for (var i = 0; i < reports.Count; i++)
            {
                var report = reports[i];
                writer.WriteStartObject();
                writer.WriteNumber("index", i + 1);
                writer.WriteString("kind", report.Kind);
                writer.WriteString("level", report.Level);
                writer.WriteBoolean("contentIntact", report.ContentIntact);
                writer.WriteBoolean("signatureValid", report.SignatureValid);
                writer.WriteBoolean("chainTrusted", report.ChainTrusted);
                writer.WriteNumber("missingDocumentCount", report.MissingDetachedReferences.Count);
                writer.WriteEndObject();
            }
            writer.WriteEndArray();
            writer.WriteEndObject();
        });
        else
        {
            host.Out.WriteLine(reports.Count == 0 ? "No signatures found." : $"Offline verification: {status}. Revocation was not checked.");
            foreach (var report in reports)
            {
                host.Out.WriteLine($"{report.Kind} {report.Level} — {report.Signer}");
                host.Out.WriteLine($"Content intact: {report.ContentIntact}. Signature valid: {report.SignatureValid}. Trusted chain: {report.ChainTrusted}.");
                if (report.MissingDetachedReferences.Count != 0)
                    host.Out.WriteLine($"Missing documents: {report.MissingDetachedReferences.Count}.");
            }
        }
        return status is "valid" or "unconfirmed" ? ExitCodes.Success : ExitCodes.VerifyInvalid;
    }
}
