using MoldSign.Core;
using MoldSign.Core.Protection;
using System.Security.Cryptography;

namespace MoldSign.Cli;

internal static class FileProtectionCommand
{
    internal static bool Handles(string command) => command is "encrypt" or "decrypt" or "encryption-certs" or "remove-file";

    internal static int Run(IReadOnlyList<string> arguments, CliHost host, CliMode mode)
    {
        CliDiagnostic? diagnostic = null;
        try
        {
            var command = arguments[0];
            var values = new Dictionary<string, string>(StringComparer.Ordinal);
            var flags = new HashSet<string>(StringComparer.Ordinal);
            var files = new List<string>();
            var positional = false;
            for (var i = 1; i < arguments.Count; i++)
            {
                var arg = arguments[i];
                if (arg == "--") { positional = true; continue; }
                if (positional || !arg.StartsWith("--", StringComparison.Ordinal)) { files.Add(arg); continue; }
                if (arg is "--password-stdin" or "--pin-stdin" or "--confirm-removal" or "--card-public-key")
                {
                    if (!flags.Add(arg)) throw new UsageException("An option was supplied more than once.");
                }
                else if (arg is "--reader" or "--certificate" or "--card" or "--out" or "--diagnostic-log")
                {
                    if (++i == arguments.Count || arguments[i].StartsWith("--", StringComparison.Ordinal) ||
                        !values.TryAdd(arg, arguments[i])) throw new UsageException("An option needs one value.");
                }
                else throw new UsageException("Unsupported option. Secrets are never command-line arguments.");
            }
            string? Value(string key) => values.TryGetValue(key, out var value) ? value : null;
            var reader = Value("--reader");
            var certificatePath = Value("--certificate");
            var fingerprint = Value("--card");
            var export = Value("--out");
            var passwordStdin = flags.Contains("--password-stdin");
            var pinStdin = flags.Contains("--pin-stdin");
            var removal = flags.Contains("--confirm-removal");
            var publicKey = flags.Contains("--card-public-key");
            var policy = publicKey ? CertificateRecipientPolicy.CardPublicKey : CertificateRecipientPolicy.EncryptionCertificate;
            if (fingerprint != null && (fingerprint.Length != 64 || !fingerprint.All(Uri.IsHexDigit)))
                throw new UsageException("--card needs a full SHA-256 fingerprint.");
            if (export != null && command != "encryption-certs") throw new UsageException("--out requires encryption-certs.");
            if (publicKey && command != "encryption-certs" && certificatePath == null && fingerprint == null)
                throw new UsageException("--card-public-key requires a certificate/card recipient.");
            if (Value("--diagnostic-log") is { } log)
            {
                diagnostic = new CliDiagnostic(log);
                diagnostic.Command(command);
            }
            if (mode == CliMode.Verbose) host.Error.WriteLine("debug: command=" + command);

            LegacySigningService Service() => CliApp.Service(host, new CliOptions { Reader = reader });
            LegacyCertificate Card(LegacySigningService service)
            {
                var choices = service.Certificates(CliApp.Reader(host, reader));
                if (choices.Count != 1 || choices[0].Family != null)
                    throw new CardException(CardErrorKind.UnsupportedToken, "Select one eID for encryption-key discovery.");
                return choices[0];
            }
            if (command == "encryption-certs")
            {
                if (files.Count != 0 || certificatePath != null || (fingerprint == null) != (export == null) ||
                    passwordStdin || pinStdin || removal) throw new UsageException("Use encryption-certs [--reader NAME] [--card SHA256 --out NEW.cer] [--card-public-key].");
                if (export != null) CliApp.CheckOutput(export);
                var service = Service();
                var identities = service.EncryptionIdentities(Card(service), policy);
                if (export != null)
                {
                    var identity = identities.SingleOrDefault(i => i.Fingerprint.Equals(fingerprint, StringComparison.OrdinalIgnoreCase))
                        ?? throw new UsageException("The selected encryption certificate is unavailable.");
                    ProtectedFileIO.SaveNew(export, identity.Certificate);
                    host.Out.WriteLine(publicKey ? "Exported public certificate for card public-key compatibility." : "Exported encryption certificate.");
                }
                else foreach (var identity in identities) host.Out.WriteLine(identity.Fingerprint + "  " + identity.Label);
                return 0;
            }
            if (command == "remove-file")
            {
                if (files.Count != 1 || !removal || reader != null || certificatePath != null || fingerprint != null ||
                    passwordStdin || pinStdin || publicKey) throw new UsageException("Use remove-file PATH --confirm-removal.");
                ProtectedFileIO.OverwriteAndRemove(files[0]);
                host.Out.WriteLine("Removed. SSD remnants, snapshots, backups and other copies may remain.");
                return 0;
            }
            if (files.Count != 2 || removal || certificatePath != null && fingerprint != null ||
                passwordStdin && (certificatePath != null || fingerprint != null) || command == "decrypt" && certificatePath != null ||
                pinStdin && (fingerprint == null || command != "decrypt") ||
                reader != null && fingerprint == null)
                throw new UsageException("Use encrypt|decrypt INPUT NEW-OUTPUT [--password-stdin | --card SHA256]. Encryption also accepts --certificate DER.");
            if (mode == CliMode.Silent && certificatePath == null && fingerprint == null &&
                (!passwordStdin || !host.IsInputRedirected())) throw new UsageException("Pipe --password-stdin in silent mode.");
            if (passwordStdin && !host.IsInputRedirected()) throw new UsageException("Redirect --password-stdin.");
            if (command == "decrypt" && fingerprint != null) PinSource.CheckSilentInput(host, mode, pinStdin);
            CliApp.CheckOutput(files[1]);
            using var outputFolder = new CliFileRoot(Path.GetDirectoryName(Path.GetFullPath(files[1]))!);
            var input = CliFiles.Read(files[0], PasswordFileProtection.MaximumSize + 8192);
            byte[]? output = null;
            try
            {
                if (certificatePath != null)
                {
                    using var certificate = LegacyFileProtection.LoadRecipient(certificatePath, policy);
                    output = CertificateFileProtection.Encrypt(input, certificate, policy);
                }
                else if (fingerprint != null)
                {
                    var service = Service();
                    var card = Card(service);
                    var identity = service.EncryptionIdentities(card, policy)
                        .SingleOrDefault(i => i.Fingerprint.Equals(fingerprint, StringComparison.OrdinalIgnoreCase))
                        ?? throw new CardException(CardErrorKind.CardChanged, "The selected encryption key is unavailable.");
                    if (command == "encrypt")
                    {
                        using var certificate = LegacyFileProtection.LoadRecipient(identity);
                        output = CertificateFileProtection.Encrypt(input, certificate, policy);
                    }
                    else
                    {
                        var pin = pinStdin ? PinSource.ReadLine(host.In, 128) : host.GetEnvironmentVariable("MSIGN_PIN");
                        try
                        {
                            if (string.IsNullOrEmpty(pin))
                            {
                                if (mode == CliMode.Silent || host.IsInputRedirected()) throw new UsageException("No decryption PIN supplied.");
                                pin = host.PromptHidden("Decryption key PIN: ");
                            }
                            if (string.IsNullOrEmpty(pin)) throw new UsageException("Decryption authorization cancelled.");
                            if (!LegacyFileProtection.IsValidPin(identity, pin!))
                                throw new CardException(CardErrorKind.InvalidPinFormat, "Invalid decryption PIN format.");
                            output = service.DecryptEnvelope(input, card, identity, pin!);
                        }
                        finally { pin = ""; }
                    }
                }
                else
                {
                    string? Secret(string prompt) => passwordStdin ? PinSource.ReadLine(host.In, 4096) :
                        !host.IsInputRedirected() ? host.PromptHidden(prompt) : throw new UsageException("Pipe --password-stdin.");
                    var password = Secret("File password: ");
                    try
                    {
                        if (string.IsNullOrEmpty(password)) throw new UsageException("No password supplied.");
                        if (command == "encrypt")
                        {
                            if (!passwordStdin && Secret("Confirm file password: ") != password) throw new UsageException("Passwords do not match.");
                            output = PasswordFileProtection.Encrypt(input, password);
                        }
                        else output = PasswordFileProtection.Decrypt(input, password);
                    }
                    finally { password = ""; }
                }
                ProtectedFileIO.SaveNew(files[1], output);
                host.Out.WriteLine("Saved: " + Path.GetFullPath(files[1]));
                if (command == "decrypt") host.Error.WriteLine("Check the decrypted content. Compatible CBC does not authenticate content or reliably detect wrong passwords.");
                return 0;
            }
            finally { LegacyFileProtection.Clear(input); LegacyFileProtection.Clear(output); }
        }
        catch (UsageException error) { host.Error.WriteLine("error: " + error.Message); return 1; }
        catch (CardException error) { host.Error.WriteLine("error: " + CliApp.Describe(error)); return ExitCodes.For(error); }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or CryptographicException or
            ArgumentException or System.Security.SecurityException or NotSupportedException)
        { host.Error.WriteLine("error: File protection could not complete. Check the method, input and new destination."); return 1; }
        finally { diagnostic?.Dispose(); }
    }
}
