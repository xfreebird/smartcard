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

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Batch_reuse_survives_own_confirmation_but_not_an_intervening_PIN_revocation(bool remember)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var app = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        using var cli = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        var items = Enumerable.Range(0, 3).Select(i =>
            new LegacyBatchItem(i + ".pdf", new(), new string('A', 64))).ToArray();
        var requests = 0;
        using var batch = new LegacyBatchConsent(cert, items, (live, shown) =>
        {
            requests++;
            Assert.Equal(3, shown.Count);
            Assert.True(app.Stage(live, SyntheticPin, remember));
            return SyntheticPin;
        }, app);
        Assert.Equal(SyntheticPin, batch.Request(0, cert));
        Assert.True(app.Confirm(cert, SyntheticPin));
        Assert.Equal(SyntheticPin, batch.Request(1, cert));
        Assert.True(cli.Forget(cert));
        Assert.Null(batch.Request(2, cert));
        Assert.True(batch.IsEnded);
        Assert.Equal(1, requests);
        Assert.Equal(0, cipher.Opens);
    }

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

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void A_lease_ends_when_another_instance_forgets_or_replaces_the_credential(bool remember)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        long now = 0;
        using var desktop = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open, monotonicTicks: () => now);
        using var other = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        void Grant()
        {
            Assert.True(desktop.Stage(cert, SyntheticPin, remember, Scope, true));
            Assert.True(desktop.Confirm(cert, SyntheticPin));
        }
        Grant();
        Assert.Equal(remember, desktop.HasRecord(cert));
        now = TimeSpan.FromMinutes(9).Ticks;
        Grant(); // The same PIN again: the lease survives the rewritten record without a new ten minutes.
        Assert.Equal(SyntheticPin, desktop.TryGet(cert, Scope));
        now = TimeSpan.FromMinutes(10).Ticks;
        Assert.False(desktop.IsTrusted(cert, Scope));
        Grant();
        Assert.True(desktop.IsTrusted(cert, Scope));
        Assert.True(other.Forget(cert));
        Assert.False(desktop.IsTrusted(cert, Scope));
        Assert.Null(desktop.TryGet(cert, Scope));
        Assert.False(desktop.HasRecord(cert));
        Grant();
        Assert.True(other.Stage(cert, "1111", true));
        Assert.True(other.Confirm(cert, "1111"));
        Assert.Null(desktop.TryGet(cert, Scope));
        Assert.Equal(0, cipher.Opens);
    }

    [Theory]
    [InlineData("remove")]
    [InlineData("replace")]
    [InlineData("generation")]
    public void A_deleted_or_modified_record_or_generation_ends_lease_use_without_decrypting(string operation)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        var folder = Folder(files);
        using var app = new LegacyPinVault(folder, cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        var saved = operation != "generation";
        Assert.True(app.Stage(cert, SyntheticPin, saved, Scope, true));
        Assert.True(app.Confirm(cert, SyntheticPin));
        Assert.True(app.IsTrusted(cert, Scope));
        var path = saved ? Assert.Single(Directory.GetFiles(folder, "*.pin"))
            : Assert.Single(Directory.GetFiles(Path.Combine(folder, "Revisions"), "*.rev"));
        if (operation == "replace")
        {
            var record = File.ReadAllBytes(path);
            record[^1] ^= 1;
            File.WriteAllBytes(path, record);
        }
        else File.Delete(path);
        Assert.Null(app.TryGet(cert, Scope));
        Assert.False(app.IsTrusted(cert, Scope));
        Assert.Equal(0, cipher.Opens);
    }

    [Theory]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public void A_first_ever_staged_choice_cannot_be_confirmed_after_another_instance_forgets(bool remember, bool trust)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        byte[] Never(byte[] data, byte[] purpose) => throw new InvalidOperationException("Revocation never handles a PIN.");
        using var desktop = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        using var cli = new LegacyPinVault(Folder(files), Never, Never);
        var cert = Eid(identity);
        var failures = 0;
        desktop.SaveFailed += () => failures++;

        Assert.True(desktop.Stage(cert, SyntheticPin, remember, Scope, trust));
        // No record yet, but the choice is already bound to a marker.
        Assert.False(desktop.HasRecord(cert));
        Assert.Single(Directory.GetFiles(Path.Combine(Folder(files), "Revisions")));

        Assert.True(cli.Forget(cert));
        Assert.False(desktop.Confirm(cert, SyntheticPin));
        Assert.Equal(1, failures);
        Assert.False(desktop.HasRecord(cert));
        Assert.False(desktop.IsTrusted(cert, Scope));
        Assert.Empty(desktop.SavedPins());

        // A new explicit choice after the revocation can be confirmed.
        Assert.True(desktop.Stage(cert, SyntheticPin, remember, Scope, trust));
        Assert.True(desktop.Confirm(cert, SyntheticPin));
        Assert.Equal(remember, desktop.HasSaved(cert));
        Assert.Equal(trust, desktop.IsTrusted(cert, Scope));
        Assert.Equal(0, cipher.Opens);
    }

    [Fact]
    public void Revocation_treats_only_provably_absent_storage_as_nothing_to_revoke()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var cert = Eid(identity);
        byte[] Never(byte[] data, byte[] purpose) => throw new InvalidOperationException("Revocation never handles a PIN.");
        using var absent = new LegacyPinVault(Folder(files), Never, Never);
        Assert.True(absent.Forget(cert));
        Assert.False(Directory.Exists(Folder(files))); // Nothing is written when nothing can be revoked.
        // A file occupying the folder path is not an absent folder. Directory.Exists alone would miss it.
        var unreachable = Path.Combine(files.DirectoryPath, "Blocker");
        File.WriteAllBytes(unreachable, Array.Empty<byte>());
        Assert.False(Directory.Exists(unreachable));
        using var blocked = new LegacyPinVault(unreachable, Never, Never);
        Assert.False(blocked.Forget(cert));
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
