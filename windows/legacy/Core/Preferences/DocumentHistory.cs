using System.Security;
using System.Security.Cryptography;
using System.Text;

namespace MoldSign.Core;

public sealed record DocumentEntry(Guid Id, string InputPath, string? OutputPath, string Format,
    string Outcome, DateTimeOffset Timestamp)
{
    internal string? FileIdentity { get; init; }
    public bool CanDelete => FileIdentity != null;
    public override string ToString() => $"{Format} · {Outcome}";
}

/// <summary>
/// Local activity and saved files have independent lifetimes, as in the WinUI ActivityLog.
/// The only on-disk representation is an atomic, current-user DPAPI envelope. Never pass
/// exception messages, card data or authorization details to the history.
/// </summary>
public sealed class DocumentHistory
{
    private const int MaxHistory = 100;
    private const int MaxSaved = 10000;
    private const int MaxBytes = 8 * 1024 * 1024;
    private static readonly object Gate = new();
    private readonly string? _folder;
    private readonly Func<byte[], byte[]> _protect;
    private readonly Func<byte[], byte[]> _unprotect;
    private readonly Snapshot? _memory;

    private sealed class Snapshot
    {
        internal readonly List<DocumentEntry> History = [];
        internal readonly List<DocumentEntry> Saved = [];
    }

    public DocumentHistory() : this(DefaultFolder(), data => Protect(data, true), data => Protect(data, false)) { }

    /// <summary>A preview never opens the user's store or acquires a file deletion capability.</summary>
    public static DocumentHistory InMemory() => new(memory: new Snapshot());

    private DocumentHistory(Snapshot memory) : this(null, data => data, data => data) => _memory = memory;

    internal DocumentHistory(string? folder, Func<byte[], byte[]> protect, Func<byte[], byte[]> unprotect)
    {
        _folder = string.IsNullOrWhiteSpace(folder) ? null : Path.GetFullPath(folder);
        _protect = protect;
        _unprotect = unprotect;
    }

    private static string? DefaultFolder()
    {
#if NETFRAMEWORK
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        if (!string.IsNullOrWhiteSpace(local)) return Path.Combine(local, "MoldSign", "Legacy", "Documents");
#endif
        return null;
    }

    private static byte[] Protect(byte[] data, bool seal)
    {
#if NETFRAMEWORK
        var purpose = Encoding.UTF8.GetBytes("eSemnBun legacy documents v1");
        return seal ? ProtectedData.Protect(data, purpose, DataProtectionScope.CurrentUser)
                    : ProtectedData.Unprotect(data, purpose, DataProtectionScope.CurrentUser);
#else
        throw new PlatformNotSupportedException();
#endif
    }

    // No free-text fields. In particular a failed verification cannot persist an error from
    // document parsing, cryptographic middleware or a remote service.
    private static string FormatName(string format) => format switch
    {
        "PAdES-T" or "XAdES-BES" or "XAdES-T" or "XAdES-C" or "PDF" or "XML" or "PAdES" or "XAdES" => format,
        _ => "Document"
    };

    private static string OutcomeName(string outcome) => outcome switch
    {
        "Semnat" or "Verificat" or "Valid" or "Nevalid" or "Invalid" or "Nedeterminat" or "Nesemnat" or
        "Eroare" or "Anulat" or "Semnare" or "Verificare" or "Fără semnături" => outcome,
        _ => "Operație"
    };

    /// <summary>Pass an output path only once a new signed file has been published.</summary>
    public bool Record(string inputPath, string? outputPath, string format, string outcome)
    {
        try
        {
            var input = FullPath(inputPath);
            var output = outputPath is null ? null : FullPath(outputPath);
            if (output != null && (string.Equals(input, output, StringComparison.OrdinalIgnoreCase) ||
                Path.GetExtension(output).ToLowerInvariant() is not (".pdf" or ".xml"))) return false;
            var entry = new DocumentEntry(Guid.NewGuid(), input, output, FormatName(format),
                OutcomeName(outcome), DateTimeOffset.UtcNow)
            {
                FileIdentity = _memory is null && output != null ? DocumentOutput.Identity(output) : null
            };
            return Change(state =>
            {
                if (output != null)
                {
                    state.Saved.RemoveAll(e => string.Equals(e.OutputPath, output, StringComparison.OrdinalIgnoreCase));
                    if (state.Saved.Count >= MaxSaved) return false;
                    // Keep the original path in bounded activity only. Clearing it must also
                    // discard the link from each saved output back to its source document.
                    state.Saved.Insert(0, entry with { InputPath = "" });
                }
                state.History.Insert(0, entry with { FileIdentity = null });
                if (state.History.Count > MaxHistory) state.History.RemoveAt(MaxHistory);
                return true;
            });
        }
        catch (Exception error) when (Unavailable(error)) { return false; }
    }

    public IReadOnlyList<DocumentEntry> Entries() => TryRead(false, out var result) ? result : [];
    /// <summary>Saved outputs carry no original input path, independent of the activity list.</summary>
    public IReadOnlyList<DocumentEntry> SavedOutputs() => TryRead(true, out var result) ? result : [];

    public bool RemoveHistory() => Change(state =>
    {
        state.History.Clear();
        return true;
    });

    /// <summary>Only a confirmed, previously recorded output is eligible, never a history input.</summary>
    public bool DeleteOutput(Guid id) => Change(state =>
    {
        var item = state.Saved.FirstOrDefault(entry => entry.Id == id);
        if (item?.OutputPath is not { } path || item.FileIdentity is not { } identity ||
            !DocumentOutput.Delete(path, identity)) return false;
        state.Saved.Remove(item);
        return true;
    });

