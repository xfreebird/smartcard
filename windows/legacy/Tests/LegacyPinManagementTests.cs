using System.Security.Cryptography;
using MoldSign.Desktop;
using static MoldSign.Core.Tests.CosmoXCardTests;
using static MoldSign.Core.Tests.SigningCoreTests;

namespace MoldSign.Core.Tests;

/// <summary>Public EF, mutual authentication and secure PIN commands on the same simulated connection.</summary>
public sealed class LegacyPinManagementTests
{
    private const string Reader = "Offline PIN reader";
    private const string Current = "12345678";
    private const string Replacement = "87651234";
    private static readonly byte[] Der = File.ReadAllBytes(Path.Combine(VectorFile.RepoRoot, "spec", "vectors",
        "encryption", "test-signing-only.der"));
    private static readonly byte[] EidAtr = Hex.Decode("3BDF96008131FE4580738421E0574D44415F415350810F78");

    private sealed class LocalCard : ICardTransport
    {
        private readonly ScriptedTransport _auth = new(AuthenticationScript());
        private readonly int _length = AuthenticationScript().Length;
        private int _sent;
        private bool _public = true;
        public bool IsLocalReader { get; init; } = true;
        public string ReaderName { get; init; } = Reader;
        public byte[] Atr { get; init; } = EidAtr;
        public int PublicCommands, Authentications, Disposals;
        public SimulatedSmCard Card { get; }

        public LocalCard()
        {
            var (enc, mac, ssc) = SessionAfterAuthentication();
            Card = new SimulatedSmCard(enc, mac, ssc)
            {
                EfContent = Der,
                Pins = new() { [3] = new(Current, 10), [10] = new(Current, 10), [11] = new(Current, 10), [4] = new(Replacement, 5) }
            };
        }

        public byte[] Transmit(byte[] command)
        {
            if (_public)
            {
                PublicCommands++;
                if (command[1] == 0xA4) return [0x90, 0x00];
                Assert.Equal(0xB0, command[1]);
                int offset = command[2] << 8 | command[3], count = command[4];
                if (offset + count == Der.Length) _public = false;
                return [.. Der.AsSpan(offset, count), 0x90, 0x00];
            }
            if (_sent == 0) Authentications++;
            return _sent++ < _length ? _auth.Transmit(command) : Card.Transmit(command);
        }

        public bool PowerCycle() => throw new InvalidOperationException("No device recovery allowed.");
        public void Dispose() { Disposals++; _auth.Dispose(); Card.Dispose(); }
    }

    private static LegacySigningService Service(LocalCard card) =>
        new(_ => throw new InvalidOperationException("Unexpected signing session."), new TrustServices(), [], [])
        {
            PinConnect = _ => card, ExperimentalTokens = true, SafeNetClientEnabled = true, CryptoMateClientEnabled = true
        };

