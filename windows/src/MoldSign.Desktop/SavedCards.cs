using System.Formats.Asn1;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using MoldSign.Core;

namespace MoldSign.Desktop;

/// <summary>
/// A card this computer knows. <see cref="Id"/> is the SHA-1 of its signing certificate, the name its PIN has always
/// been saved under; <see cref="CertificateDer"/> is null for a card known only by a PIN or details that an earlier
/// version saved, until the card is read again.
/// </summary>
public sealed record SavedCard(string Id, byte[]? CertificateDer, bool HasPin, bool HasDetails)
{
    /// <summary>The end of the identifier, enough to tell two cards of one holder apart.</summary>
    public string Reference => Id.Length > 8 ? Id[^8..].ToUpperInvariant() : Id.ToUpperInvariant();
}

/// <summary>
/// The cards in Settings: a folder with a public certificate and, if the person asked for it, a sealed copy of the
/// photo and details for each. One file per card and kind, so a damaged file costs that entry only. PINs stay in the
/// <see cref="IPinVault"/>; nothing here opens one. A file name is the card's identifier, never a person's name.
/// </summary>
/// <param name="protect">Seals a copy for this user of this computer.</param>
/// <param name="unprotect">Opens it; the caller asks the person to confirm first.</param>
public sealed class SavedCards(string folder, IPinVault pins, Func<byte[], byte[]> protect, Func<byte[], byte[]> unprotect)
{
    private const string ProfileExtension = ".profile";
    private static byte[] Profile(CertificateSummary card) => card.IsRomanianCEI ? "ro.cei.2025"u8.ToArray() : "md.cosmox"u8.ToArray();
    private const string CertificateExtension = ".cer";
    private const string DetailsExtension = ".details";
    /// <summary>
    /// A Romanian identity card's copy of the photo and details, and of the handwritten signature on it: files of
    /// their own beside the card's certificate, so a copy of one country's card never stands in for the other's.
    /// </summary>
    private const string RomanianDetailsExtension = ".cei-details";
    private const string InkExtension = ".cei-ink";
    private const int MaximumCertificate = 16 * 1024;
    /// <summary>The largest copy the core writes is a little over 256 KB; sealing adds a header.</summary>
    public const int MaximumDetails = 512 * 1024;

    /// <summary>The existing SHA-1 X.509 thumbprint is a public account name, never proof of identity.</summary>
    public static string IdOf(ReadOnlySpan<byte> certificateDer) =>
        CertificateId(certificateDer) ?? throw new CryptographicException("Expected a single DER certificate.");

    internal static string? CertificateId(ReadOnlySpan<byte> certificateDer)
    {
        // Some platform loaders accept PEM or ignore trailing bytes. Require exactly one DER sequence.
        if (!AsnDecoder.TryReadEncodedValue(certificateDer, AsnEncodingRules.DER, out var tag, out _, out _, out var length)
            || tag != Asn1Tag.Sequence || length != certificateDer.Length) return null;
        try
        {
            using var certificate = X509CertificateLoader.LoadCertificate(certificateDer);
            return certificate.RawDataMemory.Span.SequenceEqual(certificateDer) ? certificate.Thumbprint : null;
        }
        catch (CryptographicException) { return null; }
    }

    /// <summary>Every known card, those with a certificate first. Reads no PIN and opens no sealed copy.</summary>
    public IReadOnlyList<SavedCard> List()
    {
        var savedPins = new HashSet<string>(pins.SavedCards().Where(id => TokenPinIdentity.Parse(id) is null), StringComparer.OrdinalIgnoreCase);
        var details = new HashSet<string>(Files(DetailsExtension).Concat(Files(RomanianDetailsExtension)), StringComparer.OrdinalIgnoreCase);
        var ids = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var cards = new List<SavedCard>();
        foreach (var id in Files(CertificateExtension).Concat(savedPins).Concat(details))
        {
            if (!ids.Add(id)) continue;
            var certificate = Certificate(id);
            // A damaged certificate file alone is not a card.
            if (certificate is null && !savedPins.Contains(id) && !details.Contains(id)) continue;
            cards.Add(new SavedCard(id, certificate, savedPins.Contains(id), details.Contains(id)));
        }
        return [.. cards.OrderBy(card => card.CertificateDer is null).ThenBy(card => card.Id, StringComparer.OrdinalIgnoreCase)];
    }

    /// <summary>The saved certificate of a card, only when it is the one its name says.</summary>
    public byte[]? Certificate(string id) =>
        Read(id, CertificateExtension, MaximumCertificate) is { } der
            && string.Equals(CertificateId(der), id, StringComparison.OrdinalIgnoreCase) ? der : null;

