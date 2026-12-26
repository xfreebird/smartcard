namespace MoldSign.Core;

/// <summary>Offline verification. The caller supplies every file, including detached XAdES inputs.</summary>
public static class LegacyVerification
{
    public static IReadOnlyList<VerificationReport> VerifyFile(string path, IReadOnlyList<string>? referencedFiles = null)
    {
        var bytes = ReadFile(path);
        if (string.Equals(Path.GetExtension(path), ".pdf", StringComparison.OrdinalIgnoreCase))
            return Validator.ValidatePdf(bytes);

        // An XML URI must never trigger a file or network access. Match only basenames the user supplied.
        var references = new Dictionary<string, byte[]>(StringComparer.Ordinal);
        var remaining = DocumentRegex.MaximumDocumentBytes - bytes.Length;
        foreach (var file in referencedFiles ?? [])
        {
            var name = Path.GetFileName(file);
            if (string.IsNullOrEmpty(name) || references.ContainsKey(name))
                throw new CardException(CardErrorKind.Format, "Detached document names must be unique.");
            var data = ReadFile(file, remaining);
            references.Add(name, data);
            remaining -= data.Length;
        }
        return Validator.ValidateXades(bytes, references);
    }

    /// <summary>Capture a bounded snapshot for the stamp editor or verifier.</summary>
    public static byte[] ReadFile(string path) => ReadFile(path, DocumentRegex.MaximumDocumentBytes);

    private static byte[] ReadFile(string path, int limit)
    {
        using var source = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
        var length = source.Length;
        if (length > limit)
            throw new CardException(CardErrorKind.Format, "Document exceeds safe processing limits.");
        var bytes = new byte[checked((int)length)];
        for (var offset = 0; offset < bytes.Length;)
        {
            var read = source.Read(bytes, offset, bytes.Length - offset);
            if (read == 0) throw new EndOfStreamException();
            offset += read;
        }
        if (source.ReadByte() != -1) throw new IOException("Document changed while reading.");
        return bytes;
    }
}