    [Fact]
    public void Invalid_fields_and_nonlocal_targets_send_no_commands()
    {
        var untouched = new LocalCard();
        Assert.False(CardPinChange.CanSubmit(Current, Replacement, Current));
        Assert.False(CardPinChange.CanSubmit(Current, Current, Current));
        Assert.True(CardPinChange.CanSubmit(Current, Replacement, Replacement));
        Assert.Throws<PinChangeException>(() => Service(untouched).ChangePin(Current, Current, Reader));
        Assert.Equal(0, untouched.Disposals);
        foreach (var card in new[] { new LocalCard { IsLocalReader = false }, new LocalCard { ReaderName = Reader + " 2" },
                     new LocalCard { Atr = Hex.Decode("3BD518008131FE7D8073C82110F4") }, new LocalCard { Atr = [] } })
        {
            Assert.Throws<CardException>(() => Service(card).ChangePin(Current, Replacement, Reader));
            Assert.Equal(0, card.PublicCommands);
            Assert.Equal(0, card.Authentications);
            Assert.Equal(1, card.Disposals);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public void Selected_identity_is_bound_before_authentication_and_again_before_status_or_verify(bool change)
    {
        var different = (byte[])Der.Clone();
        different[different.Length - 1] ^= 1;
        void Run(LocalCard card, byte[] expected)
        {
            var service = Service(card);
            var failure = Assert.Throws<CardException>(() =>
            {
                if (change) service.ChangePin(Current, Replacement, Reader, expectedCertificateDer: expected);
                else service.PinStatus(Reader, expectedCertificateDer: expected);
            });
            Assert.Equal(CardErrorKind.CardChanged, failure.Kind);
            Assert.DoesNotContain(card.Card.Commands, command => command[1] is 0x20 or 0x24 or 0xCB);
            Assert.Equal(1, card.Disposals);
        }
        var before = new LocalCard();
        Run(before, different);
        Assert.Equal(0, before.Authentications);
        var after = new LocalCard();
        after.Card.ExtraFiles[CosmoXCard.CertificateFileId] = different;
        Run(after, Der);
        Assert.Equal(1, after.Authentications);
    }

    [Fact]
    public void Status_reads_counters_only_and_cli_without_selection_still_binds_the_live_certificate()
    {
        var card = new LocalCard();
        card.Card.Pins![3].TriesLeft = 7;
        Assert.Equal(new CardPinStatus(7, 10, 5, 5), Service(card).PinStatus(Reader));
        Assert.True(card.PublicCommands > 3);
        Assert.Equal(1, card.Authentications);
        Assert.Collection(card.Card.Commands.Where(command => command[1] == 0xcb), _ => { }, _ => { });
        Assert.Equal(0, card.Card.VerifyAttempts + card.Card.ChangeAttempts);
        Assert.Equal(1, card.Disposals);
    }

    [Fact]
    public void Failure_to_clear_the_saved_credential_stops_before_the_first_verify()
    {
        var card = new LocalCard();
        var service = Service(card);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(files.DirectoryPath,
            (_, _) => throw new InvalidOperationException("No new PIN should be stored."),
            (_, _) => throw new InvalidOperationException("No saved PIN should be unlocked."),
            (_, _) => throw new UnauthorizedAccessException());
        service.PinVault = vault;
        Assert.Throws<SavedPinRemovalException>(() => service.ChangePin(Current, Replacement, Reader));
        Assert.Equal(0, card.Card.VerifyAttempts + card.Card.ChangeAttempts);
        Assert.Equal(1, card.Authentications);
        Assert.Equal(1, card.Disposals);
    }

    [Fact]
    public void Successful_change_uses_shared_vector_order_and_cannot_reuse_any_saved_PIN()
    {
        var card = new LocalCard();
        var service = Service(card);
        var selected = new LegacyCertificate(Reader, EidAtr, Der, null);
        using var files = new TestFiles();
        using var vault = new LegacyPinVault(Path.Combine(files.DirectoryPath, "Pins"),
            (plain, _) => SHA256.HashData(plain), (_, _) => throw new InvalidOperationException("Never unlock a saved PIN."));
        service.PinVault = vault;
        Assert.True(vault.Stage(selected, Current, true, "local:sign", true));
        Assert.True(vault.Confirm(selected, Current));
        Assert.True(vault.IsTrusted(selected, "local:sign"));
        Assert.True(vault.HasSaved(selected));
        var steps = new List<PinChangeStep>();
        var status = service.ChangePin(Current, Replacement, Reader, selected.Details.Sha1, steps.Add, selected.Details.ExportDer());
        Assert.Equal(new CardPinStatus(10, 10, 5, 5), status);
        var sequence = VectorFile.Root.GetProperty("pin_change").GetProperty("sequence").EnumerateArray().Select(e => e.GetString()!);
        var lastRead = card.Card.Executed.FindLastIndex(step => step.StartsWith("B0", StringComparison.Ordinal));
        Assert.Equal(sequence, card.Card.Executed.Skip(lastRead + 1));
        Assert.Equal(CardPinRules.ChangeOrder, steps.Where(step => step.Reference != null).Select(step => step.Reference!.Value));
        Assert.Equal(1, card.Authentications);
        Assert.Equal(1, card.Disposals);
        Assert.False(vault.IsTrusted(selected, "local:sign"));
        Assert.False(vault.HasRecord(selected));
    }

    [Theory]
    [InlineData(0x8a, CardPinReference.Signature, 0)]
    [InlineData(0x8b, CardPinReference.Encryption, 1)]
    [InlineData(0x83, CardPinReference.Main, 2)]
    public void An_unknown_change_outcome_is_reported_without_a_repeat(byte p2, CardPinReference role, int completed)
    {
        var card = new LocalCard();
        card.Card.FaultFor = (instruction, reference) => instruction == 0x24 && reference == p2 ? new Fault(FaultKind.LostAfter) : null;
        var error = Assert.Throws<PinChangeException>(() => Service(card).ChangePin(Current, Replacement, Reader));
        Assert.Equal(PinChangeFailure.OutcomeUnknown, error.Failure);
        Assert.Equal(role, error.At);
        Assert.Equal(CardPinRules.ChangeOrder.Take(completed), error.Changed);
        Assert.Equal(role == CardPinReference.Main, error.MainPinMayHaveChanged);
        Assert.Equal(completed + 1, card.Card.ChangeAttempts);
        Assert.Equal(0x24, card.Card.Commands[^1][1]);
        Assert.Equal(1, card.Authentications);
    }

    [Fact]
    public void Cancellation_before_verify_and_wrong_current_pin_never_initiate_a_change()
    {
        using var stop = new CancellationTokenSource();
        var cancelled = new LocalCard();
        Assert.Throws<OperationCanceledException>(() => Service(cancelled).ChangePin(Current, Replacement, Reader, null,
            step => { if (step.Stage == PinChangeStage.CheckingCurrentPin) stop.Cancel(); }, Der, stop.Token));
        Assert.Equal(0, cancelled.Card.VerifyAttempts + cancelled.Card.ChangeAttempts);
        var wrong = new LocalCard();
        var error = Assert.Throws<PinChangeException>(() => Service(wrong).ChangePin(new string('x', 8), Replacement, Reader));
        Assert.Equal(PinChangeFailure.WrongPin, error.Failure);
        Assert.Equal(9, error.RemainingAttempts);
        Assert.Equal(1, wrong.Card.VerifyAttempts);
        Assert.Equal(0, wrong.Card.ChangeAttempts);
    }
}
