using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Encodings.Web;
using System.Text.Json;

namespace MoldSign.Core.PhoneSigner;

/// <summary>
/// Phone signer (spec/phone-signer.md): a computer asks a paired phone for one card signature over one
/// DigestInfo. The PIN, the approval and the whole card conversation stay on the phone; the computer builds
/// the document, verifies the returned signature and adds a timestamp when required.
/// </summary>
public static class PhoneSignerContract
{
    public const int ProtocolVersion = 1;
    /// <summary>Largest plaintext message either side accepts.</summary>
    public const int MaxMessageBytes = 15 * 1024;
    /// <summary>Largest saved card preview (IDP v1): a 256 KiB portrait plus 1 KiB of fields and framing.</summary>
    public const int MaxPreviewBytes = 257 * 1024;
    /// <summary>Decoded bytes per preview message: 12 KiB of base64, with room for the envelope.</summary>
    public const int PreviewChunkBytes = 9 * 1024;
    /// <summary>Names shown on the phone's approval sheet: bounded so a request cannot grow without limit.</summary>
    public const int MaxDocuments = 50;
    /// <summary>Unicode scalars in one document name on the wire; longer names are shortened in the middle.</summary>
    public const int MaxDocumentNameLength = 64;
    /// <summary>Unicode scalars in a device name or an origin.</summary>
    public const int MaxNameLength = 200;
    /// <summary>Digits of the code the computer shows when a phone connects for the first time.</summary>
    public const int PairingCodeLength = 6;
    /// <summary>Wrong codes a computer accepts for one connection code before it must show a new one.</summary>
    public const int PairingCodeAttempts = 3;

    /// <summary>Lengths are counted in Unicode scalars so every port agrees on them.</summary>
    public static int ScalarCount(string text)
    {
        var count = 0;
        foreach (var _ in text.EnumerateRunes()) count++;
        return count;
    }

    /// <summary>A display name clipped to what the other side accepts, without control characters.</summary>
    public static string DisplayName(string name) => Join(Printable(name).Take(MaxNameLength));

    /// <summary>A document name for the approval sheet: the start and the end (with the extension) survive.</summary>
    public static string DocumentName(string name)
    {
        var scalars = Printable(name);
        if (scalars.Count == 0) return "-";
        if (scalars.Count <= MaxDocumentNameLength) return Join(scalars);
        const int tail = 23, head = MaxDocumentNameLength - tail - 1;
        return Join(scalars.Take(head)) + "…" + Join(scalars.Skip(scalars.Count - tail));
    }

    /// <summary>Device names are never empty on the wire.</summary>
    public static string DeviceName(string name)
    {
        var clipped = DisplayName(name).Trim();
        return clipped.Length == 0 ? "-" : clipped;
    }

    private static List<Rune> Printable(string text)
    {
        var scalars = new List<Rune>(text.Length);
        foreach (var rune in text.EnumerateRunes())
        {
            // Unicode categories Cc and Cf, the set the Swift reference removes.
            if (Rune.GetUnicodeCategory(rune) is not (UnicodeCategory.Control or UnicodeCategory.Format)) scalars.Add(rune);
        }
        return scalars;
    }

    private static string Join(IEnumerable<Rune> scalars)
    {
        var builder = new StringBuilder();
        foreach (var rune in scalars) builder.Append(rune.ToString());
        return builder.ToString();
    }
}

/// <summary>How long each step may take before the computer gives the link up.</summary>
/// <param name="Handshake">A stranger's phone must not hold the computer's attention: handshakes are short.</param>
/// <param name="PairingConfirmation">How long the computer waits for the owner to type the code on a new phone.</param>
/// <param name="Request">Approval, PIN and the card take the owner a while, but not forever.</param>
public sealed record PhoneSignerTimeouts(TimeSpan Handshake, TimeSpan PairingConfirmation, TimeSpan Request)
{
    public static PhoneSignerTimeouts Default { get; } =
        new(TimeSpan.FromSeconds(10), TimeSpan.FromSeconds(120), TimeSpan.FromSeconds(180));
}

