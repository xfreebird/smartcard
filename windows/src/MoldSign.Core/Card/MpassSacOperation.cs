using System.Runtime.CompilerServices;
using System.Security.Cryptography;

namespace MoldSign.Core;

// This internal scope cannot be used by general CLI/file/digest APIs. A bridge adapter must retain the original
// wire-field presence, confirmed certificate and source decision rather than infer permission from SHA-1 alone.
internal sealed record MpassSacRequest(string Origin, string Path, string ContentType, string Packaging, string Format,
    string Algorithm, string Reader, byte[] Certificate, byte[] Document, bool NativeEnabled, bool ExplicitOptIn,
    bool HasPinField = false, bool Remote = false, bool FileRequest = false, bool Batch = false,
    bool SecureLocalRequest = true, bool ExplicitWireFields = true);

internal sealed record MpassSacNativeBinding(string Reader, byte[] Certificate, byte[] Atr, IDPrimeProfile Profile,
    byte PinReference, byte KeyReference, int Slot)
{
    internal MpassSacNativeBinding Snapshot() => this with
    { Certificate = (byte[])Certificate.Clone(), Atr = (byte[])Atr.Clone() };
    internal bool Matches(MpassSacNativeBinding other) => Reader == other.Reader && Profile == other.Profile &&
        PinReference == other.PinReference && KeyReference == other.KeyReference && Slot == other.Slot &&
        Certificate.AsSpan().SequenceEqual(other.Certificate) && Atr.AsSpan().SequenceEqual(other.Atr);
}

internal sealed class MpassSacProviderBinding(string reader, byte[] certificate, byte[] serial, byte[] keyId) : IDisposable
{
    internal string Reader { get; } = reader;
    internal byte[] Certificate { get; } = (byte[])certificate.Clone();
    internal byte[] Serial { get; } = (byte[])serial.Clone();
    internal byte[] KeyId { get; } = (byte[])keyId.Clone();
    internal bool Matches(MpassSacProviderBinding other) => Reader == other.Reader &&
        Certificate.AsSpan().SequenceEqual(other.Certificate) && Serial.AsSpan().SequenceEqual(other.Serial) &&
        KeyId.AsSpan().SequenceEqual(other.KeyId);
    public void Dispose() => CryptographicOperations.ZeroMemory(Serial);
}

internal sealed record MpassSacReview(string Origin, string Reader, byte[] Certificate, string DocumentSha256, int Length)
{
    internal string Role => "user";
    internal string Source => "installed-sac-mpass";
}

internal interface IMpassSacBackend
{
    bool IsEnabled { get; }
    bool ApprovedModuleAvailable { get; }
    // Each public native discovery finishes and releases its transport before returning to the provider.
    MpassSacNativeBinding ReadNativeBinding();
    MpassSacProviderBinding ReadProviderBinding();
    // This one-shot implementation must re-enumerate reader/serial/DER/key ID on its fresh session before Login.
    byte[] SignOnce(MpassSacProviderBinding expected, byte[] canonicalSha1DigestInfo, string manualPin, Action beforePin);
}

/// <summary>The bounded, synthetic-testable authority sequence for one explicitly selected MPass SAC operation.</summary>
internal static class MpassSacOperation
{
    internal const string UnknownOutcome = "The token may have received the PIN. Stop and check the token before another attempt.";
    internal const string ModuleUnavailable = "Compatible issuer-approved SafeNet software for this app's architecture is unavailable. No PIN attempt was made.";
    internal const string LowAttempts = "The installed SafeNet provider reports low PIN attempts. Stop and check the provider PIN with the issuer. No PIN attempt was made.";
    private static CardException Refused() => new(CardErrorKind.UnsupportedToken,
        ModuleUnavailable);

    internal static bool Allows(MpassSacRequest request) => request.NativeEnabled && request.ExplicitOptIn &&
        request.Origin == "https://mpass.gov.md" && request.Path == "/sign/data" && request.ContentType == "Text" &&
        request.Packaging == "Embedded" && request.Format == "XAdES-T" && request.Algorithm == "SHA-1" &&
        !request.HasPinField && !request.Remote && !request.FileRequest && !request.Batch &&
        request.SecureLocalRequest && request.ExplicitWireFields &&
        !string.IsNullOrWhiteSpace(request.Reader) && request.Certificate is { Length: > 0 and <= 8192 } &&
        request.Document is { Length: > 0 and <= 64 * 1024 * 1024 };

