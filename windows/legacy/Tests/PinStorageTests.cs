using System.Security.Cryptography;
using System.Text;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class PinStorageTests
{
    private const string Scope = "web:https://fixture.example";
    private const string SyntheticPin = "0000";

    internal sealed class Cipher : IDisposable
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

    internal sealed class Fingerprint : IBiometricVerifier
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
    [InlineData(null, false)]
    [InlineData(TokenFamily.EPass2003, false)]
    [InlineData(TokenFamily.IdPrime, false)]
    [InlineData(TokenFamily.IdPrime, true)]
    public async Task Change_saved_PIN_replaces_only_its_own_account_and_never_reads_the_old_value(TokenFamily? family, bool signature)
    {
        const string replacement = "13572468";
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = LegacyCertificate.Saved(identity.Certificate, family, signature); // disconnected
        var account = LegacyPinVault.Account(cert);
        // Nothing is saved for this account: there is nothing to change.
        Assert.Null(vault.BeginReplacement(account, () => true));
        var accounts = new[] { LegacyCertificate.Saved(identity.Certificate, null, false), LegacyCertificate.Saved(identity.Certificate, TokenFamily.EPass2003, false),
            LegacyCertificate.Saved(identity.Certificate, TokenFamily.IdPrime, false), LegacyCertificate.Saved(identity.Certificate, TokenFamily.IdPrime, true) };
        foreach (var other in accounts) { Assert.True(vault.Stage(other, "00000000", true)); Assert.True(vault.Confirm(other, "00000000")); }
        var ready = true;
        Assert.Null(vault.BeginReplacement(account, () => false));
        var change = vault.BeginReplacement(account, () => ready)!;
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Invalid, change.Save(replacement, "13572460"));
        ready = false;
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Withdrawn, change.Save(replacement, replacement));
        ready = true;
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Saved, change.Save(replacement, replacement));
        Assert.Equal(0, cipher.Opens);
        Assert.Equal(4, vault.SavedPins().Count);
        foreach (var other in accounts)
            Assert.Equal(LegacyPinVault.Account(other) == account ? replacement : "00000000",
                await vault.UnlockForReviewAsync(other, Scope, false, new Fingerprint()));
    }

    [Fact]
    public void Change_saved_PIN_is_withdrawn_when_the_PIN_was_deleted_or_replaced_and_a_refused_write_is_no_success()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        var refuse = false;
        using var vault = new LegacyPinVault(Folder(files), (plain, purpose) => refuse ? throw new CryptographicException() : cipher.Seal(plain, purpose), cipher.Open);
        using var other = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = LegacyCertificate.Saved(identity.Certificate, TokenFamily.EPass2003, false);
        var account = LegacyPinVault.Account(cert);
        void Remember(string pin) { Assert.True(other.Stage(cert, pin, true)); Assert.True(other.Confirm(cert, pin)); }
        Remember("00000000");
        var change = vault.BeginReplacement(account, () => true)!;
        Assert.True(other.Forget(cert));
        Assert.False(change.IsAvailable);
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Withdrawn, change.Save("13572468", "13572468"));
        Assert.False(other.HasRecord(cert));

        Remember("00000000");
        change = vault.BeginReplacement(account, () => true)!;
        Remember("24681357");
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Withdrawn, change.Save("13572468", "13572468"));

        change = vault.BeginReplacement(account, () => true)!;
        refuse = true;
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Failed, change.Save("13572468", "13572468"));
        Assert.False(vault.HasSaved(cert)); // what is left is not used either
        refuse = false;
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Saved, change.Save("13572468", "13572468"));
        Assert.True(vault.HasSaved(cert));

        change = vault.BeginReplacement(account, () => true)!;
        change.Withdraw();
        Assert.Equal(MoldSign.Desktop.SavedPinOutcome.Withdrawn, change.Save("24681357", "24681357"));
    }

    [Fact]
    public void Installed_client_PINs_can_only_be_deleted()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var vault = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        foreach (var family in new[] { TokenFamily.SafeNetJava, TokenFamily.CryptoMate64 })
        {
            var cert = LegacyCertificate.Saved(identity.Certificate, family, false);
            Assert.True(vault.Stage(cert, "00000000", true));
            Assert.True(vault.Confirm(cert, "00000000"));
            Assert.Null(vault.BeginReplacement(LegacyPinVault.Account(cert), () => true));
            Assert.True(vault.Forget(cert));
        }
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

    [Theory]
    [InlineData("forget", false)]
    [InlineData("forget", true)]
    [InlineData("other", false)]
    [InlineData("other", true)]
    [InlineData("clear", false)]
    [InlineData("clear", true)]
    [InlineData("cancel", false)]
    [InlineData("cancel", true)]
    public async Task Prompt_authority_is_captured_before_delayed_manual_or_biometric_results(string action, bool biometric)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var cancellation = new CancellationTokenSource();
        using var app = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        using var other = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        var result = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var verifier = new Fingerprint { Pending = result };
        async Task<bool> Request()
        {
            var authority = app.BeginApproval(cert, cancellation.Token)!;
            // A manual PIN can wait on typing; manual ten-minute trust can wait on fingerprint authentication.
            var accepted = await (biometric ? verifier.VerifyAsync(cancellation.Token) : result.Task);
            return accepted && authority.Stage(SyntheticPin, remember: true, Scope, trustForTenMinutes: true);
        }
        var pending = Request();
        Assert.False(pending.IsCompleted);
        if (action == "forget") Assert.True(app.Forget(cert));
        else if (action == "other") Assert.True(other.Forget(cert));
        else if (action == "clear") app.ClearTrust();
        else cancellation.Cancel();
        result.SetResult(true);
        Assert.False(await pending);
        Assert.False(app.Confirm(cert, SyntheticPin));
        Assert.False(app.HasSaved(cert));
        Assert.False(app.IsTrusted(cert, Scope));
        Assert.Empty(app.SavedPins());
        Assert.Empty(Directory.GetFiles(Folder(files), "*.pin"));
        Assert.True(app.BeginApproval(cert)!.Stage(SyntheticPin, remember: true, Scope, trustForTenMinutes: true));
        Assert.True(app.Confirm(cert, SyntheticPin));
        Assert.True(app.HasSaved(cert));
        Assert.True(app.IsTrusted(cert, Scope));
        Assert.Equal(0, cipher.Opens);
    }

    [Fact]
    public void Cancellation_after_staging_cannot_confirm_a_saved_PIN_or_trust()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        using var cancellation = new CancellationTokenSource();
        using var app = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        var cert = Eid(identity);
        Assert.True(app.BeginApproval(cert, cancellation.Token)!.Stage(SyntheticPin, remember: true, Scope, trustForTenMinutes: true));
        cancellation.Cancel();
        Assert.False(app.Confirm(cert, SyntheticPin));
        Assert.Empty(app.SavedPins());
        Assert.False(app.IsTrusted(cert, Scope));
        Assert.Empty(Directory.GetFiles(Folder(files), "*.pin"));
    }

    [Fact]
    public async Task Cancellation_inside_the_protector_cannot_publish_a_PIN_record_or_lease()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cancellation = new CancellationTokenSource();
        var cert = Eid(identity);
        byte[] Protect(byte[] bytes, byte[] purpose) { cancellation.Cancel(); return (byte[])bytes.Clone(); }
        using var app = new LegacyPinVault(Folder(files), Protect, (bytes, _) => bytes);
        Assert.True(app.BeginApproval(cert, cancellation.Token)!.Stage(SyntheticPin, true, Scope, true));
        Assert.False(app.Confirm(cert, SyntheticPin));
        Assert.Empty(app.SavedPins());
        Assert.Empty(Directory.GetFiles(Folder(files), "*.pin"));
        Assert.False(app.IsTrusted(cert, Scope));
        using var restarted = new LegacyPinVault(Folder(files), (bytes, _) => bytes, (bytes, _) => throw new InvalidOperationException());
        Assert.False(restarted.HasSaved(cert));
        Assert.Null(await restarted.UnlockForReviewAsync(cert, Scope, false, new Fingerprint()));
    }

    [Fact]
    public async Task A_failed_credential_erase_is_blocked_after_restart_without_opening_the_PIN()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cipher = new Cipher();
        var refuse = false;
        using var app = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open, delete: path =>
        { if (refuse) throw new IOException("Synthetic locked PIN file"); File.Delete(path); });
        var cert = Eid(identity);
        Assert.True(app.Stage(cert, SyntheticPin, true));
        Assert.True(app.Confirm(cert, SyntheticPin));
        refuse = true;
        app.Failed(cert, pinMayHaveBeenSent: true);
        Assert.Single(Directory.GetFiles(Folder(files), "*.pin"));
        using var restarted = new LegacyPinVault(Folder(files), cipher.Seal, cipher.Open);
        Assert.False(restarted.HasSaved(cert));
        Assert.False(Assert.Single(restarted.SavedPins()).Available);
        Assert.Null(await restarted.UnlockForReviewAsync(cert, Scope, false, new Fingerprint()));
        Assert.Equal(0, cipher.Opens);
    }
}

