using System.Security.Cryptography;
using MoldSign.Core.PhoneSigner;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed class LegacyPhoneStorePersistenceTests
{
    private static string Folder(TestFiles files) => Path.Combine(files.DirectoryPath, "isolated-phones");
    private static PhoneSignerPeer Peer(string name = "Synthetic phone", byte[]? certificate = null) =>
        new(new PhoneSignerIdentityKey().PublicKey, name, DateTimeOffset.FromUnixTimeSeconds(1700000000), certificate);
    private static LegacyPhoneStore Store(string folder, PersistenceFixture envelope) => new(folder, envelope.Protect);

    [Fact]
    public void A_fresh_store_creates_one_protected_identity_and_reopens_authenticated_pairings()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        using var signer = new TestIdentity();
        var store = Store(folder, envelope);
        Assert.True(store.Verified); Assert.Empty(store.Peers);
        Assert.False(Directory.Exists(folder));
        var key = Assert.IsType<PhoneSignerIdentityKey>(store.Identity());
        Assert.Same(key, store.Identity());
        var peer = Peer("Telefon sintetic șț 🔐", signer.Certificate);
        store.Save([peer]);
        Assert.Equal(new[] { "identity", "pairings" }, Directory.GetFiles(folder).Select(Path.GetFileName).Order().ToArray());
        var sealedKey = File.ReadAllBytes(Path.Combine(folder, "identity"));
        Assert.False(sealedKey.AsSpan().IndexOf(key.Export()) >= 0);
        Assert.Contains(("identity", true), envelope.Calls);
        Assert.Contains(("pairings", true), envelope.Calls);
        var reopened = Store(folder, envelope);
        Assert.True(reopened.Verified);
        var restored = Assert.Single(reopened.Peers);
        Assert.Equal(peer.Key, restored.Key);
        Assert.Equal(peer.Name, restored.Name);
        Assert.Equal(peer.PairedAt, restored.PairedAt);
        Assert.Equal(signer.Certificate, restored.Certificate);
        Assert.Equal(key.PublicKey, Assert.IsType<PhoneSignerIdentityKey>(reopened.Identity()).PublicKey);
        Assert.Contains(("identity", false), envelope.Calls);
        Assert.Contains(("pairings", false), envelope.Calls);
        // The token that holds the certificate is remembered with it, and pairings without one keep the first format.
        reopened.Save([restored with { Token = TokenFamily.EPass2003 }, Peer("Second")]);
        var withToken = Store(folder, envelope);
        Assert.True(withToken.Verified);
        Assert.Equal(new TokenFamily?[] { TokenFamily.EPass2003, null }, withToken.Peers.Select(p => p.Token).ToArray());
        // A new store without the last-announced certificate is valid too.
        reopened.Save([restored with { Certificate = null }]);
        Assert.Null(Assert.Single(Store(folder, envelope).Peers).Certificate);
    }

    [Fact]
    public void Reset_forgets_both_files_but_does_not_remove_unrelated_files()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope);
        var key = Assert.IsType<PhoneSignerIdentityKey>(store.Identity()).PublicKey;
        store.Save([Peer()]);
        var unrelated = Path.Combine(folder, "keep.txt"); File.WriteAllText(unrelated, "untouched");
        store.Reset();
        Assert.Empty(store.Peers);
        Assert.Equal("untouched", File.ReadAllText(unrelated));
        Assert.False(File.Exists(Path.Combine(folder, "identity")));
        Assert.False(File.Exists(Path.Combine(folder, "pairings")));
        var reopened = Store(folder, envelope);
        Assert.True(reopened.Verified);
        Assert.NotEqual(key, Assert.IsType<PhoneSignerIdentityKey>(reopened.Identity()).PublicKey);
    }

    [Fact]
    public void Partial_deletion_is_not_treated_as_a_verified_empty_pairing_list()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope); Assert.NotNull(store.Identity()); store.Save([Peer()]);
        File.Delete(Path.Combine(folder, "pairings"));
        var missingList = Store(folder, envelope);
        Assert.False(missingList.Verified); Assert.Empty(missingList.Peers);
        store.Save([Peer()]); File.Delete(Path.Combine(folder, "identity"));
        var missingIdentity = Store(folder, envelope);
        Assert.False(missingIdentity.Verified); Assert.Empty(missingIdentity.Peers);
    }

    [Theory]
    [InlineData("identity")]
    [InlineData("pairings")]
    public void Damaged_protection_never_restores_a_trusted_peer_or_replaces_the_evidence(string damaged)
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope); Assert.NotNull(store.Identity()); store.Save([Peer()]);
        var path = Path.Combine(folder, damaged); var bytes = File.ReadAllBytes(path); bytes[^1] ^= 1;
        File.WriteAllBytes(path, bytes);
        var reopened = Store(folder, envelope);
        Assert.False(reopened.Verified); Assert.Empty(reopened.Peers);
        if (damaged == "identity") Assert.Null(reopened.Identity());
        Assert.Equal(bytes, File.ReadAllBytes(path));
    }

    [Fact]
    public void Pairings_are_bound_to_the_local_identity_and_protection_purpose()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope); var identity = Assert.IsType<PhoneSignerIdentityKey>(store.Identity());
        store.Save([Peer()]);
        var identityPath = Path.Combine(folder, "identity");
        var otherKey = new PhoneSignerIdentityKey();
        File.WriteAllBytes(identityPath, envelope.Protect("identity", otherKey.Export(), true));
        var swapped = Store(folder, envelope);
        Assert.False(swapped.Verified); Assert.Empty(swapped.Peers);
        // The matching key authenticated for the wrong purpose cannot become the identity;
        // only the purpose differs from the accepted control below.
        var misbound = envelope.Protect("pairings", identity.Export(), true);
        File.WriteAllBytes(identityPath, misbound);
        var misboundKey = Store(folder, envelope);
        Assert.False(misboundKey.Verified); Assert.Empty(misboundKey.Peers); Assert.Null(misboundKey.Identity());
        Assert.Equal(misbound, File.ReadAllBytes(identityPath));
        // A correctly authenticated envelope of the wrong purpose cannot become an identity.
        var pairings = File.ReadAllBytes(Path.Combine(folder, "pairings"));
        File.WriteAllBytes(identityPath, pairings);
        var wrongPurpose = Store(folder, envelope);
        Assert.False(wrongPurpose.Verified); Assert.Empty(wrongPurpose.Peers); Assert.Null(wrongPurpose.Identity());
        Assert.Equal(pairings, File.ReadAllBytes(identityPath));
        // Control: the same key under its own purpose is trusted again, so the
        // rejections above are caused by the binding and not by the scaffolding.
        File.WriteAllBytes(identityPath, envelope.Protect("identity", identity.Export(), true));
        var rebound = Store(folder, envelope);
        Assert.True(rebound.Verified); Assert.Single(rebound.Peers);
        // Another protector instance (another profile key) cannot open either file.
        var foreign = Store(folder, new PersistenceFixture());
        Assert.False(foreign.Verified); Assert.Empty(foreign.Peers); Assert.Null(foreign.Identity());
    }

    [Fact]
    public void Refused_persistence_preserves_the_previous_pairing_and_leaves_no_temporary_files()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var reject = false;
        byte[] Protect(string name, byte[] data, bool seal) => reject && seal
            ? throw new CryptographicException("Synthetic profile failure") : envelope.Protect(name, data, seal);
        var store = new LegacyPhoneStore(folder, Protect);
        Assert.NotNull(store.Identity()); var original = Peer(); store.Save([original]);
        var before = File.ReadAllBytes(Path.Combine(folder, "pairings"));
        reject = true; store.Save([Peer("another phone")]);
        Assert.Equal(original.Key, Assert.Single(store.Peers).Key);
        Assert.Equal(before, File.ReadAllBytes(Path.Combine(folder, "pairings")));
        Assert.Equal(original.Key, Assert.Single(Store(folder, envelope).Peers).Key);
        Assert.Equal(new[] { "identity", "pairings" }, Directory.GetFiles(folder).Select(Path.GetFileName).Order().ToArray());
        var deniedFolder = Path.Combine(files.DirectoryPath, "denied");
        var denied = new LegacyPhoneStore(deniedFolder, (_, _, _) => throw new CryptographicException());
        Assert.Null(denied.Identity()); Assert.Empty(denied.Peers);
        Assert.False(Directory.Exists(deniedFolder));
    }

    [Fact]
    public void Saving_before_identity_or_above_the_peer_bound_never_publishes_a_store()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope);
        store.Save([Peer()]); Assert.False(Directory.Exists(folder));
        Assert.NotNull(store.Identity());
        store.Save(Enumerable.Repeat(Peer(), 257).ToArray());
        Assert.False(File.Exists(Path.Combine(folder, "pairings"))); Assert.Empty(store.Peers);
    }

    [Theory]
    [InlineData("version")]
    [InlineData("negative-count")]
    [InlineData("count-limit")]
    [InlineData("invalid-key")]
    [InlineData("duplicate-key")]
    [InlineData("empty-name")]
    [InlineData("long-name")]
    [InlineData("negative-certificate")]
    [InlineData("large-certificate")]
    [InlineData("truncated-certificate")]
    [InlineData("trailing")]
    [InlineData("timestamp")]
    public void Authenticated_but_malformed_pairings_do_not_become_trusted(string fault)
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var store = Store(folder, envelope); var identity = Assert.IsType<PhoneSignerIdentityKey>(store.Identity());
        var peer = Peer();
        byte[] Plain(string kind) => PersistenceFixture.Binary(w =>
        {
            w.Write(kind == "version" ? 2 : 1); w.Write(identity.PublicKey);
            // Over-limit lists are complete and otherwise valid, so only the bound can reject them.
            var rows = kind switch { "count-limit" => 257, "duplicate-key" => 2, _ => 1 };
            w.Write(kind == "negative-count" ? -1 : rows);
            for (var row = 0; row < rows; row++)
            {
                w.Write(kind == "invalid-key" ? new byte[33] : kind == "count-limit" ? Peer().Key : peer.Key);
                w.Write(kind switch { "empty-name" => "", "long-name" => new string('x', 201), _ => peer.Name });
                w.Write(kind == "timestamp" ? long.MaxValue : peer.PairedAt.ToUnixTimeSeconds());
                var certificate = kind switch { "negative-certificate" => -1, "large-certificate" => 16385, "truncated-certificate" => 3, _ => 0 };
                w.Write(certificate);
                // The oversized certificate is fully present, so it is not rejected as truncated.
                if (kind == "large-certificate") w.Write(new byte[certificate]);
            }
            if (kind == "trailing") w.Write((byte)0);
        });
        var path = Path.Combine(folder, "pairings");
        // Control: the same hand-built encoding without a fault is trusted.
        File.WriteAllBytes(path, envelope.Protect("pairings", Plain("none"), true));
        var control = Store(folder, envelope);
        Assert.True(control.Verified); Assert.Equal(peer.Key, Assert.Single(control.Peers).Key);
        var encrypted = envelope.Protect("pairings", Plain(fault), true);
        File.WriteAllBytes(path, encrypted);
        var reopened = Store(folder, envelope);
        Assert.False(reopened.Verified); Assert.Empty(reopened.Peers);
        Assert.Equal(encrypted, File.ReadAllBytes(path));
    }

    [Fact]
    public void Oversized_or_linked_files_fail_closed_without_following_the_store_target()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        Directory.CreateDirectory(folder);
        var pairings = Path.Combine(folder, "pairings"); File.WriteAllBytes(pairings, new byte[1024 * 1024 + 1]);
        Assert.False(Store(folder, envelope).Verified);
        Assert.Empty(envelope.Calls);
        File.Delete(pairings);
        var target = Path.Combine(files.DirectoryPath, "target"); Directory.CreateDirectory(target);
        var targetFile = Path.Combine(target, "pairings"); File.WriteAllBytes(targetFile, [1, 2, 3]);
        File.CreateSymbolicLink(pairings, targetFile);
        var linkedFile = Store(folder, envelope);
        Assert.False(linkedFile.Verified); Assert.Empty(linkedFile.Peers);
        // The link is refused before its target is read or handed to the protector.
        Assert.Empty(envelope.Calls);
        // A save over the link fails after the temporary file exists: nothing is written
        // through the link, the link is not replaced and the temporary file is removed.
        Assert.NotNull(linkedFile.Identity()); linkedFile.Save([Peer()]);
        Assert.Empty(linkedFile.Peers);
        Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(targetFile));
        Assert.True((File.GetAttributes(pairings) & FileAttributes.ReparsePoint) != 0);
        Assert.Equal(new[] { "identity", "pairings" }, Directory.GetFiles(folder).Select(Path.GetFileName).Order().ToArray());
        envelope.Calls.Clear();
        var link = Path.Combine(files.DirectoryPath, "linked-store"); Directory.CreateSymbolicLink(link, target);
        var linkedFolder = Store(link, envelope);
        Assert.False(linkedFolder.Verified); Assert.Empty(linkedFolder.Peers);
        Assert.Empty(envelope.Calls);
        Assert.Null(linkedFolder.Identity());
        linkedFolder.Reset();
        Assert.Equal(new byte[] { 1, 2, 3 }, File.ReadAllBytes(targetFile));
        Assert.Equal("pairings", Path.GetFileName(Assert.Single(Directory.GetFiles(target))));
    }

    [Fact]
    public void Unsealed_identity_buffers_are_cleared_after_import()
    {
        using var files = new TestFiles(); var envelope = new PersistenceFixture(); var folder = Folder(files);
        var first = Store(folder, envelope); var key = Assert.IsType<PhoneSignerIdentityKey>(first.Identity()); first.Save([Peer()]);
        byte[]? openedKey = null;
        byte[] Protect(string name, byte[] bytes, bool seal)
        {
            var result = envelope.Protect(name, bytes, seal);
            if (name == "identity" && !seal) openedKey = result;
            return result;
        }
        var reopened = new LegacyPhoneStore(folder, Protect);
        Assert.True(reopened.Verified);
        Assert.NotNull(openedKey);
        Assert.All(openedKey, value => Assert.Equal((byte)0, value));
        Assert.Equal(key.PublicKey, Assert.IsType<PhoneSignerIdentityKey>(reopened.Identity()).PublicKey);
    }
}
