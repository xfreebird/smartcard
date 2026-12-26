using System.Security.AccessControl;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Security.Principal;
using System.Text;
using MoldSign.Core;
using Org.BouncyCastle.Security;

namespace MoldSign.Legacy.FrameworkSmoke;

internal static partial class Program
{
    // This verifier is confined to the offline smoke executable. No physical biometric operation is performed.
    private sealed class NoFingerprint : IBiometricVerifier
    {
        internal int Checks;
        public Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Checks++;
            return Task.FromResult(BiometricAvailability.NoDevice);
        }
        public Task<bool> VerifyAsync(CancellationToken cancellationToken = default) =>
            throw new InvalidOperationException("Unexpected physical biometric request.");
    }

    private static void CheckPinStorage()
    {
        var folder = Path.Combine(Path.GetTempPath(), "eSemnBun-PIN-" + Guid.NewGuid().ToString("N"));
        try
        {
            // Only a temporary synthetic identity is used. The real user's saved-PIN directory is never opened.
            var signer = Issue(71, "DPAPI PIN fixture", false);
            var certificate = new LegacyCertificate("Offline fixture", Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78"),
                signer.Cert.GetEncoded(), null);
            long now = 0;
            using var vault = new LegacyPinVault(folder,
                (bytes, purpose) => ProtectedData.Protect(bytes, purpose, DataProtectionScope.CurrentUser),
                (bytes, purpose) => ProtectedData.Unprotect(bytes, purpose, DataProtectionScope.CurrentUser),
                LegacyPinFileAccess.Secure, () => now);
            const string pin = "2468"; // Synthetic fixture only.
            const string scope = "local:pin-storage-smoke";
            Require(vault.Stage(certificate, pin, true), "staged synthetic PIN");
            Require(vault.SavedPins().Count == 0, "PIN not saved before proof");

            var message = Encoding.ASCII.GetBytes("eSemnBun synthetic PIN acceptance proof");
            var proof = SignerUtilities.GetSigner("SHA256WITHRSA");
            proof.Init(true, signer.Key.Private);
            proof.BlockUpdate(message, 0, message.Length);
            var signature = proof.GenerateSignature();
            using var leaf = SigningAsn.Certificate(certificate.CopyDer());
            using var rsa = leaf.GetRSAPublicKey();
            using var sha = SHA256.Create();
            Require(rsa != null && rsa.VerifyHash(sha.ComputeHash(message), signature,
                HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1), "synthetic PIN proof signature");
            Require(vault.Confirm(certificate, pin), "current-user DPAPI save");
            var record = vault.SavedPins().Single();
            Require(record.Sha256 == certificate.Sha256 && record.Certificate != null &&
                record.Certificate.ExportDer().SequenceEqual(certificate.CopyDer()), "saved certificate binding");
            var path = Directory.GetFiles(folder).Single();
            using var identity = WindowsIdentity.GetCurrent();
            var sid = identity.User!;
            foreach (var access in new FileSystemSecurity[]
                     { Directory.GetAccessControl(folder), File.GetAccessControl(path) })
            {
                Require(access.AreAccessRulesProtected && sid.Equals(access.GetOwner(typeof(SecurityIdentifier))), "private PIN owner");
                Require(access.GetAccessRules(true, true, typeof(SecurityIdentifier)).Cast<FileSystemAccessRule>()
                    .All(rule => sid.Equals(rule.IdentityReference) && rule.AccessControlType == AccessControlType.Allow),
                    "current-user-only PIN ACL");
            }
            var biometric = new NoFingerprint();
            Require(vault.UnlockForReviewAsync(certificate, scope, false, biometric).GetAwaiter().GetResult() == null,
                "no implicit account-only release");
            biometric = new NoFingerprint();
            Require(vault.UnlockForReviewAsync(certificate, scope, true, biometric,
                allowAccountOnly: true).GetAwaiter().GetResult() == pin && biometric.Checks == 2,
                "explicit DPAPI account-only release");
            byte[] encrypted;
            using (var file = new BinaryReader(File.OpenRead(path)))
            {
                Require(file.ReadInt32() == 0x314E4950 && file.ReadByte() == 1 && file.ReadByte() == 0,
                    "fixed public PIN metadata");
                _ = file.ReadInt64();
                var der = file.ReadBytes(file.ReadInt32());
                Require(der.SequenceEqual(certificate.CopyDer()), "public metadata exact certificate");
                encrypted = file.ReadBytes(file.ReadInt32());
                Require(file.BaseStream.Position == file.BaseStream.Length, "bounded encrypted PIN payload");
            }
            var purpose = Encoding.ASCII.GetBytes("eSemnBun signing PIN v1:" + record.Account);
            var plain = ProtectedData.Unprotect(encrypted, purpose, DataProtectionScope.CurrentUser);
            try
            {
                Require(encrypted.Length > pin.Length && !encrypted.SequenceEqual(plain), "no plaintext PIN payload on disk");
                using var file = new BinaryReader(new MemoryStream(plain, writable: false));
                Require(file.ReadInt32() == 0x314E4950 && file.ReadByte() == 1 && file.ReadByte() == 0,
                    "protected metadata bound to PIN role");
                Require(file.ReadBytes(file.ReadInt32()).SequenceEqual(certificate.CopyDer()), "sealed exact certificate");
                Require(Encoding.ASCII.GetString(file.ReadBytes(file.ReadInt32())) == pin &&
                    file.BaseStream.Position == file.BaseStream.Length, "protected synthetic PIN roundtrip");
            }
            finally { Array.Clear(plain, 0, plain.Length); Array.Clear(encrypted, 0, encrypted.Length); }
            Require(!vault.IsTrusted(certificate, scope), "unlock alone does not grant trust");
            Require(vault.Stage(certificate, pin, true, scope, true) && vault.Confirm(certificate, pin), "verified trust commit");
            Require(vault.TryGet(certificate, scope) == pin && vault.TryGet(certificate, "web:https://fixture.example") == null,
                "scoped PIN trust");
            now = TimeSpan.FromMinutes(10).Ticks;
            Require(vault.TryGet(certificate, scope) == null, "monotonic trust expiry");
            Require(vault.Forget(certificate) && vault.SavedPins().Count == 0, "forget protected PIN");
            Console.WriteLine("Current-user DPAPI PIN storage checks passed.");
        }
        finally { if (Directory.Exists(folder)) Directory.Delete(folder, recursive: true); }
    }
}
