using System.Security.Cryptography;
using MoldSign.Cli;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

public sealed partial class EPass2003Tests
{
    [Fact]
    public void Both_certificates_in_one_reader_sign_with_the_selected_key_independent_of_file_order()
    {
        using var first = new TestIdentity(withSecond: true);
        var second = first.Second!;
        using var pki = new FakePki(first);
        var info = Bytes("digestInfo");
        var signatures = new List<byte[]>();
        foreach (var (chosen, other, handle) in new[] { (first, second, 0xA020), (second, first, 0xA040) })
        {
            using var token = new SimulatedEPass2003(first);
            var files = token.Objects.Files;
            // Swap the two certificate EFs. Their IDs and RSA moduli still link them to the correct keys.
            (files[0x24C0], files[0x24C1]) = (files[0x24C1], files[0x24C0]);
            var service = Service(token, first, pki);
            var fingerprint = Convert.ToHexString(SHA256.HashData(chosen.Certificate));
            var (signature, summary) = service.SignDigestInfo(info, request =>
            {
                Assert.Equal(chosen.Certificate, request.Certificate.Der);
                Assert.Equal(0, token.PinAttempts);
                return ConsentResult.WithPin(SyntheticPin);
            }, reader: token.ReaderName, expectedCertificateSha256: fingerprint.ToLowerInvariant());
            Assert.Equal(fingerprint, summary.Sha256);
            Assert.Equal((ushort?)handle, token.SelectedHandle);
            Assert.Equal(1, token.PinAttempts);
            Assert.True(chosen.Key.VerifyHash(info[^32..], signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
            Assert.False(other.Key.VerifyHash(info[^32..], signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
            signatures.Add(signature);
        }
        Assert.NotEqual(signatures[0], signatures[1]);
        Assert.Equal(1, first.SignCalls);
        Assert.Equal(1, second.SignCalls);
    }

    [Fact]
    public void Discovery_lists_all_current_certificates_and_requires_an_explicit_live_choice()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        using var token = new SimulatedEPass2003(pair);
        token.Objects.Files.Remove(0x2420); // The optional map is absent, each ID has exactly one pair.
        var service = Service(token, pair, pki);
        var entries = service.ListCards([token.ReaderName]);
        Assert.Equal(2, entries.Count);
        Assert.All(entries, e => Assert.Equal(token.ReaderName, e.Reader));
        var ids = entries.Select(e => e.Certificate).ToArray();
        Assert.All(ids, c => Assert.True(c.IsEPass2003));
        Assert.Equal(ids[0].CommonName, ids[1].CommonName);
        Assert.NotEqual(ids[0].Sha256, ids[1].Sha256);
        Assert.Equal(0, token.PinAttempts);

        var wallet = new CardWallet();
        var card = Assert.Single(wallet.Apply([new(token.ReaderName, SlotState.Card, 1)]));
        Assert.True(wallet.CompleteRead(card, ids));
        Assert.True(wallet.Selected!.NeedsSelection);
        Assert.False(wallet.Selected.IsReading);
        Assert.Null(wallet.Selected.Certificate);
        Assert.False(wallet.SelectCertificate(card, new string('0', 64)));
        Assert.True(wallet.SelectCertificate(card, ids[1].Sha256));
        Assert.Equal(ids[1].Der, wallet.Selected.Certificate!.Der);
        Assert.False(wallet.Selected.NeedsSelection);
        var replacement = Assert.Single(wallet.Apply([new(token.ReaderName, SlotState.Card, 2)]));
        Assert.False(wallet.SelectCertificate(card, ids[0].Sha256));
        Assert.Null(replacement.Certificate);
    }

    [Fact]
    public void Expired_container_is_skipped_and_never_substituted_for_the_requested_certificate()
    {
        using var pair = new TestIdentity(withSecond: true, expired: true);
        using var token = new SimulatedEPass2003(pair);
        var card = Open(token, pair);
        Assert.Equal(pair.Second!.Certificate, Assert.Single(card.Certificates));
        Assert.Equal(pair.Second.Certificate, card.Certificate);
        Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), SyntheticPin, pair.Certificate));
        Assert.Equal(0, token.PinAttempts);
        using var current = new SimulatedEPass2003(pair);
        var currentCard = Open(current, pair);
        var signature = currentCard.Sign(Bytes("digestInfo"), SyntheticPin, currentCard.Certificate);
        Assert.Equal((ushort?)0xA040, current.SelectedHandle);
        Assert.True(pair.Second.Key.VerifyHash(Bytes("digestInfo")[^32..], signature, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1));
        Assert.Equal(0, pair.SignCalls);
    }