public sealed partial class LegacySigningTests
{
    [Fact]
    public async Task A_dedicated_signature_PIN_cannot_create_a_plaintext_lease_and_requires_each_protected_lookup()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var cipher = new PinStorageTests.Cipher();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), cipher.Seal, cipher.Open);
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name), cert => cert.UsesSignaturePin);
        const string scope = "local:signature-fixture";
        Assert.True(vault.Stage(selected, SimulatedIDPrime.SignaturePin, true, scope, trustForTenMinutes: true));
        Assert.True(vault.Confirm(selected, SimulatedIDPrime.SignaturePin));
        Assert.False(vault.IsTrusted(selected, scope));
        Assert.Null(vault.TryGet(selected, scope));
        var verifier = new PinStorageTests.Fingerprint();
        Assert.Equal(SimulatedIDPrime.SignaturePin, await vault.UnlockForReviewAsync(selected, scope, true, verifier));
        Assert.Equal(SimulatedIDPrime.SignaturePin, await vault.UnlockForReviewAsync(selected, scope, true, verifier));
        Assert.Equal(2, verifier.Verifications);
        Assert.Equal(2, cipher.Opens);
        Assert.False(vault.IsTrusted(selected, scope));
    }

    [Fact]
    public void Native_user_batch_forgetting_stops_the_next_document_before_another_PIN_attempt()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), (b, _) => (byte[])b.Clone(), (b, _) => (byte[])b.Clone());
        var tokens = new List<SimulatedIDPrime>();
        var service = Service(identity, pki, () => { var token = new SimulatedIDPrime(identity, IDPrimeProfile.Md930); tokens.Add(token); return token; });
        service.PinVault = vault;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var calls = 0;
        using var batch = new LegacyBatchConsent(selected,
            [new("first.pdf", new(), new string('A', 64)), new("second.pdf", new(), new string('B', 64))], (live, _) =>
            { calls++; Assert.True(vault.Stage(live, SimulatedIDPrime.UserPin, true)); return SimulatedIDPrime.UserPin; }, vault);
        Assert.NotEmpty(service.SignPdf(MinimalPdf(), selected, live => batch.Request(0, live)));
        Assert.True(vault.Forget(selected));
        var error = Assert.Throws<CardException>(() => service.SignPdf(MinimalPdf(), selected, live => batch.Request(1, live)));
        Assert.Equal(CardErrorKind.Cancelled, error.Kind);
        Assert.Equal(1, calls);
        Assert.Equal(1, tokens.Sum(token => token.PinAttempts));
    }

    [Fact]
    public void Native_revocation_between_consent_and_driver_login_is_checked_before_VERIFY()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), (b, _) => (byte[])b.Clone(), (b, _) => (byte[])b.Clone());
        var tokens = new List<SimulatedIDPrime>();
        var service = Service(identity, pki, () => { var token = new SimulatedIDPrime(identity, IDPrimeProfile.Md930); tokens.Add(token); return token; });
        service.PinVault = vault;
        var selected = Assert.Single(service.Certificates(SimulatedIDPrime.Name));
        var error = Assert.Throws<CardException>(() => service.SignSnapshot("", MinimalPdf(), selected,
            live => { Assert.True(vault.Stage(live, SimulatedIDPrime.UserPin, true)); return SimulatedIDPrime.UserPin; }, new(),
            beforePin: () => Assert.True(vault.Forget(selected))));
        Assert.Equal(CardErrorKind.Cancelled, error.Kind);
        Assert.Equal(0, tokens.Sum(token => token.PinAttempts));
    }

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
    public void A_dedicated_signature_PIN_is_saved_in_its_own_role_and_still_needs_per_document_approval()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (data, _) => (byte[])data.Clone(), (data, _) => (byte[])data.Clone());
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        service.ExperimentalTokens = true;
        service.PinVault = vault;
        var signature = Assert.Single(service.Certificates(SimulatedIDPrime.Name), cert => cert.UsesSignaturePin);
        var user = Assert.Single(service.Certificates(SimulatedIDPrime.Name), cert => !cert.UsesSignaturePin);
        Assert.True(LegacyPinVault.IsEligible(signature));
        Assert.StartsWith("token-v1:idprime:signature:", LegacyPinVault.Account(signature));
        var approvals = 0;
        var items = new[] { new LegacyBatchItem("first.pdf", new(), new string('A', 64)), new LegacyBatchItem("second.pdf", new(), new string('B', 64)) };
        using var batch = new LegacyBatchConsent(signature, items, (live, shown) =>
        {
            approvals++;
            Assert.Single(shown);
            Assert.True(vault.Stage(live, SimulatedIDPrime.SignaturePin, remember: true));
            return SimulatedIDPrime.SignaturePin;
        }, vault);
        for (var index = 0; index < 2; index++)
        {
            var current = index;
            Assert.NotEmpty(service.SignPdf(MinimalPdf(), signature, live => batch.Request(current, live)));
        }
        Assert.Equal(2, approvals);
        Assert.True(vault.HasSaved(signature));
        Assert.False(vault.HasSaved(user));
        Assert.True(Assert.Single(vault.SavedPins()).UsesSignaturePin);
    }

    [Fact]
    public async Task Previous_native_user_records_keep_their_DPAPI_purpose_and_migrate_only_after_a_verified_signature()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var cipher = new PinStorageTests.Cipher();
        var folder = Path.Combine(files.DirectoryPath, "Pins");
        Directory.CreateDirectory(folder);
        using var vault = new LegacyPinVault(folder, cipher.Seal, cipher.Open);
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        service.ExperimentalTokens = true;
        service.PinVault = vault;
        var choices = service.Certificates(SimulatedIDPrime.Name);
        var user = Assert.Single(choices, cert => !cert.UsesSignaturePin);
        var signature = Assert.Single(choices, cert => cert.UsesSignaturePin);
        var der = user.CopyDer();
        var oldAccount = Hex.Encode(SHA256.HashData([2, .. der]));
        byte[] plain;
        using (var stream = new MemoryStream())
        {
            using (var writer = new BinaryWriter(stream, Encoding.ASCII, leaveOpen: true))
            {
                writer.Write(0x314E4950); writer.Write((byte)1); writer.Write((byte)2);
                writer.Write(der.Length); writer.Write(der);
                var bytes = Encoding.ASCII.GetBytes(SimulatedIDPrime.UserPin);
                writer.Write(bytes.Length); writer.Write(bytes);
            }
            plain = stream.ToArray();
        }
        var sealedPin = cipher.Seal(plain, Encoding.ASCII.GetBytes("eSemnBun signing PIN v1:" + oldAccount));
        var oldPath = Path.Combine(folder, oldAccount + ".pin");
        using (var stream = File.Create(oldPath))
        using (var writer = new BinaryWriter(stream))
        {
            writer.Write(0x314E4950); writer.Write((byte)1); writer.Write((byte)2);
            writer.Write(DateTime.UtcNow.Ticks); writer.Write(der.Length); writer.Write(der);
            writer.Write(sealedPin.Length); writer.Write(sealedPin);
        }
        Assert.True(vault.HasSaved(user));
        Assert.False(vault.HasSaved(signature));
        Assert.StartsWith("token-v1:idprime:user:", Assert.Single(vault.SavedPins()).Account);
        Assert.Equal(SimulatedIDPrime.UserPin, await vault.UnlockForReviewAsync(user, null, false, new PinStorageTests.Fingerprint()));
        Assert.True(File.Exists(oldPath));
        Assert.NotEmpty(service.SignPdf(MinimalPdf(), user, live =>
        {
            Assert.True(vault.Stage(live, SimulatedIDPrime.UserPin, remember: true));
            return SimulatedIDPrime.UserPin;
        }));
        Assert.False(File.Exists(oldPath));
        Assert.True(vault.HasSaved(user));
        Assert.False(vault.HasSaved(signature));
        Assert.Equal(SimulatedIDPrime.UserPin, await vault.UnlockForReviewAsync(user, null, false, new PinStorageTests.Fingerprint()));
        Assert.True(vault.Forget(user));
        Assert.Empty(vault.SavedPins());
    }

    [Theory]
    [InlineData(TokenFamily.SafeNetJava, "Fixture Java", "3BD518008131FE7D8073C82110F4")]
    [InlineData(TokenFamily.CryptoMate64, "Fixture ACS", "3BBE18000041052000A1B2C3D4E5F600009000")]
    public async Task Installed_client_PINs_save_after_verification_and_require_each_protected_lookup(TokenFamily family, string reader, string atr)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (data, _) => (byte[])data.Clone(), (data, _) => (byte[])data.Clone());
        var provider = new Provider(identity, reader);
        var service = Service(identity, pki, () => new ReadOnlyTransport(reader, atr), _ => provider);
        service.PinVault = vault;
        service.ExperimentalTokens = service.SafeNetClientEnabled = service.CryptoMateClientEnabled = true;
        var selected = Assert.Single(service.Certificates(reader));
        Assert.Equal(family, selected.Family);
        Assert.True(LegacyPinVault.IsEligible(selected));
        Assert.Empty(vault.SavedPins());
        Assert.NotEmpty(service.SignPdf(MinimalPdf(), selected, live =>
        {
            Assert.True(vault.Stage(live, FixturePin, true, "local:sign", true));
            Assert.Empty(vault.SavedPins());
            return FixturePin;
        }));
        var saved = Assert.Single(vault.SavedPins());
        Assert.StartsWith(family == TokenFamily.SafeNetJava ? "token-v1:safenet-client:user:" : "token-v1:cryptomate-client:user:", saved.Account);
        var verifier = new PinStorageTests.Fingerprint();
        Assert.Equal(FixturePin, await vault.UnlockForReviewAsync(selected, "local:sign", true, verifier));
        Assert.Equal(FixturePin, await vault.UnlockForReviewAsync(selected, "local:sign", true, verifier));
        Assert.Equal(2, verifier.Verifications);
        Assert.False(vault.IsTrusted(selected, "local:sign"));
        Assert.Null(vault.TryGet(selected, "local:sign"));
        Assert.Equal(1, provider.LoginCount);
    }

    [Theory]
    [InlineData("success")]
    [InlineData("invalid")]
    [InlineData("unknown")]
    [InlineData("wrong")]
    [InlineData("blocked")]
    public async Task Mpass_saved_PIN_has_a_separate_profile_and_only_verified_success_can_commit(string mode)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        using var cipher = new PinStorageTests.Cipher();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"), cipher.Seal, cipher.Open);
        var service = Service(identity, pki, () => new SimulatedIDPrime(identity));
        service.PinVault = vault;
        var native = Assert.Single(service.Certificates(SimulatedIDPrime.Name), cert => !cert.UsesSignaturePin);
        var provider = native.ForMpassCredential();
        Assert.False(native.UsesMpassSacPin);
        Assert.StartsWith("token-v1:sac-mpass:user:", LegacyPinVault.Account(provider));
        Assert.NotEqual(LegacyPinVault.Account(native), LegacyPinVault.Account(provider));
        Assert.True(vault.Stage(native, SimulatedIDPrime.UserPin, true));
        Assert.True(vault.Confirm(native, SimulatedIDPrime.UserPin));
        Assert.False(vault.HasSaved(provider));
        if (mode != "success")
        {
            Assert.True(vault.Stage(provider, "0000", true));
            Assert.True(vault.Confirm(provider, "0000"));
        }
        var backend = new MpassSacOperationTests.Backend(identity, native.Reader) { Outcome = mode };
        service.SyntheticMpassSac = _ => backend;
        service.SafeNetMpassEnabled = true;
        var request = new MpassSacRequest("https://mpass.gov.md", "/sign/data", "Text", "Embedded", "XAdES-T", "SHA-1",
            native.Reader, identity.Certificate, [1, 2, 3], true, true);
        byte[] Sign() => service.SignMpassSac(request, native, shown =>
        {
            Assert.True(shown.UsesMpassSacPin);
            Assert.Equal(mode != "success", vault.HasSaved(shown));
            Assert.True(vault.Stage(shown, "0000", true, "web:https://mpass.gov.md", true));
            return "0000";
        }, CancellationToken.None);
        if (mode == "success")
        {
            Assert.NotEmpty(Sign());
            Assert.True(vault.HasSaved(provider));
            var verifier = new PinStorageTests.Fingerprint();
            Assert.Equal("0000", await vault.UnlockForReviewAsync(provider, "web:https://mpass.gov.md", true, verifier));
            Assert.Equal("0000", await vault.UnlockForReviewAsync(provider, "web:https://mpass.gov.md", true, verifier));
            Assert.Equal(2, verifier.Verifications);
            Assert.False(vault.IsTrusted(provider, "web:https://mpass.gov.md"));
            Assert.Null(vault.TryGet(provider, "web:https://mpass.gov.md"));
            Assert.True(Assert.Single(vault.SavedPins(), entry => entry.UsesMpassSacPin).Available);
            Assert.True(vault.Forget(provider));
        }
        else { Assert.Throws<CardException>(Sign); Assert.False(vault.HasSaved(provider)); }
        Assert.True(vault.HasSaved(native));
        Assert.Equal(1, backend.SignCalls);
        Assert.False(vault.Confirm(provider, "0000"));
    }
}