    /// <summary>Public faces for Sign. Never enumerate the PIN vault or open saved details.</summary>
    public IReadOnlyList<CertificateSummary> RegisteredCertificates()
    {
        var result = new List<CertificateSummary>();
        foreach (var id in Files(CertificateExtension).Order(StringComparer.OrdinalIgnoreCase))
        {
            if (Certificate(id) is not { } der) continue;
            try
            {
                var card = CertificateSummary.FromDer(der);
                if (Exists(id, ProfileExtension) &&
                    (Read(id, ProfileExtension, 32) is not { } tag || !tag.AsSpan().SequenceEqual(Profile(card)))) continue;
                result.Add(card);
            }
            catch (Exception error) when (error is CryptographicException or CardException or FormatException) { }
        }
        return result;
    }

    /// <summary>Keeps the public certificate of a card that signed, or whose PIN or details were saved.</summary>
    public bool Remember(byte[] certificateDer) => RememberedId(certificateDer) is not null;

    public bool RememberCard(CertificateSummary card)
    {
        if (card.IsUsbToken || RememberedId(card.Der) is not { } id) return false;
        var tag = Profile(card);
        return Read(id, ProfileExtension, 32) is { } old && old.AsSpan().SequenceEqual(tag)
            || Write(id, ProfileExtension, tag);
    }

    private string? RememberedId(byte[] certificateDer)
    {
        ArgumentNullException.ThrowIfNull(certificateDer);
        if (certificateDer.Length > MaximumCertificate || CertificateId(certificateDer) is not { } id) return null;
        if (Certificate(id) is { } previous) return previous.AsSpan().SequenceEqual(certificateDer) ? id : null;
        return Write(id, CertificateExtension, certificateDer) ? id : null;
    }

    public bool HasDetails(string id) => Exists(id, DetailsExtension) || Exists(id, RomanianDetailsExtension);

    private bool Exists(string id, string extension) => PathOf(id, extension) is { } path && File.Exists(path);

    /// <summary>The certificate of a Romanian identity card: its key says so (spec/country-profiles.md).</summary>
    private static bool IsRomanian(byte[] certificateDer)
    {
        try { return CertificateSummary.FromDer(certificateDer).IsRomanianCEI; }
        catch (Exception error) when (error is CryptographicException or CardException or FormatException) { return false; }
    }

    private string DetailsFile(string id) =>
        Certificate(id) is { } der && IsRomanian(der) ? RomanianDetailsExtension : DetailsExtension;

    // A local read checked the exact certificate on the same connection. Older copies may
    // omit optional DG11. If a personal number is present, it must name the certificate holder.
    // A Romanian card's copy is a Romanian document, and the Moldovan rules prove nothing for it.
    internal static bool MatchesLocalHolder(IdentityDocument document, byte[] certificate) =>
        IsRomanian(certificate) ? document.IssuingState == "ROU"
        : document.PersonalNumber is null ? document.IssuingState == "MDA" : document.MatchesSigningCertificate(certificate);

    /// <summary>Opens a confirmed local copy for this card and clears the plaintext buffer, even on failure.</summary>
    public static IdentityDocument? DecodeDetails(byte[]? bytes, byte[] certificate)
    {
        if (bytes is null) return null;
        try
        {
            var document = IdentityDocument.FromSavedPreview(bytes, certificate);
            return MatchesLocalHolder(document, certificate) ? document : null;
        }
        catch (IdentityDocumentException) { return null; }
        finally { CryptographicOperations.ZeroMemory(bytes); }
    }

    /// <summary>Seals and keeps the copy the core made for this certificate; the last one stays if that fails.</summary>
    public bool SaveDetails(byte[] certificateDer, byte[] copy)
    {
        ArgumentNullException.ThrowIfNull(copy);
        if (copy.Length is 0 or > MaximumDetails || RememberedId(certificateDer) is not { } id) return false;
        try { return Write(id, IsRomanian(certificateDer) ? RomanianDetailsExtension : DetailsExtension, protect(copy)); }
        catch (Exception error) when (IsSealing(error)) { return false; }
    }

    /// <summary>The opened copy, or null when there is none or it cannot be opened by this user of this computer.</summary>
    public byte[]? LoadDetails(string id)
    {
        if (Read(id, DetailsFile(id), MaximumDetails + 4096) is not { } sealedCopy) return null;
        try { return unprotect(sealedCopy); }
        catch (Exception error) when (IsSealing(error)) { return null; }
    }