    [Fact]
    public void Missing_unknown_or_conflicting_selections_stop_before_consent_or_login()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        using var discovery = new SimulatedEPass2003(pair);
        var card = Open(discovery, pair);
        Assert.Equal(2, card.Certificates.Count);
        Assert.Throws<CardException>(() => { _ = card.Certificate; });
        Assert.Equal(0, discovery.PinAttempts);
        var first = CertificateSummary.FromDer(pair.Certificate);
        var second = CertificateSummary.FromDer(pair.Second!.Certificate);
        (string? Sha1, string? Sha256)[] requests = [(null, null), (first.Sha1, null),
            (null, new string('0', 64)), (first.Sha1, second.Sha256)];
        foreach (var (sha1, sha256) in requests)
        {
            using var token = new SimulatedEPass2003(pair);
            var service = Service(token, pair, pki);
            var error = Assert.Throws<CardException>(() => service.SignDigestInfo(Bytes("digestInfo"),
                _ => throw new InvalidOperationException("Unresolved certificate reached consent"),
                reader: token.ReaderName, expectedCertificateSha256: sha256, expectedCertificateSha1: sha1));
            Assert.Equal(CardErrorKind.CardChanged, error.Kind);
            Assert.Equal(0, token.PinAttempts);
        }
        Assert.Equal(0, pki.TimestampRequests);
    }

    [Fact]
    public void Pin_warning_is_shared_by_containers_for_one_insertion_only()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var pki = new FakePki(pair);
        const string reader = SimulatedEPass2003.Name;
        var first = CertificateSummary.FromDer(pair.Certificate).Sha256;
        var second = CertificateSummary.FromDer(pair.Second!.Certificate).Sha256;
        var info = Bytes("digestInfo");
        var sessions = new List<SimulatedEPass2003>();
        var service = Service(() =>
        {
            var session = new SimulatedEPass2003(pair);
            sessions.Add(session);
            return session;
        }, pair, pki);

        service.UpdateReaderSlots([new(reader, SlotState.Card, 1)]);
        var wrong = Assert.Throws<CardException>(() => service.SignDigestInfo(info, request =>
        {
            Assert.Null(request.RemainingAttempts);
            return ConsentResult.WithPin("not-the-test-pin");
        }, reader: reader, expectedCertificateSha256: first));
        Assert.Equal(CardErrorKind.WrongPin, wrong.Kind);
        Assert.Equal(1, Assert.Single(sessions).PinAttempts);
        Assert.Equal(2, service.TokenRemainingAttempts(reader));
        Assert.Null(service.TokenRemainingAttempts("Another reader"));

        service.UpdateReaderSlots([new(reader, SlotState.Card, 1)]);
        var cancelled = Assert.Throws<CardException>(() => service.SignDigestInfo(info, request =>
        {
            Assert.Equal(2, request.RemainingAttempts);
            return ConsentResult.Cancelled;
        }, reader: reader, expectedCertificateSha256: second));
        Assert.Equal(CardErrorKind.Cancelled, cancelled.Kind);
        Assert.Equal(0, sessions[^1].PinAttempts);
        Assert.Equal(2, service.TokenRemainingAttempts(reader));
        Assert.Throws<CardException>(() => service.SignDigestInfo(info, _ => throw new InvalidOperationException(),
            reader: reader, expectedCertificateSha256: new string('0', 64)));
        Assert.Equal(0, sessions[^1].PinAttempts);
        Assert.Equal(2, service.TokenRemainingAttempts(reader));

        var lost = Assert.Throws<CardException>(() => service.SignDigestInfo(info, request =>
        {
            Assert.Equal(2, request.RemainingAttempts);
            sessions[^1].LosePinResponse = true;
            return ConsentResult.WithPin(SyntheticPin);
        }, reader: reader, expectedCertificateSha256: second));
        Assert.Equal(CardErrorKind.CardNotResponding, lost.Kind);
        Assert.Equal(1, sessions[^1].PinAttempts);
        Assert.Equal(2, service.TokenRemainingAttempts(reader));
        service.SignDigestInfo(info, request =>
        {
            Assert.Equal(2, request.RemainingAttempts);
            return ConsentResult.WithPin(SyntheticPin);
        }, reader: reader, expectedCertificateSha256: second);
        Assert.Null(service.TokenRemainingAttempts(reader));

        foreach (var replacement in new ReaderSlot[][]
        {
            [new(reader, SlotState.Card, 2)], [new(reader, SlotState.Empty, 2)],
        })
        {
            var blocked = Assert.Throws<CardException>(() => service.SignDigestInfo(info, request =>
            {
                Assert.Null(request.RemainingAttempts);
                sessions[^1].Blocked = true;
                return ConsentResult.WithPin(SyntheticPin);
            }, reader: reader, expectedCertificateSha256: first));
            Assert.Equal(CardErrorKind.PinBlocked, blocked.Kind);
            Assert.Equal(0, service.TokenRemainingAttempts(reader));
            service.UpdateReaderSlots(replacement);
            Assert.Null(service.TokenRemainingAttempts(reader));
        }
        Assert.All(sessions, session => Assert.True(session.Disposed));
    }

    [Fact]
    public void Changed_key_binding_for_the_same_certificate_stops_before_pin()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var token = new SimulatedEPass2003(pair);
        var card = Open(token, pair);
        var files = token.Objects.Files;
        // Swap both handle pairs, keeping the container map consistent but changing the selected binding.
        foreach (var file in new ushort[] { 0x2480, 0x24A0 })
        {
            var next = (ushort)(file + 1);
            (files[file][^4], files[next][^4]) = (files[next][^4], files[file][^4]);
        }
        var error = Assert.Throws<CardException>(() => card.Sign(Bytes("digestInfo"), SyntheticPin, pair.Certificate));
        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Equal(0, token.PinAttempts);
    }

    [Fact]
    public void Cli_lists_both_choices_and_exports_only_the_exact_requested_certificate()
    {
        using var pair = new TestIdentity(withSecond: true);
        using var token = new SimulatedEPass2003(pair);
        using var pki = new FakePki(pair);
        using var files = new TestFiles();
        var summaries = Service(token, pair, pki).Certificates(token.ReaderName);
        var target = Path.Combine(files.DirectoryPath, "selected.der");
        string[] args = ["cert", "--experimental-tokens", "--epass2003", "--reader", token.ReaderName];
        using var output = new StringWriter();
        var host = new CliHost
        {
            In = TextReader.Null, Out = output, Error = TextWriter.Null,
            IsInputRedirected = () => false, GetEnvironmentVariable = _ => null,
            PromptHidden = _ => throw new InvalidOperationException("Certificate listing requested a PIN"),
            Cards = new NoHardware(),
        };
        Assert.Equal(0, CliApp.ShowCertificates(host, CliOptions.Parse(args), summaries));
        Assert.All(summaries, cert => Assert.Contains(cert.Sha256, output.ToString(), StringComparison.OrdinalIgnoreCase));
        var ambiguous = CliOptions.Parse([.. args, "--out", target]);
        Assert.Throws<UsageException>(() => CliApp.ShowCertificates(host, ambiguous, summaries));
        var unknown = CliOptions.Parse([.. args, "--out", target, "--signing-certificate", new string('0', 64)]);
        Assert.Throws<CardException>(() => CliApp.ShowCertificates(host, unknown, summaries));
        Assert.False(File.Exists(target));
        output.GetStringBuilder().Clear();
        var selected = CliOptions.Parse([.. args, "--out", target, "--signing-certificate", summaries[1].Sha256]);
        Assert.Equal(0, CliApp.ShowCertificates(host, selected, summaries));
        Assert.Equal(summaries[1].Der, File.ReadAllBytes(target));
        Assert.DoesNotContain(summaries[0].Sha256, output.ToString(), StringComparison.OrdinalIgnoreCase);
        Assert.Equal(0, token.PinAttempts);
    }

    [Fact]
    public void Ambiguous_map_duplicate_id_and_duplicate_key_are_rejected_without_login()
    {
        using var pair = new TestIdentity(withSecond: true);
        void Reject(Action<Dictionary<ushort, byte[]>> change)
        {
            using var token = new SimulatedEPass2003(pair);
            change(token.Objects.Files);
            Assert.Throws<CardException>(() => Open(token, pair));
            Assert.Equal(0, token.PinAttempts);
        }
        Reject(files => files[0x2420][32] = 0x20); // Same private handle in two pairs
        Reject(files => files[0x2420][36] = 0); // Same public handle in two pairs
        Reject(files => (files[0x2420][32], files[0x2420][56]) = (files[0x2420][56], files[0x2420][32]));
        Reject(files => files[0x2420] = files[0x2420][..75]);
        Reject(files =>
        {
            var secondId = Enumerable.Range(21, 20).Select(i => (byte)i).ToArray();
            foreach (var file in new ushort[] { 0x2481, 0x24A1, 0x24C1 })
            {
                var offset = files[file].AsSpan().IndexOf(secondId);
                Assert.True(offset >= 0);
                for (var i = 0; i < 20; i++) files[file][offset + i] = (byte)(i + 1);
            }
        });
        var duplicates = new EPass2003Files(pair.Certificate, pair.Certificate);
        Assert.Throws<CardException>(() =>
            EPass2003Objects.LoadAll(duplicates.Directory(), (file, _) => duplicates.Files[file]));
    }
}
