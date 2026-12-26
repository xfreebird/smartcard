using System.Security.Cryptography;
using System.Text;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class PinStorageTests
{
    private const string Scope = "web:https://fixture.example";
    private const string SyntheticPin = "0000";

    private sealed class Cipher : IDisposable
    {
        private readonly byte[] _key = RandomNumberGenerator.GetBytes(32);
        internal int Opens;
        internal byte[] Seal(byte[] plain, byte[] purpose)
        {
            var result = new byte[plain.Length + 28];
            RandomNumberGenerator.Fill(result.AsSpan(0, 12));
            using var cipher = new AesGcm(_key, 16);
            cipher.Encrypt(result.AsSpan(0, 12), plain, result.AsSpan(28), result.AsSpan(12, 16), purpose);
            return result;
        }
        internal byte[] Open(byte[] record, byte[] purpose)
        {
            Opens++;
            var plain = new byte[record.Length - 28];
            using var cipher = new AesGcm(_key, 16);
            cipher.Decrypt(record.AsSpan(0, 12), record.AsSpan(28), record.AsSpan(12, 16), plain, purpose);
            return plain;
        }
        public void Dispose() => CryptographicOperations.ZeroMemory(_key);
    }

    private sealed class Fingerprint : IBiometricVerifier
    {
        internal BiometricAvailability State = BiometricAvailability.Available;
        internal BiometricAvailability? NextState;
        internal bool Match = true;
        internal int Checks, Verifications;
        internal TaskCompletionSource<bool>? Pending;
        public Task<BiometricAvailability> AvailabilityAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            return Task.FromResult(++Checks == 1 ? State : NextState ?? State);
        }
        public Task<bool> VerifyAsync(CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Verifications++;
            return Pending?.Task ?? Task.FromResult(Match);
        }
    }

    private static LegacyCertificate Eid(TestIdentity identity) =>
        new("Synthetic reader", Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78"), identity.Certificate, null);

    private static string Folder(TestFiles files) => Path.Combine(files.DirectoryPath, "Pins");

    [Fact]
    public async Task Saving_is_pending_until_proven_and_metadata_never_decrypts_the_PIN()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        Assert.True(vault.Stage(cert, SyntheticPin, true));
        Assert.Empty(vault.SavedPins());
        Assert.Null(vault.TryGet(cert, Scope));
        Assert.True(vault.Confirm(cert, SyntheticPin));
        Assert.True(vault.HasSaved(cert));
        var metadata = Assert.Single(vault.SavedPins());
        Assert.Equal(cert.Sha256, metadata.Sha256);
        Assert.Equal(cert.CopyDer(), metadata.Certificate!.ExportDer());
        Assert.Equal(0, cipher.Opens);
        var disk = File.ReadAllBytes(Assert.Single(Directory.GetFiles(Folder(files))));
        // Only the public certificate metadata and encrypted record are on disk.
        Assert.DoesNotContain(Convert.ToBase64String(Encoding.ASCII.GetBytes(SyntheticPin)), Encoding.ASCII.GetString(disk));
        var biometric = new Fingerprint();
        Assert.Equal(SyntheticPin, await vault.UnlockForReviewAsync(cert, Scope, false, biometric));
        Assert.Equal(1, cipher.Opens);
        Assert.Equal(1, biometric.Verifications);
        Assert.Null(vault.TryGet(cert, Scope));
    }

    [Theory]
    [InlineData(BiometricAvailability.NoDevice)]
    [InlineData(BiometricAvailability.NotEnrolled)]
    public async Task Account_only_release_requires_explicit_opt_in_and_a_fresh_absence_check(BiometricAvailability state)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        var biometric = new Fingerprint { State = state };
        Assert.Null(await vault.UnlockForReviewAsync(cert, Scope, false, biometric));
        Assert.Equal(0, cipher.Opens);
        biometric = new Fingerprint { State = state };
        Assert.Equal(SyntheticPin, await vault.UnlockForReviewAsync(cert, Scope, false, biometric, allowAccountOnly: true));
        Assert.Equal(2, biometric.Checks);
        Assert.Equal(0, biometric.Verifications);
        Assert.Equal(1, cipher.Opens);
    }

    [Theory]
    [InlineData(BiometricAvailability.Unavailable)]
    [InlineData(BiometricAvailability.PolicyDisabled)]
    [InlineData(BiometricAvailability.RemoteSession)]
    public async Task Unknown_disabled_or_remote_biometrics_cannot_downgrade_to_account_only(BiometricAvailability state)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        var biometric = new Fingerprint { State = state };
        Assert.Null(await vault.UnlockForReviewAsync(cert, Scope, true, biometric, allowAccountOnly: true));
        Assert.Equal(0, cipher.Opens + biometric.Verifications);
    }

    [Fact]
    public async Task Failed_fingerprint_and_changed_availability_never_release_DPAPI()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        var biometric = new Fingerprint { Match = false };
        Assert.Null(await vault.UnlockForReviewAsync(cert, Scope, true, biometric, allowAccountOnly: true));
        biometric = new Fingerprint { State = BiometricAvailability.NoDevice, NextState = BiometricAvailability.Available };
        Assert.Null(await vault.UnlockForReviewAsync(cert, Scope, true, biometric, allowAccountOnly: true));
        Assert.Equal(0, cipher.Opens);
    }

    [Fact]
    public async Task Cancelled_biometrics_and_corrupted_ciphertext_require_explicit_manual_entry()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        using var cancel = new CancellationTokenSource(); cancel.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            vault.UnlockForReviewAsync(cert, Scope, true, new Fingerprint(), cancel.Token, allowAccountOnly: true));
        Assert.Equal(0, cipher.Opens);
        var path = Assert.Single(Directory.GetFiles(Folder(files)));
        var record = File.ReadAllBytes(path); record[^1] ^= 1; File.WriteAllBytes(path, record);
        Assert.Null(await vault.UnlockForReviewAsync(cert, Scope, true, new Fingerprint()));
        Assert.False(vault.IsTrusted(cert, Scope));
    }

    [Fact]
    public async Task Trust_is_exact_scoped_monotonic_and_never_extended_by_reuse()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var files = new TestFiles();
        using var cipher = new Cipher();
        long now = 0;
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open, monotonicTicks: () => now);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        Assert.Equal(SyntheticPin, await vault.UnlockForReviewAsync(cert, Scope, true, new Fingerprint()));
        Assert.False(vault.IsTrusted(cert, Scope)); // Unlocking alone is not proof of the current card PIN.
        vault.Stage(cert, SyntheticPin, true, Scope, true); vault.Confirm(cert, SyntheticPin);
        Assert.True(vault.IsTrusted(cert, Scope));
        Assert.Null(vault.TryGet(cert, "mcp:other-client:session-1"));
        Assert.Null(vault.TryGet(Eid(identity.Second!), Scope));
        now = TimeSpan.FromMinutes(9).Ticks;
        Assert.Equal(SyntheticPin, vault.TryGet(cert, Scope));
        vault.Stage(cert, SyntheticPin, true, Scope, true); vault.Confirm(cert, SyntheticPin);
        now = TimeSpan.FromMinutes(10).Ticks;
        Assert.Null(vault.TryGet(cert, Scope));
    }

    [Fact]
    public async Task Clearing_while_biometric_verification_is_pending_prevents_late_release()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true); vault.Confirm(cert, SyntheticPin);
        var biometric = new Fingerprint { Pending = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        var release = vault.UnlockForReviewAsync(cert, Scope, true, biometric);
        vault.ClearTrust();
        biometric.Pending.SetResult(true);
        Assert.Null(await release);
        Assert.Equal(0, cipher.Opens);
    }

    [Fact]
    public void A_changed_PIN_removal_and_command_failure_end_every_matching_lease()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        vault.Stage(cert, SyntheticPin, true, Scope, true); vault.Confirm(cert, SyntheticPin);
        vault.Stage(cert, "1111", true);
        Assert.Null(vault.TryGet(cert, Scope));
        vault.Confirm(cert, "1111");
        vault.Stage(cert, "1111", true, Scope, true); vault.Confirm(cert, "1111");
        vault.Failed(cert, true);
        Assert.Null(vault.TryGet(cert, Scope));
        Assert.False(vault.HasSaved(cert));
        vault.Stage(cert, SyntheticPin, true, Scope, true); vault.Confirm(cert, SyntheticPin);
        Assert.True(vault.Forget(LegacyPinVault.Account(cert)));
        Assert.Empty(vault.SavedPins());
        Assert.False(vault.IsTrusted(cert, Scope));
    }
}