/// <summary>Why a request ended without a signature.</summary>
public enum PhoneSignerFailureCode
{
    /// <summary>The owner refused the request on the phone.</summary>
    Declined,
    /// <summary>The owner or the computer cancelled a request that was already approved.</summary>
    Cancelled,
    /// <summary>The phone is in the middle of another card operation.</summary>
    Busy,
    /// <summary>The phone has no card identity selected, or its reader holds no card.</summary>
    NoCard,
    /// <summary>The presented card is not the one the request names. No PIN was sent.</summary>
    CardChanged,
    WrongPin,
    PinBlocked,
    /// <summary>The card answered with an error other than the PIN ones.</summary>
    CardError,
    /// <summary>The card moved away from the phone or the link ended. Never retried automatically.</summary>
    ConnectionLost,
    /// <summary>The request breaks the contract (digest form, batch bounds, unknown certificate).</summary>
    InvalidRequest,
    /// <summary>The phone speaks an older protocol.</summary>
    Unsupported,
    /// <summary>Pairing only: the code typed on the phone is not the one the computer shows.</summary>
    WrongCode,
}

/// <summary>A failure reported by the phone, or raised by the computer's end of the link.</summary>
public sealed class PhoneSignerException(PhoneSignerFailureCode code, int? attemptsLeft = null)
    : Exception($"Phone signer: {PhoneSignerWire.Name(code)}")
{
    public PhoneSignerFailureCode Code { get; } = code;

    /// <summary>
    /// Remaining PIN attempts reported by the card with <see cref="PhoneSignerFailureCode.WrongPin"/>; remaining
    /// tries of the connection code with <see cref="PhoneSignerFailureCode.WrongCode"/>.
    /// </summary>
    public int? AttemptsLeft { get; } = attemptsLeft;

    /// <summary>The same taxonomy the local card flows raise, so the app reuses its copy.</summary>
    public Exception ToCardError() => Code switch
    {
        PhoneSignerFailureCode.WrongPin =>
            new CardException(CardErrorKind.WrongPin, "Wrong PIN entered on the phone", remainingAttempts: AttemptsLeft),
        PhoneSignerFailureCode.PinBlocked => new CardException(CardErrorKind.PinBlocked, "The PIN of the phone's card is blocked"),
        PhoneSignerFailureCode.CardChanged => new CardException(CardErrorKind.CardChanged, "Another card was presented to the phone"),
        PhoneSignerFailureCode.Cancelled or PhoneSignerFailureCode.Declined =>
            new CardException(CardErrorKind.Cancelled, "Signing cancelled on the phone"),
        _ => this,
    };
}

/// <summary>Where the phone is with an approved request; the computer mirrors it as one status line.</summary>
public enum PhoneSignerStage
{
    /// <summary>The request is on the phone's screen, waiting for the owner.</summary>
    WaitingForApproval,
    /// <summary>Approved and the PIN is known; the phone now asks for the card.</summary>
    WaitingForCard,
    /// <summary>The card is answering.</summary>
    Signing,
}

internal static class PhoneSignerWire
{
    private static readonly (PhoneSignerFailureCode Code, string Name)[] s_codes =
    [
        (PhoneSignerFailureCode.Declined, "declined"), (PhoneSignerFailureCode.Cancelled, "cancelled"),
        (PhoneSignerFailureCode.Busy, "busy"), (PhoneSignerFailureCode.NoCard, "noCard"),
        (PhoneSignerFailureCode.CardChanged, "cardChanged"), (PhoneSignerFailureCode.WrongPin, "wrongPIN"),
        (PhoneSignerFailureCode.PinBlocked, "pinBlocked"), (PhoneSignerFailureCode.CardError, "cardError"),
        (PhoneSignerFailureCode.ConnectionLost, "connectionLost"), (PhoneSignerFailureCode.InvalidRequest, "invalidRequest"),
        (PhoneSignerFailureCode.Unsupported, "unsupported"), (PhoneSignerFailureCode.WrongCode, "wrongCode"),
    ];

    private static readonly (PhoneSignerStage Stage, string Name)[] s_stages =
    [
        (PhoneSignerStage.WaitingForApproval, "waitingForApproval"), (PhoneSignerStage.WaitingForCard, "waitingForCard"),
        (PhoneSignerStage.Signing, "signing"),
    ];

    public static string Name(PhoneSignerFailureCode code) => s_codes.First(entry => entry.Code == code).Name;