    internal static byte[] Run(MpassSacRequest request, IMpassSacBackend backend,
        Func<MpassSacReview, string?> approveManualPin, Func<byte[], Func<byte[], byte[]>, byte[]> formatDocument,
        CancellationToken cancellation = default, Func<bool>? stillApproved = null, Action<bool, bool>? pinOutcome = null)
    {
        if (!Allows(request)) throw Refused();
        var certificate = (byte[])request.Certificate.Clone();
        var document = (byte[])request.Document.Clone();
        void Current()
        {
            cancellation.ThrowIfCancellationRequested();
            if (stillApproved?.Invoke() == false) throw new OperationCanceledException("The PIN approval was revoked.");
            if (!backend.IsEnabled || !backend.ApprovedModuleAvailable) throw Refused();
        }
        void Native(MpassSacNativeBinding binding)
        {
            if (binding.Profile != IDPrimeProfile.Md940 || binding.PinReference != 0x11 ||
                TokenRecognizer.IDPrimeProfileFor(binding.Atr) != IDPrimeProfile.Md940 ||
                binding.Reader != request.Reader || !binding.Certificate.AsSpan().SequenceEqual(certificate)) throw Refused();
        }
        void Provider(MpassSacProviderBinding binding)
        {
            if (binding.Reader != request.Reader || !binding.Certificate.AsSpan().SequenceEqual(certificate) ||
                binding.Serial.Length != 16 || !binding.Serial.Any(b => b is not (0 or 0x20)) ||
                binding.KeyId.Length is 0 or > 256) throw Refused();
        }
        Current();
        var initial = backend.ReadNativeBinding().Snapshot();
        Native(initial);
        using var prepared = backend.ReadProviderBinding();
        Provider(prepared);
        var used = new StrongBox<int>(); // set inside the formatter's callback
        var output = formatDocument(document, info =>
        {
            // The special capability never widens the existing provider's general SHA-256-only interface.
            if (Interlocked.Exchange(ref used.Value, 1) != 0 || info.Length != 35 ||
                !info.AsSpan(0, 15).SequenceEqual(Hex.Decode("3021300906052B0E03021A05000414"))) throw Refused();
            Current();
            var pin = approveManualPin(new(request.Origin, request.Reader, (byte[])certificate.Clone(),
                Hex.Encode(SHA256.HashData(document)).ToLowerInvariant(), document.Length));
            if (pin is null) throw new OperationCanceledException();
            if (!TokenRecognizer.IsValidIDPrimePin(pin))
                throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid SafeNet user PIN format. No PIN attempt was made.");
            Current();
            var live = backend.ReadNativeBinding().Snapshot();
            Native(live);
            if (!initial.Matches(live)) throw Refused();
            using var refreshed = backend.ReadProviderBinding();
            Provider(refreshed);
            if (!prepared.Matches(refreshed)) throw Refused();
            Current();
            var pinMayHaveBeenSent = false;
            try
            {
                void BeforePin() { Current(); pinMayHaveBeenSent = true; }
                var signature = backend.SignOnce(refreshed, (byte[])info.Clone(), pin, BeforePin);
                if (!PhoneSigner.PhoneSignerDigestPolicy.Verify(signature, info, certificate))
                    throw new CardException(CardErrorKind.TokenPinOutcomeUnknown, UnknownOutcome);
                Current();
                Notify(true);
                return signature;
            }
            catch (CardException error) when (error.Kind is CardErrorKind.WrongPin or CardErrorKind.PinBlocked) { Notify(false); throw; }
            catch (Exception) when (pinMayHaveBeenSent)
            { Notify(false); throw new CardException(CardErrorKind.TokenPinOutcomeUnknown, UnknownOutcome); }
            void Notify(bool succeeded)
            {
                // Protected credential bookkeeping cannot change an already verified provider result.
                try { pinOutcome?.Invoke(succeeded, pinMayHaveBeenSent); } catch (Exception) { }
            }
        });
        if (used.Value != 1) throw Refused();
        cancellation.ThrowIfCancellationRequested();
        return output;
    }
}
