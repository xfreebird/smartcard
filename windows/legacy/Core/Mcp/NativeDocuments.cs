namespace MoldSign.Desktop.Mcp;

// The native desktop bridge has its own folder grant. These internal helpers give
// it the same handle checks, without adding any MCP tool or extending ReadPdf.
public sealed partial class AppMcpFolder
{
    internal byte[] ReadDocument(string name, int remaining = InputLimit)
    {
        if (!IsDocumentName(name)) throw new IOException("Invalid document name.");
        using var stream = OpenInput(name, strict: true);
        var length = stream.Length;
        if (length is <= 0 or > InputLimit || length > remaining) throw new IOException("Invalid document size.");
        var bytes = new byte[length];
        stream.ReadExactly(bytes);
        if (stream.Length != length) throw new IOException("The document changed.");
        return bytes;
    }

    internal string SaveSignedDocument(byte[] signed, string originalName, Guid id, bool pdf)
    {
        if (!IsDocumentName(originalName) || signed.Length == 0) throw new IOException("Invalid output.");
        var output = pdf ? SaveOutput(signed, originalName, id) :
            Publish(signed, System.IO.Path.GetFileNameWithoutExtension(originalName), $"-semnat-{id.ToString("D").ToUpperInvariant()}.xml");
        return VerifiedPath(output) ?? throw new IOException("The output changed.");
    }
}