    /// <summary>Remove an unavailable or moved file from the saved list without touching it.</summary>
    public bool ForgetOutput(Guid id) => Change(state => state.Saved.RemoveAll(entry => entry.Id == id) != 0);

    public bool TryRead(bool saved, out IReadOnlyList<DocumentEntry> result)
    {
        lock (Gate)
        {
            try
            {
                var state = _memory ?? Load();
                result = (saved ? state.Saved : state.History).ToArray();
                return true;
            }
            catch (Exception error) when (Unavailable(error)) { result = []; return false; }
        }
    }

    private bool Change(Func<Snapshot, bool> update)
    {
        lock (Gate)
        {
            try
            {
                if (_memory != null) return update(_memory);
                if (_folder is null) return false;
                Directory.CreateDirectory(_folder);
                RejectLink(_folder);
                // Multiple instances, including x86 and x64, share the same user store.
                using var writer = new FileStream(Path.Combine(_folder, "writer.lock"),
                    FileMode.OpenOrCreate, FileAccess.Write, FileShare.None);
                var state = Load();
                if (!update(state)) return false;
                Save(state);
                return true;
            }
            catch (Exception error) when (Unavailable(error)) { return false; }
        }
    }

    private Snapshot Load()
    {
        var state = new Snapshot();
        if (_folder is null) return state;
        var path = Path.Combine(_folder, "documents.v1");
        try
        {
            RejectLink(_folder);
            RejectLink(path);
        }
        catch (Exception error) when (error is FileNotFoundException or DirectoryNotFoundException) { return state; }
        using var input = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete);
        if (input.Length is 0 or > MaxBytes) throw new InvalidDataException();
        using var encrypted = new BinaryReader(input);
        var bytes = encrypted.ReadBytes((int)input.Length);
        if (bytes.Length != input.Length) throw new InvalidDataException();
        using var stream = new MemoryStream(_unprotect(bytes), writable: false);
        using var reader = new BinaryReader(stream, new UTF8Encoding(false, true));
        if (stream.Length > MaxBytes || reader.ReadInt32() != 1) throw new InvalidDataException();
        ReadEntries(state.History, MaxHistory);
        ReadEntries(state.Saved, MaxSaved);
        if (stream.Position != stream.Length) throw new InvalidDataException();
        return state;

        void ReadEntries(List<DocumentEntry> entries, int limit)
        {
            var count = reader.ReadInt32();
            if (count < 0 || count > limit) throw new InvalidDataException();
            for (int index = 0; index < count; index++)
            {
                var id = new Guid(reader.ReadBytes(16));
                var inputPath = entries == state.History ? FullPath(reader.ReadString()) : "";
                var outputPath = reader.ReadBoolean() ? FullPath(reader.ReadString()) : null;
                var entry = new DocumentEntry(id, inputPath, outputPath, FormatName(reader.ReadString()),
                    OutcomeName(reader.ReadString()), new DateTimeOffset(reader.ReadInt64(), TimeSpan.Zero))
                {
                    FileIdentity = reader.ReadBoolean() ? reader.ReadString() : null
                };
                if (entries == state.Saved && outputPath is null) throw new InvalidDataException();
                entries.Add(entry);
            }
        }
    }

    private void Save(Snapshot state)
    {
        using var stream = new MemoryStream();
        using var writer = new BinaryWriter(stream, new UTF8Encoding(false, true), leaveOpen: true);
        writer.Write(1);
        WriteEntries(state.History);
        WriteEntries(state.Saved);
        writer.Flush();
        var bytes = _protect(stream.ToArray());
        if (bytes.Length is 0 or > MaxBytes) throw new InvalidDataException();
        var path = Path.Combine(_folder!, "documents.v1");
        var temp = Path.Combine(_folder!, Path.GetRandomFileName());
        var created = false;
        try
        {
            using (var file = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
            {
                created = true;
                file.Write(bytes, 0, bytes.Length);
                file.Flush(flushToDisk: true);
            }
            if (File.Exists(path)) File.Replace(temp, path, null);
            else File.Move(temp, path);
            created = false;
        }
        finally { if (created) File.Delete(temp); }

        void WriteEntries(List<DocumentEntry> entries)
        {
            writer.Write(entries.Count);
            foreach (var entry in entries)
            {
                writer.Write(entry.Id.ToByteArray());
                if (entries == state.History) writer.Write(entry.InputPath);
                writer.Write(entry.OutputPath != null);
                if (entry.OutputPath != null) writer.Write(entry.OutputPath);
                writer.Write(entry.Format);
                writer.Write(entry.Outcome);
                writer.Write(entry.Timestamp.UtcDateTime.Ticks);
                writer.Write(entry.FileIdentity != null);
                if (entry.FileIdentity != null) writer.Write(entry.FileIdentity);
                if (stream.Length > MaxBytes) throw new InvalidDataException();
            }
        }
    }

    private static string FullPath(string path)
    {
        if (string.IsNullOrWhiteSpace(path) || path.Length > 4096 || path.Any(char.IsControl))
            throw new InvalidDataException();
        return Path.GetFullPath(path);
    }

    private static void RejectLink(string path)
    {
        if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) throw new IOException();
    }

    private static bool Unavailable(Exception error) => error is IOException or UnauthorizedAccessException
        or SecurityException or CryptographicException or ArgumentException or NotSupportedException
        or InvalidDataException or FormatException or OverflowException;
}