    public static PhoneSignerFailureCode? Code(string? name)
    {
        foreach (var entry in s_codes) if (entry.Name == name) return entry.Code;
        return null;
    }

    public static string Name(PhoneSignerStage stage) => s_stages.First(entry => entry.Stage == stage).Name;

    public static PhoneSignerStage? Stage(string? name)
    {
        foreach (var entry in s_stages) if (entry.Name == name) return entry.Stage;
        return null;
    }
}

public sealed class PhoneSignerSignRequest
{
    /// <summary>Unique per signature; the answer carries it back.</summary>
    public string Id { get; }
    /// <summary>Requests of one user action share a batch: one approval and one PIN entry, one card presentation each.</summary>
    public string Batch { get; }
    /// <summary>Position of this request in <see cref="Documents"/>.</summary>
    public int Index { get; }
    /// <summary>Display names of every document of the batch, identical in each of its requests.</summary>
    public IReadOnlyList<string> Documents { get; }
    /// <summary>Web origin when a portal asked through the browser bridge; null for the owner's own documents.</summary>
    public string? Origin { get; }
    /// <summary>Lowercase hex SHA-256 of the certificate the computer built the signature for.</summary>
    public string CertificateSha256 { get; }
    /// <summary>DigestInfo identifying the algorithm and exact digest. Only the forms <see cref="PhoneSignerDigestPolicy"/> accepts.</summary>
    public byte[] DigestInfo { get; }

    public PhoneSignerSignRequest(string batch, int index, IEnumerable<string> documents, string certificateSha256,
                                  byte[] digestInfo, string? id = null, string? origin = null)
    {
        Id = id ?? Guid.NewGuid().ToString("D").ToUpperInvariant();
        Batch = batch;
        Index = index;
        Documents = documents.Take(PhoneSignerContract.MaxDocuments).Select(PhoneSignerContract.DocumentName).ToArray();
        Origin = origin is null ? null : PhoneSignerContract.DisplayName(origin);
        CertificateSha256 = certificateSha256.ToLowerInvariant();
        DigestInfo = digestInfo;
    }

    /// <summary>Structural rules every phone enforces before showing anything.</summary>
    public bool IsWellFormed =>
        Id.Length > 0 && Encoding.UTF8.GetByteCount(Id) <= 64 && Batch.Length > 0 && Encoding.UTF8.GetByteCount(Batch) <= 64
        && Documents.Count is > 0 and <= PhoneSignerContract.MaxDocuments && Index >= 0 && Index < Documents.Count
        && Documents.All(name => name.Length > 0 && PhoneSignerContract.ScalarCount(name) <= PhoneSignerContract.MaxDocumentNameLength)
        && (Origin is null || PhoneSignerContract.ScalarCount(Origin) <= PhoneSignerContract.MaxNameLength)
        && CertificateSha256.Length == 64 && CertificateSha256.All(char.IsAsciiHexDigit)
        && (PhoneSignerDigestPolicy.Algorithm(DigestInfo) is not null
#if !LEGACY
            || (Origin is null && PhoneSignerDigestPolicy.IsCeiRequest(DigestInfo))
#endif
        );
}

/// <summary>A message that is not one JSON object of the contract, or is too large for a record.</summary>
public sealed class PhoneSignerMessageException(string reason) : Exception(reason);

/// <summary>One JSON object per record (§5). Every port reads the fields its <c>type</c> needs and ignores the rest.</summary>
public abstract record PhoneSignerMessage
{
    private PhoneSignerMessage() { }