    public bool DeleteDetails(string id) => Remove(id, DetailsExtension) & Remove(id, RomanianDetailsExtension);

    /// <summary>A sealed copy of the handwritten signature from a Romanian identity card is kept for this card.</summary>
    public bool HasInk(string id) => Exists(id, InkExtension);

    /// <summary>Seals and keeps the copy the core made for this Romanian card's certificate; the last one stays if that fails.</summary>
    public bool SaveInk(byte[] certificateDer, byte[] copy)
    {
        ArgumentNullException.ThrowIfNull(copy);
        if (copy.Length is 0 or > MaximumDetails || !IsRomanian(certificateDer) || RememberedId(certificateDer) is not { } id) return false;
        try { return Write(id, InkExtension, protect(copy)); }
        catch (Exception error) when (IsSealing(error)) { return false; }
    }

    /// <summary>The opened copy, or null; the core checks that it belongs to the certificate.</summary>
    public byte[]? LoadInk(string id)
    {
        if (Read(id, InkExtension, MaximumDetails + 4096) is not { } sealedCopy) return null;
        try { return unprotect(sealedCopy); }
        catch (Exception error) when (IsSealing(error)) { return null; }
    }

    public bool DeleteInk(string id) => Remove(id, InkExtension);

    /// <summary>Deletes one card's PIN and nothing else. False when it is still there.</summary>
    public bool DeletePin(string id)
    {
        // The locker compares names exactly, and reports a failure with whatever Windows returned.
        try
        {
            foreach (var saved in pins.SavedCards().Where(saved => string.Equals(saved, id, StringComparison.OrdinalIgnoreCase)))
                pins.Delete(saved);
            return !pins.SavedCards().Contains(id, StringComparer.OrdinalIgnoreCase);
        }
        catch (Exception) { return false; }
    }

    /// <summary>
    /// Deletes everything kept for one card: PIN, details, then the certificate, which goes last so that a card with
    /// something left is still in the list. Signed documents are untouched.
    /// </summary>
    public bool Forget(string id)
    {
        // Try both stores even if the first one is unavailable. Keep the certificate for a retry.
        var pinRemoved = DeletePin(id);
        var detailsRemoved = DeleteDetails(id) & DeleteInk(id);
        return pinRemoved && detailsRemoved && Remove(id, ProfileExtension) && Remove(id, CertificateExtension);
    }

    private static bool IsSealing(Exception error) =>
        error is System.ComponentModel.Win32Exception or CryptographicException or System.Runtime.InteropServices.ExternalException;

    private static bool IsFile(Exception error) => error is IOException or UnauthorizedAccessException;

    // Only a certificate's SHA-1 becomes a file name; a PIN saved under any other name has no files.
    private string? PathOf(string id, string extension) =>
        id.Length == 40 && id.All(char.IsAsciiHexDigit) ? Path.Combine(folder, id.ToUpperInvariant() + extension) : null;

    private string[] Files(string extension)
    {
        try
        {
            return [.. Directory.EnumerateFiles(folder, "*" + extension).Select(path => Path.GetFileNameWithoutExtension(path))
                .Where(name => PathOf(name, extension) is not null)];
        }
        catch (Exception error) when (IsFile(error)) { return []; }
    }

    private byte[]? Read(string id, string extension, int limit)
    {
        if (PathOf(id, extension) is not { } path) return null;
        try
        {
            using var stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read);
            if (stream.Length is 0 || stream.Length > limit) return null;
            var bytes = new byte[(int)stream.Length];
            stream.ReadExactly(bytes);
            return bytes;
        }
        catch (Exception error) when (IsFile(error)) { return null; }
    }

    private bool Write(string id, string extension, byte[] bytes)
    {
        if (PathOf(id, extension) is not { } path) return false;
        try
        {
            Directory.CreateDirectory(folder);
            var temporary = Path.Combine(folder, $".{Guid.NewGuid():N}.tmp");
            try
            {
                File.WriteAllBytes(temporary, bytes);
                File.Move(temporary, path, overwrite: true);
            }
            finally { if (File.Exists(temporary)) File.Delete(temporary); }
            return true;
        }
        catch (Exception error) when (IsFile(error)) { return false; }
    }

    private bool Remove(string id, string extension)
    {
        if (PathOf(id, extension) is not { } path) return true;
        try { File.Delete(path); return true; }
        catch (DirectoryNotFoundException) { return true; }
        catch (Exception error) when (IsFile(error)) { return false; }
    }
}
