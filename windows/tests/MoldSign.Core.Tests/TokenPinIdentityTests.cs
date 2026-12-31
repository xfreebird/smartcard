using System.Security.Cryptography;
using MoldSign.Desktop;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class TokenPinIdentityTests
{
    internal sealed class Vault : IPinVault
    {
        internal readonly Dictionary<string, string> Values = [];
        internal bool RefuseDelete;
        internal TaskCompletionSource<string?>? PendingLoad;
        internal Action? BeforeDeleteAll;
        internal int LoadCalls;
        internal string? LoadedAccount;
        internal TaskCompletionSource? LookupStarted;
        internal Action? DuringSave;
        public void Save(string pin, string certificateSha1) { Values[certificateSha1] = pin; DuringSave?.Invoke(); }
        public bool Contains(string certificateSha1) => Values.ContainsKey(certificateSha1);
        public Task<string?> LoadAsync(string certificateSha1, string reason)
        {
            LoadCalls++;
            LoadedAccount = certificateSha1;
            LookupStarted?.TrySetResult();
            return PendingLoad?.Task ?? Task.FromResult(Values.GetValueOrDefault(certificateSha1));
        }
        public void Delete(string certificateSha1)
        {
            if (RefuseDelete) throw new IOException("Synthetic locked credential");
            Values.Remove(certificateSha1);
        }
        public void DeleteAll() { BeforeDeleteAll?.Invoke(); Values.Clear(); }
        public IReadOnlyList<string> SavedCards() => Values.Keys.ToArray();
    }

    [Fact]
    public void Accounts_bind_full_certificate_family_and_role_and_reject_mixed_sources()
    {
        using var identity = new TestIdentity(withSecond: true);
        var user = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var signature = user with { UsesSignaturePin = true };
        var epass = user with { IsIDPrime = false, IsEPass2003 = true };
        var renewal = user with { Der = identity.Second!.Certificate };
        var accounts = new[] { user, signature, epass, renewal }.Select(c => TokenPinIdentity.FromCertificate(c)!.Account).ToArray();
        Assert.Equal(4, accounts.Distinct().Count());
        Assert.Equal("token-v1:idprime:user:" + Convert.ToHexString(SHA256.HashData(identity.Certificate)).ToLowerInvariant(), accounts[0]);
        foreach (var account in accounts) Assert.Equal(account, TokenPinIdentity.Parse(account)!.Account);
        foreach (var refused in new[] { user with { IsIDPrime = false }, user with { IsSafeNetClient = true },
            user with { IsCryptoMateClient = true }, epass with { UsesSignaturePin = true }, user with { IsEPass2003 = true } })
            Assert.Null(TokenPinIdentity.FromCertificate(refused));
        Assert.Null(TokenPinIdentity.Parse(accounts[0][..^1]));
        Assert.Null(TokenPinIdentity.Parse(accounts[0].ToUpperInvariant()));
    }

    private static CertificateSummary ProviderCertificate(TestIdentity identity, string family) =>
        CertificateSummary.FromDer(identity.Certificate) with
        { IsIDPrime = family == "sac-mpass", IsSafeNetClient = family == "safenet-client", IsCryptoMateClient = family == "cryptomate-client" };

    [Theory]
    [InlineData("sac-mpass")]
    [InlineData("safenet-client")]
    [InlineData("cryptomate-client")]
    public async Task Provider_credentials_are_separate_and_each_reuse_reviews_before_protected_lookup(string family)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = ProviderCertificate(identity, family);
        var mpass = family == "sac-mpass";
        var account = TokenPinIdentity.FromCertificate(certificate, mpass)!;
        Assert.Equal($"token-v1:{family}:user:{certificate.Sha256.ToLowerInvariant()}", account.Account);
        Assert.Equal(account, TokenPinIdentity.Parse(account.Account));
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var decision = pins.BeginApproval(certificate, usesMpassSac: mpass).Approve("0000", remember: true);
        Assert.Empty(vault.Values);
        decision.TokenPinCompleted!(new(certificate, true, true)); // The verified-result boundary, never entry alone.
        var saved = Assert.Single(metadata.List());
        Assert.Equal(account, saved.Identity);
        Assert.True(saved.Certificate!.IsUsbToken);
        Assert.Empty(new SavedCards(Path.Combine(files.DirectoryPath, "Cards"), vault, b => b, b => b).List());
        var refused = await pins.BeginApproval(certificate, usesMpassSac: mpass).ReuseSavedAsync("fixture", _ => Task.FromResult(false));
        Assert.True(refused.IsCancelled);
        Assert.Equal(0, vault.LoadCalls);
        for (var i = 0; i < 2; i++)
        {
            var result = await pins.BeginApproval(certificate, usesMpassSac: mpass).ReuseSavedAsync("fixture", _ => Task.FromResult(true));
            Assert.Equal("0000", result.Pin);
            Assert.Equal(account.Account, vault.LoadedAccount);
        }
        Assert.Equal(2, vault.LoadCalls);
    }

    [Theory]
    [InlineData("sac-mpass")]
    [InlineData("safenet-client")]
    [InlineData("cryptomate-client")]
    public async Task Forget_during_provider_unlock_revokes_late_release_and_cannot_resurrect_metadata(string family)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = ProviderCertificate(identity, family);
        var mpass = family == "sac-mpass";
        var key = TokenPinIdentity.FromCertificate(certificate, mpass)!;
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        pins.BeginApproval(certificate, usesMpassSac: mpass).Approve("0000", true).TokenPinCompleted!(new(certificate, true, true));
        vault.PendingLoad = new(TaskCreationOptions.RunContinuationsAsynchronously);
        vault.LookupStarted = new(TaskCreationOptions.RunContinuationsAsynchronously);
        var approval = pins.BeginApproval(certificate, usesMpassSac: mpass);
        var pending = approval.ReuseSavedAsync("fixture", _ => Task.FromResult(true));
        await vault.LookupStarted.Task;
        Assert.True(metadata.Forget(key));
        vault.PendingLoad.SetResult("0000");
        Assert.True((await pending).IsCancelled);
        Assert.True(approval.Approve("0000", true).IsCancelled);
        Assert.Empty(vault.Values);
        Assert.Empty(metadata.List());
    }

    [Theory]
    [InlineData("success")]
    [InlineData("invalid")]
    [InlineData("unknown")]
    [InlineData("wrong")]
    [InlineData("blocked")]
    public void Mpass_service_commits_only_verified_provider_signatures_and_failure_revokes_only_that_source(string mode)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = ProviderCertificate(identity, "sac-mpass");
        var native = TokenPinIdentity.FromCertificate(certificate)!;
        var provider = TokenPinIdentity.FromCertificate(certificate, true)!;
        var vault = new Vault();
        vault.Save("native fixture", native.Account);
        vault.Save("0000", provider.Account);
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var backend = new MpassSacOperationTests.Backend(identity) { Outcome = mode };
        var service = IDPrimeTests.Service(() => throw new InvalidOperationException("No native PIN path"), identity, pki);
        service.SafeNetMpassEnabled = true;
        service.SyntheticMpassSac = _ => backend;
        var request = new MpassSacRequest("https://mpass.gov.md", "/sign/data", "Text", "Embedded", "XAdES-T", "SHA-1",
            "Fictional md940", identity.Certificate, [1, 2, 3], true, true);
        byte[] Sign() => service.SignMpassSac(request, review =>
        {
            Assert.True(review.UsesMpassSac);
            return pins.BeginApproval(review.Certificate, usesMpassSac: review.UsesMpassSac).Approve("0000", true);
        }, CancellationToken.None);
        if (mode == "success") { Assert.NotEmpty(Sign()); Assert.True(vault.Contains(provider.Account)); }
        else { Assert.Throws<CardException>(Sign); Assert.False(vault.Contains(provider.Account)); Assert.False(pins.CanLoad(certificate, true)); }
        Assert.Equal(1, backend.SignCalls);
        Assert.True(vault.Contains(native.Account));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void A_verified_token_signature_confirms_only_its_own_role_bound_saved_PIN(bool signatureRole)
    {
        using var identity = new TestIdentity(withSecond: true);
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var token = new SimulatedIDPrime(identity);
        var service = IDPrimeTests.Service(() => token, identity, pki);
        service.ExperimentalTokens = false; // Native support is stable and independent of optional clients.
        var selected = signatureRole ? identity.Second!.Certificate : identity.Certificate;
        service.SignDigestInfo(DigestInfo.Sha256("native credential fixture"u8), request =>
        {
            Assert.Empty(vault.Values);
            return pins.BeginApproval(request.Certificate).Approve(signatureRole ? SimulatedIDPrime.SignaturePin : SimulatedIDPrime.UserPin, remember: true);
        }, reader: SimulatedIDPrime.Name, expectedCertificateSha256: Convert.ToHexString(SHA256.HashData(selected)));
        Assert.Equal(1, token.PinAttempts);
        var saved = Assert.Single(metadata.List());
        Assert.Equal(signatureRole ? "signature" : "user", saved.Identity.Role);
        Assert.NotNull(saved.Certificate);
        Assert.Equal(selected, saved.Certificate.Der);
        Assert.Single(vault.Values);
        var cards = new SavedCards(Path.Combine(files.DirectoryPath, "Cards"), vault, b => b, b => b);
        Assert.Empty(cards.List());
        Assert.Empty(cards.RegisteredCertificates());
        Assert.True(metadata.Forget(saved.Identity));
        Assert.Empty(metadata.List());
    }

    [Theory]
    [InlineData("wrong")]
    [InlineData("lost")]
    [InlineData("signature")]
    public void Failed_or_indeterminate_PIN_attempts_erase_only_the_exact_account_and_never_retry(string failure)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!.Account;
        var vault = new Vault();
        vault.Save(SimulatedIDPrime.UserPin, account);
        vault.Save("other synthetic PIN", "different credential");
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var token = new SimulatedIDPrime(identity) { LosePinAnswer = failure == "lost", BadSignature = failure == "signature" };
        var service = IDPrimeTests.Service(() => token, identity, pki);
        Assert.Throws<CardException>(() => service.SignDigestInfo(DigestInfo.Sha256("native failure fixture"u8), request =>
            pins.BeginApproval(request.Certificate).Approve(failure == "wrong" ? "9999" : SimulatedIDPrime.UserPin, remember: true),
            reader: SimulatedIDPrime.Name, expectedCertificateSha256: certificate.Sha256));
        Assert.Equal(1, token.PinAttempts);
        Assert.False(vault.Contains(account));
        Assert.True(vault.Contains("different credential"));
        Assert.False(pins.CanLoad(certificate));
        Assert.False(new TokenPinSession(vault, metadata).CanLoad(certificate));
    }

    [Fact]
    public void Credential_deletion_failure_keeps_saved_reuse_blocked_in_memory_and_after_restart()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!.Account;
        var vault = new Vault { RefuseDelete = true };
        vault.Save("9999", account);
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var token = new SimulatedIDPrime(identity);
        var service = IDPrimeTests.Service(() => token, identity, pki);
        Assert.Throws<CardException>(() => service.SignDigestInfo(DigestInfo.Sha256("delete failure fixture"u8), request =>
            pins.BeginApproval(request.Certificate).Approve("9999", remember: true), reader: SimulatedIDPrime.Name,
            expectedCertificateSha256: certificate.Sha256));
        Assert.Equal(1, token.PinAttempts);
        Assert.True(vault.Contains(account));
        Assert.False(pins.CanLoad(certificate));
        Assert.False(new TokenPinSession(vault, metadata).CanLoad(certificate));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void EPass_native_credentials_follow_the_same_verified_save_and_unknown_outcome_policy(bool loseAnswer)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsEPass2003 = true };
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var token = new SimulatedEPass2003(identity) { LosePinResponse = loseAnswer };
        var service = EPass2003Tests.Service(() => token, identity, pki);
        service.ExperimentalTokens = false;
        void Sign() => service.SignDigestInfo(DigestInfo.Sha256("ePass credential fixture"u8), request =>
            pins.BeginApproval(request.Certificate).Approve(EPass2003Tests.SyntheticPin, remember: true), reader: SimulatedEPass2003.Name,
            expectedCertificateSha256: certificate.Sha256);
        if (loseAnswer)
        {
            vault.Save(EPass2003Tests.SyntheticPin, TokenPinIdentity.FromCertificate(certificate)!.Account);
            Assert.Throws<CardException>(Sign);
            Assert.Empty(vault.Values);
            Assert.False(pins.CanLoad(certificate));
        }
        else
        {
            Sign();
            var saved = Assert.Single(metadata.List());
            Assert.Equal("epass2003", saved.Identity.Family);
            Assert.Equal("user", saved.Identity.Role);
        }
        Assert.Equal(1, token.PinAttempts);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Forgetting_a_PIN_revokes_an_in_flight_remember_without_resurrecting_the_credential(bool all)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        vault.Save(SimulatedIDPrime.UserPin, account.Account);
        var pending = pins.BeginApproval(certificate).Approve(SimulatedIDPrime.UserPin, remember: true);
        if (all)
        {
            Assert.True(metadata.RevokePending());
            vault.DeleteAll();
        }
        else Assert.True(metadata.Forget(account));
        pending.TokenPinCompleted!(new(certificate, true, true));
        Assert.Empty(vault.Values);
        Assert.Empty(metadata.List());
        // Only a new explicit approval after removal can save it again.
        var next = pins.BeginApproval(certificate).Approve(SimulatedIDPrime.UserPin, remember: true);
        next.TokenPinCompleted!(new(certificate, true, true));
        Assert.Equal(SimulatedIDPrime.UserPin, vault.Values[account.Account]);
    }

    [Theory]
    [InlineData("forget", false)]
    [InlineData("forget", true)]
    [InlineData("all", false)]
    [InlineData("all", true)]
    [InlineData("cancel", false)]
    [InlineData("cancel", true)]
    public async Task Removal_or_cancellation_while_PIN_or_Hello_is_pending_rejects_the_late_result(string action, bool hello)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cancellation = new CancellationTokenSource();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var vault = new Vault();
        var metadata = new TokenPinStore(folder, vault);
        var pins = new TokenPinSession(vault, metadata);
        var input = new TaskCompletionSource<string?>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (hello)
        {
            vault.Save(SimulatedIDPrime.UserPin, account.Account);
            Assert.True(metadata.Remember(certificate));
            vault.PendingLoad = input;
        }
        async Task<ConsentResult> Request()
        {
            // This is captured when the request enters, before dispatch, a PIN window, or Hello.
            var authority = pins.BeginApproval(certificate, cancellation.Token);
            var result = await (hello ? vault.LoadAsync(account.Account, "Synthetic Hello") : input.Task);
            return authority.Approve(result!, remember: true);
        }
        var pending = Request();
        Assert.False(pending.IsCompleted);
        if (action == "all") Assert.True(metadata.ForgetAll());
        else if (action == "forget") Assert.True(metadata.Forget(account));
        else cancellation.Cancel();
        input.SetResult(SimulatedIDPrime.UserPin); // A platform prompt can report success after cancellation/removal.
        Assert.True((await pending).IsCancelled);
        if (action == "cancel" && hello)
        {
            Assert.Equal(SimulatedIDPrime.UserPin, vault.Values[account.Account]);
            Assert.Single(Directory.GetFiles(folder, "*.json"));
        }
        else
        {
            Assert.Empty(vault.Values);
            Assert.Empty(Directory.GetFiles(folder, "*.json"));
        }
        var next = pins.BeginApproval(certificate).Approve(SimulatedIDPrime.UserPin, remember: true);
        Assert.False(next.IsCancelled);
        next.TokenPinCompleted!(new(certificate, true, true));
        Assert.Single(vault.Values);
        Assert.Single(metadata.List());
    }

    [Fact]
    public void Cancellation_after_approval_but_before_verified_completion_cannot_publish_a_credential_or_metadata()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cancellation = new CancellationTokenSource();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var vault = new Vault();
        var metadata = new TokenPinStore(folder, vault);
        var pins = new TokenPinSession(vault, metadata);
        var pending = pins.BeginApproval(certificate, cancellation.Token).Approve(SimulatedIDPrime.UserPin, remember: true);
        cancellation.Cancel();
        pending.TokenPinCompleted!(new(certificate, true, true));
        Assert.Empty(vault.Values);
        Assert.Empty(metadata.List());
        Assert.Empty(Directory.GetFiles(folder, "*.json"));
    }

    [Fact]
    public void Global_revocation_also_rejects_an_authority_for_a_new_account_with_no_saved_PIN()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var files = new TestFiles();
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var vault = new Vault();
        var metadata = new TokenPinStore(folder, vault);
        var pins = new TokenPinSession(vault, metadata);
        var certificate = CertificateSummary.FromDer(identity.Second!.Certificate) with { IsIDPrime = true, UsesSignaturePin = true };
        var authority = pins.BeginApproval(certificate);
        Assert.True(metadata.RevokePending());
        vault.DeleteAll();
        Assert.True(authority.Approve(SimulatedIDPrime.SignaturePin, remember: true).IsCancelled);
        Assert.Empty(vault.Values);
        Assert.Empty(Directory.GetFiles(folder, "*.json"));
    }

    [Fact]
    public void A_prompt_cannot_acquire_new_authority_midway_through_DeleteAll()
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsEPass2003 = true };
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        TokenPinApproval? duringDeletion = null;
        vault.BeforeDeleteAll = () => duringDeletion = pins.BeginApproval(certificate);
        Assert.True(metadata.ForgetAll());
        Assert.NotNull(duringDeletion);
        Assert.False(duringDeletion.IsCurrent);
        Assert.True(duringDeletion.Approve(EPass2003Tests.SyntheticPin, remember: true).IsCancelled);
        Assert.True(pins.BeginApproval(certificate).IsCurrent);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Saved_native_reuse_requires_explicit_review_before_any_protected_lookup(bool accepted)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true, UsesSignaturePin = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var vault = new Vault { PendingLoad = new(TaskCreationOptions.RunContinuationsAsynchronously),
            LookupStarted = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        vault.Save(SimulatedIDPrime.SignaturePin, account.Account);
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var review = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var result = pins.BeginApproval(certificate).ReuseSavedAsync("Synthetic origin/document/role review", _ => review.Task);
        Assert.Equal(0, vault.LoadCalls);
        Assert.False(result.IsCompleted);
        review.SetResult(accepted);
        if (accepted)
        {
            await vault.LookupStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
            Assert.Equal(account.Account, vault.LoadedAccount);
            Assert.False(result.IsCompleted);
            vault.PendingLoad.SetResult(SimulatedIDPrime.SignaturePin);
            Assert.Equal(SimulatedIDPrime.SignaturePin, (await result).Pin);
            Assert.Equal(1, vault.LoadCalls);
        }
        else
        {
            Assert.True((await result).IsCancelled);
            Assert.Equal(0, vault.LoadCalls);
        }
    }

    [Theory]
    [InlineData("forget", false)]
    [InlineData("all", false)]
    [InlineData("cancel", false)]
    [InlineData("forget", true)]
    [InlineData("all", true)]
    [InlineData("cancel", true)]
    public async Task Saved_review_and_late_Hello_keep_the_original_revocable_authority(string action, bool inHello)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cancellation = new CancellationTokenSource();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var vault = new Vault { PendingLoad = new(TaskCreationOptions.RunContinuationsAsynchronously),
            LookupStarted = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        vault.Save(SimulatedIDPrime.UserPin, account.Account);
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var metadata = new TokenPinStore(folder, vault);
        Assert.True(metadata.Remember(certificate));
        var pins = new TokenPinSession(vault, metadata);
        var review = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var pending = pins.BeginApproval(certificate, cancellation.Token).ReuseSavedAsync("Synthetic review", _ => review.Task);
        if (inHello)
        {
            review.SetResult(true);
            await vault.LookupStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
        }
        if (action == "forget") Assert.True(metadata.Forget(account));
        else if (action == "all") Assert.True(metadata.ForgetAll());
        else cancellation.Cancel();
        review.TrySetResult(true);
        vault.PendingLoad.SetResult(SimulatedIDPrime.UserPin);
        Assert.True((await pending).IsCancelled);
        Assert.Equal(inHello ? 1 : 0, vault.LoadCalls);
        if (action != "cancel")
        {
            Assert.Empty(vault.Values);
            Assert.Empty(metadata.List());
            Assert.Empty(Directory.GetFiles(folder, "*.json"));
        }
    }

    [Fact]
    public void Remember_default_for_a_native_PIN_does_not_cross_certificate_family_or_role()
    {
        using var identity = new TestIdentity(withSecond: true);
        using var files = new TestFiles();
        var user = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var vault = new Vault();
        vault.Save(SimulatedIDPrime.UserPin, TokenPinIdentity.FromCertificate(user)!.Account);
        var pins = new TokenPinSession(vault, new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault));
        Assert.True(pins.HasSaved(user));
        Assert.False(pins.HasSaved(user with { UsesSignaturePin = true }));
        Assert.False(pins.HasSaved(user with { IsIDPrime = false, IsEPass2003 = true }));
        Assert.False(pins.HasSaved(user with { Der = identity.Second!.Certificate }));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Disposing_the_UI_timeout_link_does_not_hide_later_operation_or_shutdown_cancellation(bool shutdown)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var operation = new CancellationTokenSource();
        using var stopping = new CancellationTokenSource();
        var uiTimeout = CancellationTokenSource.CreateLinkedTokenSource(operation.Token, stopping.Token);
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var vault = new Vault();
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var metadata = new TokenPinStore(folder, vault);
        var pins = new TokenPinSession(vault, metadata);
        var pending = pins.BeginApproval(certificate, uiTimeout.Token, operation.Token, stopping.Token)
            .Approve(SimulatedIDPrime.UserPin, remember: true);
        uiTimeout.Dispose(); // Consent returned; the verified signature has not completed yet.
        (shutdown ? stopping : operation).Cancel();
        pending.TokenPinCompleted!(new(certificate, true, true));
        Assert.Empty(vault.Values);
        Assert.Empty(Directory.GetFiles(folder, "*.json"));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task A_PIN_invalidated_during_review_or_Hello_is_not_released_even_when_credential_deletion_fails(bool inHello)
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var vault = new Vault { RefuseDelete = true, PendingLoad = new(TaskCreationOptions.RunContinuationsAsynchronously),
            LookupStarted = new(TaskCreationOptions.RunContinuationsAsynchronously) };
        vault.Save(SimulatedIDPrime.UserPin, account.Account);
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        Assert.True(metadata.Remember(certificate));
        var pins = new TokenPinSession(vault, metadata);
        var review = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var pending = pins.BeginApproval(certificate).ReuseSavedAsync("Synthetic review", _ => review.Task);
        if (inHello)
        {
            review.SetResult(true);
            await vault.LookupStarted.Task.WaitAsync(TimeSpan.FromSeconds(5));
        }
        var token = new SimulatedIDPrime(identity);
        var service = IDPrimeTests.Service(() => token, identity, pki);
        Assert.Throws<CardException>(() => service.SignDigestInfo(DigestInfo.Sha256("parallel failure fixture"u8), request =>
            pins.BeginApproval(request.Certificate).Approve("9999", remember: true), reader: SimulatedIDPrime.Name,
            expectedCertificateSha256: certificate.Sha256));
        Assert.Equal(1, token.PinAttempts);
        review.TrySetResult(true);
        vault.PendingLoad.SetResult(SimulatedIDPrime.UserPin);
        Assert.True((await pending).IsCancelled);
        Assert.Equal(inHello ? 1 : 0, vault.LoadCalls);
        Assert.True(vault.Contains(account.Account));
        Assert.False(pins.HasSaved(certificate));
        Assert.False(new TokenPinSession(vault, metadata).HasSaved(certificate));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task Cancellation_during_a_blocked_credential_write_rolls_back_PIN_and_metadata_or_blocks_failed_deletion(bool refuseDelete)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        using var cancellation = new CancellationTokenSource();
        using var release = new ManualResetEventSlim();
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var account = TokenPinIdentity.FromCertificate(certificate)!;
        var vault = new Vault { RefuseDelete = refuseDelete, DuringSave = () =>
        {
            started.TrySetResult();
            if (!release.Wait(TimeSpan.FromSeconds(10))) throw new TimeoutException("Synthetic store was not released.");
        } };
        var folder = Path.Combine(files.DirectoryPath, "TokenPins");
        var metadata = new TokenPinStore(folder, vault);
        var pins = new TokenPinSession(vault, metadata);
        var approval = pins.BeginApproval(certificate, cancellation.Token).Approve(SimulatedIDPrime.UserPin, remember: true);
        var save = Task.Run(() => approval.TokenPinCompleted!(new(certificate, true, true)));
        await started.Task.WaitAsync(TimeSpan.FromSeconds(10));
        cancellation.Cancel();
        release.Set();
        await save; // Storage failure cannot change a signature that already verified.
        Assert.Equal(refuseDelete, vault.Contains(account.Account));
        Assert.Empty(Directory.GetFiles(folder, "*.json"));
        Assert.False(pins.HasSaved(certificate));
        Assert.False(new TokenPinSession(vault, metadata).HasSaved(certificate));
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void Forget_or_DeleteAll_revokes_the_PIN_cached_for_later_native_batch_documents(bool all)
    {
        using var identity = new TestIdentity();
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var calls = 0;
        using var batch = new BatchConsentSession(certificate.Sha1, "Tu",
            [new("first.pdf", "PAdES-T"), new("second.pdf", "PAdES-T")], request =>
            { calls++; return pins.BeginApproval(request.Certificate).Approve(SimulatedIDPrime.UserPin, remember: true); });
        ConsentRequest Request(string name) => new() { Certificate = certificate, Requester = "Tu", Documents = [name], Format = "PAdES-T" };
        var first = batch.Request(Request("first.pdf"));
        first.TokenPinCompleted!(new(certificate, true, true));
        if (all) Assert.True(metadata.ForgetAll());
        else Assert.True(metadata.Forget(TokenPinIdentity.FromCertificate(certificate)!));
        Assert.True(batch.Request(Request("second.pdf")).IsCancelled);
        Assert.Equal(1, calls);
        Assert.Empty(vault.Values);
    }

    [Fact]
    public void Revocation_after_consent_and_the_first_enabled_check_is_rechecked_immediately_before_native_VERIFY()
    {
        using var identity = new TestIdentity();
        using var pki = new FakePki(identity);
        using var files = new TestFiles();
        var certificate = CertificateSummary.FromDer(identity.Certificate) with { IsIDPrime = true };
        var vault = new Vault();
        var metadata = new TokenPinStore(Path.Combine(files.DirectoryPath, "TokenPins"), vault);
        var pins = new TokenPinSession(vault, metadata);
        var token = new SimulatedIDPrime(identity);
        var service = IDPrimeTests.Service(() => token, identity, pki);
        var revoked = false;
        service.Progress += (_, step) =>
        {
            if (step != SigningStep.Signing || revoked) return;
            revoked = true;
            Assert.True(metadata.Forget(TokenPinIdentity.FromCertificate(certificate)!));
        };
        var error = Assert.Throws<CardException>(() => service.SignDigestInfo(DigestInfo.Sha256("pre-VERIFY revocation fixture"u8), request =>
            pins.BeginApproval(request.Certificate).Approve(SimulatedIDPrime.UserPin, remember: true), reader: SimulatedIDPrime.Name,
            expectedCertificateSha256: certificate.Sha256));
        Assert.Equal(CardErrorKind.Cancelled, error.Kind);
        Assert.True(revoked);
        Assert.Equal(0, token.PinAttempts);
        Assert.Empty(vault.Values);
    }
}