    /// <summary>Computer → phone, first message of every session. Proves the computer's key and names it.</summary>
    public sealed record Hello(string Name, int Version, int? CeiSigning = null) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            if (CeiSigning is { } cei) json.WriteNumber("ceiSigning", cei);
            WriteText(json, "name", PhoneSignerContract.DeviceName(Name));
            json.WriteString("type", "hello");
            json.WriteNumber("version", Version);
        }
    }
    /// <summary>Phone → computer: the public certificate this phone signs with, or null when none is chosen.</summary>
    /// <param name="Certificate">The certificate's DER.</param>
    /// <param name="Name">The phone's name.</param>
    /// <param name="SupportsPreview">The phone can be asked for the saved preview of its card (§4.1).</param>
    /// <param name="Token">The USB token that holds the certificate; null: an identity card, or a phone too old to say.</param>
    /// <param name="SupportsHUB">The phone can authenticate locally for HUB MAI.</param>
    public sealed record Identity(byte[]? Certificate, string Name, bool SupportsPreview = false, TokenFamily? Token = null, bool SupportsHUB = false) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            if (Certificate is not null) json.WriteString("certificate", Convert.ToBase64String(Certificate));
            WriteText(json, "name", PhoneSignerContract.DeviceName(Name));
            if (SupportsHUB) json.WriteBoolean("supportsHUB", true);
            if (SupportsPreview) json.WriteBoolean("supportsPreview", true);
            if (Certificate is not null && Token is { } token) json.WriteString("token", token.Id());
            json.WriteString("type", "identity");
        }
    }
    public sealed record HubLogin(string Id) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            WriteText(json, "id", Id);
            json.WriteString("type", "hubLogin");
        }
    }
    public sealed record HubRedirect(string Id, string Destination) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            json.WriteString("destination", Destination);
            WriteText(json, "id", Id);
            json.WriteString("type", "hubRedirect");
        }
    }
    /// <summary>
    /// Computer → phone: ask its owner for the saved preview of the announced card. Separate from signing and
    /// pairing, which never request one.
    /// </summary>
    public sealed record PreviewRequest(string Id, string CertificateSha256) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            json.WriteString("certificateSHA256", CertificateSha256);
            WriteText(json, "id", Id);
            json.WriteString("type", "previewRequest");
        }
    }
    /// <summary>Phone → computer: the next bytes of an approved preview.</summary>
    public sealed record PreviewChunk(string Id, string CertificateSha256, long Offset, long Total, byte[] Bytes) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            json.WriteString("certificateSHA256", CertificateSha256);
            json.WriteString("chunk", Convert.ToBase64String(Bytes));
            WriteText(json, "id", Id);
            json.WriteNumber("offset", Offset);
            json.WriteNumber("total", Total);
            json.WriteString("type", "previewChunk");
        }
    }
    /// <summary>Computer → phone, pairing only: the computer now shows the connection code; ask the owner for it.</summary>
    public sealed record Pair(string Name) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            WriteText(json, "name", PhoneSignerContract.DeviceName(Name));
            json.WriteString("type", "pair");
        }
    }
    /// <summary>Phone → computer, pairing only: the code the owner typed.</summary>
    public sealed record PairingCode(string Code) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            json.WriteString("code", Code);
            json.WriteString("type", "pairCode");
        }
    }
    /// <summary>
    /// Pairing only. Computer → phone with the nonce: the code was right. Phone → computer without: the phone
    /// stored the computer.
    /// </summary>
    public sealed record Paired(byte[]? Nonce) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            if (Nonce is not null) json.WriteString("nonce", Convert.ToBase64String(Nonce));
            json.WriteString("type", "paired");
        }
    }
    public sealed record Sign(PhoneSignerSignRequest Request) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            WriteText(json, "batch", Request.Batch);
            json.WriteString("certificateSHA256", Request.CertificateSha256);
            json.WriteString("digestInfo", Convert.ToBase64String(Request.DigestInfo));
            json.WriteStartArray("documents");
            foreach (var name in Request.Documents) WriteText(json, name);
            json.WriteEndArray();
            WriteText(json, "id", Request.Id);
            json.WriteNumber("index", Request.Index);
            if (Request.Origin is not null) WriteText(json, "origin", Request.Origin);
            json.WriteString("type", "sign");
        }
    }
    public sealed record Progress(string Id, PhoneSignerStage Stage) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            WriteText(json, "id", Id);
            json.WriteString("stage", PhoneSignerWire.Name(Stage));
            json.WriteString("type", "progress");
        }
    }
    public sealed record Signature(string Id, byte[] Value, byte[] Certificate) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            json.WriteString("certificate", Convert.ToBase64String(Certificate));
            WriteText(json, "id", Id);
            json.WriteString("signature", Convert.ToBase64String(Value));
            json.WriteString("type", "signature");
        }
    }
    public sealed record Failure(string Id, PhoneSignerFailureCode Code, int? AttemptsLeft = null) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            if (AttemptsLeft is { } left) json.WriteNumber("attemptsLeft", left);
            json.WriteString("code", PhoneSignerWire.Name(Code));
            WriteText(json, "id", Id);
            json.WriteString("type", "failure");
        }
    }
    /// <summary>Computer → phone: stop the named request (the owner cancelled on the computer).</summary>
    public sealed record Cancel(string Id) : PhoneSignerMessage
    {
        private protected override void WriteFields(Utf8JsonWriter json)
        {
            WriteText(json, "id", Id);
            json.WriteString("type", "cancel");
        }
    }

    // Base64 stays compact: "+" and "/" are written as they are.
    private static readonly JsonWriterOptions s_options = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };

    /// <summary>
    /// A string as raw UTF-8 with only what JSON requires escaped. The platform writer spells every character
    /// outside the basic plane as twelve bytes, and a full batch of long names would no longer fit one record.
    /// </summary>
    private static void WriteText(Utf8JsonWriter json, string name, string value)
    {
        json.WritePropertyName(name);
        WriteText(json, value);
    }

    private static void WriteText(Utf8JsonWriter json, string value)
    {
        var text = new StringBuilder(value.Length + 2).Append('"');
        foreach (var rune in value.EnumerateRunes())
        {
            if (rune.Value == '"') text.Append("\\\"");
            else if (rune.Value == '\\') text.Append("\\\\");
            else if (rune.Value < 0x20) text.Append("\\u").Append(rune.Value.ToString("x4", CultureInfo.InvariantCulture));
            else text.Append(rune.ToString());
        }
        json.WriteRawValue(text.Append('"').ToString());
    }

    /// <summary>The message's own fields, keys in alphabetical order, as the Swift reference writes them.</summary>
    private protected abstract void WriteFields(Utf8JsonWriter json);

    public byte[] Encode()
    {
        using var buffer = new MemoryStream();
        using (var json = new Utf8JsonWriter(buffer, s_options))
        {
            json.WriteStartObject();
            WriteFields(json);
            json.WriteEndObject();
        }
        if (buffer.Length > PhoneSignerContract.MaxMessageBytes) throw new PhoneSignerMessageException("Message too large");
        return buffer.ToArray();
    }

    public static PhoneSignerMessage Decode(ReadOnlySpan<byte> data)
    {
        if (data.Length > PhoneSignerContract.MaxMessageBytes) throw new PhoneSignerMessageException("Message too large");
        try
        {
            using var document = JsonDocument.Parse(data.ToArray());
            return Decode(document.RootElement);
        }
        catch (Exception e) when (e is JsonException or InvalidOperationException or FormatException or ArgumentException)
        {
            throw new PhoneSignerMessageException("Malformed message");
        }
    }

    private static PhoneSignerMessage Decode(JsonElement wire)
    {
        if (wire.ValueKind != JsonValueKind.Object) throw new FormatException();

        // A field is either absent (or null) or of its one type; anything else spoils the whole message.
        JsonElement? Field(string name, JsonValueKind kind)
        {
            if (!wire.TryGetProperty(name, out var value) || value.ValueKind == JsonValueKind.Null) return null;
            return value.ValueKind == kind ? value : throw new FormatException();
        }
        string? OptionalString(string name) => Field(name, JsonValueKind.String)?.GetString();
        int? OptionalInt(string name) => Field(name, JsonValueKind.Number) is { } value
            ? value.TryGetInt32(out var number) ? number : throw new FormatException()
            : null;
        long? OptionalLong(string name) => Field(name, JsonValueKind.Number) is { } value
            ? value.TryGetInt64(out var number) ? number : throw new FormatException()
            : null;
        byte[]? OptionalBytes(string name)
        {
            if (OptionalString(name) is not { } text) return null;
            return text.Any(char.IsWhiteSpace) ? throw new FormatException() : Convert.FromBase64String(text);
        }
        byte[] Bytes(string name) => OptionalBytes(name) ?? throw new FormatException();
        string Text(string name)
        {
            var value = OptionalString(name);
            return value is { Length: > 0 } && PhoneSignerContract.ScalarCount(value) <= PhoneSignerContract.MaxNameLength
                ? value
                : throw new FormatException();
        }

        // Every known field is type-checked even when this message does not use it, like the reference decoder.
        var version = OptionalInt("version");
        var index = OptionalInt("index");
        var attemptsLeft = OptionalInt("attemptsLeft");
        foreach (var name in (string[])["name", "certificate", "id", "batch", "origin", "certificateSHA256", "digestInfo",
                                        "stage", "signature", "code", "nonce", "chunk", "token"]) _ = OptionalString(name);
        long? offset = OptionalLong("offset"), total = OptionalLong("total");
        var supportsPreview = wire.TryGetProperty("supportsPreview", out var flag) && flag.ValueKind switch
        {
            JsonValueKind.True => true,
            JsonValueKind.False or JsonValueKind.Null => false,
            _ => throw new FormatException(),
        };
        string[]? documents = null;
        if (Field("documents", JsonValueKind.Array) is { } list)
        {
            documents = list.EnumerateArray()
                .Select(entry => entry.ValueKind == JsonValueKind.String ? entry.GetString()! : throw new FormatException())
                .ToArray();
        }

        switch (OptionalString("type") ?? throw new FormatException())
        {
            case "hello":
                return new Hello(Text("name"), version ?? throw new FormatException(), OptionalInt("ceiSigning"));
            case "identity":
                var announced = OptionalBytes("certificate");
                // A family this version does not know reads like none: the certificate still signs.
                return new Identity(announced, Text("name"), supportsPreview, announced is null ? null : TokenFamilies.FromId(OptionalString("token")),
                    wire.TryGetProperty("supportsHUB", out var hub) && hub.ValueKind == JsonValueKind.True);
#if !LEGACY
            case "hubLogin" or "hubRedirect":
                var requestId = Text("id");
                if (!Guid.TryParseExact(requestId, "D", out _)) throw new FormatException();
                if (OptionalString("type") == "hubLogin") return new HubLogin(requestId);
                if (OptionalString("destination") is not { Length: <= 8192 } destination ||
                    !RomanianHub.IsDestination(destination)) throw new FormatException();
                return new HubRedirect(requestId, destination);
#endif
            case "previewRequest" or "previewChunk":
                var id = Text("id");
                if (Encoding.UTF8.GetByteCount(id) > 64 || OptionalString("certificateSHA256") is not { Length: 64 } card
                    || !card.All(char.IsAsciiHexDigitLower)) throw new FormatException();
                return OptionalString("type") == "previewRequest"
                    ? new PreviewRequest(id, card)
                    : new PreviewChunk(id, card, offset ?? throw new FormatException(), total ?? throw new FormatException(), Bytes("chunk"));
            case "pair":
                return new Pair(Text("name"));
            case "pairCode":
                var code = OptionalString("code");
                return code is { Length: PhoneSignerContract.PairingCodeLength } && code.All(char.IsAsciiDigit)
                    ? new PairingCode(code)
                    : throw new FormatException();
            case "paired":
                var nonce = OptionalBytes("nonce");
                return nonce is null or { Length: 16 } ? new Paired(nonce) : throw new FormatException();
            case "sign":
                if (index is null || documents is null || OptionalString("certificateSHA256") is not { } hash) throw new FormatException();
                var origin = OptionalString("origin");
                var request = new PhoneSignerSignRequest(Text("batch"), index.Value, documents, hash, Bytes("digestInfo"),
                                                         Text("id"), origin);
                // Clipping must not turn an oversized request into an acceptable one.
                return request.Documents.SequenceEqual(documents) && request.Origin == origin
                    ? new Sign(request)
                    : throw new FormatException();
            case "progress":
                return new Progress(Text("id"), PhoneSignerWire.Stage(OptionalString("stage")) ?? throw new FormatException());
            case "signature":
                return new Signature(Text("id"), Bytes("signature"), Bytes("certificate"));
            case "failure":
                // An unknown code from a newer peer still ends the request; it reads as a card error.
                return new Failure(Text("id"), PhoneSignerWire.Code(OptionalString("code")) ?? PhoneSignerFailureCode.CardError,
                                   attemptsLeft);
            case "cancel":
                return new Cancel(Text("id"));
            default:
                throw new FormatException();
        }
    }
}