public sealed partial class LegacySigningTests
{
    [Theory]
    [InlineData("success")]
    [InlineData("wrong")]
    [InlineData("lost")]
    [InlineData("signature")]
    public void Saved_PINs_require_validated_card_signatures_and_never_retry_failed_commands(string scenario)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var records = new Dictionary<string, byte[]>();
        byte[] Protect(byte[] data, byte[] purpose)
        {
            var token = RandomNumberGenerator.GetBytes(32);
            records.Add(Convert.ToHexString(token), (byte[])data.Clone());
            return token;
        }
        byte[] Open(byte[] data, byte[] purpose) => (byte[])records[Convert.ToHexString(data)].Clone();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), Protect, Open);
        var tokens = new List<SimulatedIDPrime>();
        var service = Service(identity, pki, () =>
        {
            var token = new SimulatedIDPrime(identity, IDPrimeProfile.Md930)
            { LosePinAnswer = scenario == "lost", BadSignature = scenario == "signature" };
            tokens.Add(token); return token;
        });
        service.ExperimentalTokens = true; service.PinVault = vault;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        Assert.True(LegacyPinVault.IsEligible(selected));
        var supplied = scenario == "wrong" ? "1111" : SimulatedIDPrime.UserPin;
        byte[] Sign() => service.SignPdf(MinimalPdf(), selected, current =>
        { Assert.True(vault.Stage(current, supplied, true)); return supplied; });
        if (scenario == "success")
        {
            VerifyPdf(MinimalPdf(), Sign(), identity);
            Assert.True(vault.HasSaved(selected));
        }
        else { Assert.Throws<CardException>(() => Sign()); Assert.False(vault.HasSaved(selected)); }
        Assert.Equal(1, tokens.Sum(token => token.PinAttempts));
    }

    [Fact]
    public void A_dedicated_signature_PIN_is_never_saved_or_trusted()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (data, _) => (byte[])data.Clone(), (data, _) => (byte[])data.Clone());
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        service.ExperimentalTokens = true;
        var signature = Assert.Single(service.Certificates(SimulatedIDPrime.Name), cert => cert.UsesSignaturePin);
        Assert.False(LegacyPinVault.IsEligible(signature));
        Assert.False(vault.Stage(signature, SimulatedIDPrime.SignaturePin, true, "local:sign", true));
        Assert.False(vault.Confirm(signature, SimulatedIDPrime.SignaturePin));
        Assert.Empty(vault.SavedPins());
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava, "Fixture Java", "3BD518008131FE7D8073C82110F4")]
    [InlineData(TokenFamily.CryptoMate64, "Fixture ACS", "3BBE18000041052000A1B2C3D4E5F600009000")]
    public void Installed_client_PINs_remain_manual_even_with_a_desktop_vault(TokenFamily family, string reader, string atr)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (data, _) => (byte[])data.Clone(), (data, _) => (byte[])data.Clone());
        var provider = new Provider(identity, reader);
        var service = Service(identity, pki, () => new ReadOnlyTransport(reader, atr), _ => provider);
        service.ExperimentalTokens = service.SafeNetClientEnabled = service.CryptoMateClientEnabled = true;
        var selected = Assert.Single(service.Certificates(reader));
        Assert.Equal(family, selected.Family);
        Assert.False(LegacyPinVault.IsEligible(selected));
        Assert.False(vault.Stage(selected, FixturePin, true, "local:sign", true));
        Assert.Empty(vault.SavedPins());
        Assert.Equal(0, provider.LoginCount);
    }
}
