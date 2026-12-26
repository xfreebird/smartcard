using MoldSign.Core.PhoneSigner;

namespace MoldSign.Core;

public sealed partial class LegacySigningService
{
    /// <summary>CLI's explicitly requested legacy XML digest. PDF and ordinary XML remain SHA-256.</summary>
    public void CliSignFile(string input, string output, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent, LegacySigningOptions options, string expectedInputSha256,
        string? digestAlgorithm = null)
    {
        if (digestAlgorithm == null || digestAlgorithm == "SHA-256")
        {
            SignFile(input, output, selected, consent, options, expectedInputSha256);
            return;
        }
        if (digestAlgorithm != "SHA-1" || options.Format == LegacySignatureFormat.PadesT ||
            selected.Family is not null)
            throw new CardException(CardErrorKind.Format, "This operation requires SHA-256.");
        var path = Path.GetFullPath(input);
        var target = Path.GetFullPath(output);
        if (File.Exists(target) || Directory.Exists(target)) throw new IOException("Choose a new output file.");
        var bytes = LegacyVerification.ReadFile(path);
        try
        {
            if (!string.Equals(expectedInputSha256, InputSha256(bytes), StringComparison.OrdinalIgnoreCase))
                throw new CardException(CardErrorKind.Format, "The document changed after selection.");
            var signed = SignSnapshot(path, bytes, selected, consent, options.Freeze(), "SHA-1");
            WriteSignedOutput(target, signed);
        }
        finally { Array.Clear(bytes, 0, bytes.Length); }
    }

    /// <summary>One explicit CLI raw signature. Same reader, certificate and PIN-role rules as document signing.</summary>
    public (byte[] Signature, byte[] Certificate) CliSignDigestInfo(byte[] digestInfo, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent)
    {
        ArgumentNullException.ThrowIfNull(digestInfo);
        ArgumentNullException.ThrowIfNull(selected);
        ArgumentNullException.ThrowIfNull(consent);
        var info = (byte[])digestInfo.Clone();
        UsbTokenTrust.ValidateDigestInfo(info, sha256Only: selected.Family is not null);
        return WithReader(selected.Reader, selected, (choices, eid, token) =>
        {
            var der = selected.CopyDer();
            var current = choices.SingleOrDefault(c => c.MatchesDer(der)) ?? throw Changed();
            if (current.Family != selected.Family || current.UsesSignaturePin != selected.UsesSignaturePin ||
                !selected.SameDevice(token)) throw Changed();
            void RequireCurrent()
            {
                RequireEnabled(current.Family);
                if (!IsCurrentlyValid(current)) throw Changed();
            }
            RequireCurrent();
            var pin = consent(current) ?? throw new CardException(CardErrorKind.Cancelled, "Signing cancelled.");
            try
            {
                RequireCurrent();
                if (!current.IsValidPin(pin))
                    throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid PIN format.");
                byte[] signature;
                if (token != null) signature = token.Sign(info, pin, der, RequireCurrent);
                else
                {
                    if (eid == null || !current.MatchesDer(eid.ReadCertificate())) throw Changed();
                    eid.SelectGenericAdf();
                    RequireCurrent();
                    eid.VerifyPin(pin);
                    signature = eid.Sign(info);
                }
                if (!PhoneSignerDigestPolicy.Verify(signature, info, der))
                    throw new CardException(CardErrorKind.Format, "Card signature does not match the selected certificate.");
                return (signature, der);
            }
            finally { pin = ""; }
        });
    }

    /// <summary>Detached timestamped CMS over an operator-supplied SHA-256 content digest.</summary>
    public (byte[] Cms, byte[] Certificate) CliCmsForHash(byte[] contentDigest, LegacyCertificate selected,
        Func<LegacyCertificate, string?> consent)
    {
        if (contentDigest is not { Length: 32 })
            throw new CardException(CardErrorKind.Format, "Expected a SHA-256 content digest.");
        var digest = (byte[])contentDigest.Clone();
        var der = selected.CopyDer();
        var cms = _pades.BuildCms(digest, der, info => CliSignDigestInfo(info, selected, consent).Signature);
        return (cms, der);
    }
}
