using System.Security.Cryptography;
using System.Text.Json;
using static MoldSign.Core.Tests.CosmoXCardTests;
using static MoldSign.Core.Tests.VectorFile;

namespace MoldSign.Core.Tests;

/// <summary>
/// PIN change against the simulated card, which checks every MAC and executes the commands like the chip
/// (port of Swift <c>CardPINChangeTests</c>). The command order and the counter answers come from
/// spec/vectors/card-crypto.json, shared with the Swift and Kotlin ports.
/// </summary>
public class CardPinChangeTests
{
    private const string Current = "12345678";
    private const string New = "87651234";
    private static readonly int[] s_objects = [0x03, 0x0A, 0x0B];
    private static readonly byte[] s_certificate = IdentityGuardTests.TestCertificate("CN=ION POPESCU, C=MD");
    private static readonly string s_sha1 = Hex.Encode(SHA1.HashData(s_certificate));

    private static Dictionary<int, PinObject> IssuedPins(string pin = Current, int tries = 10) => new()
    {
        [0x03] = new(pin, tries), [0x0A] = new(pin, tries), [0x0B] = new(pin, tries), [0x04] = new("87654321", 5),
    };

    private static SimulatedSmCard Simulated(Dictionary<int, PinObject>? pins = null, byte[]? certificate = null) =>
        new(Bytes("sm", "sess_enc"), Bytes("sm", "sess_mac"), Bytes("sm", "ssc_initial"))
        {
            EfContent = certificate ?? s_certificate,
            Pins = pins ?? IssuedPins(),
            InternalAuthenticate = digestInfo => [.. SHA256.HashData(digestInfo), .. new byte[480]],
        };

    private static CosmoXCard Connect(SimulatedSmCard card) => new(card) { Channel = SecureChannelVectorTests.FreshChannel() };

    /// <summary>Commands after the certificate read, which is the same for every test.</summary>
    private static List<string> AfterCertificate(SimulatedSmCard card) =>
        card.Executed.Skip(card.Executed.FindLastIndex(c => c.StartsWith("B0", StringComparison.Ordinal)) + 1).ToList();

    private static PinChangeException Failure(PinChangeFailure expected, Action change)
    {
        var error = Assert.Throws<PinChangeException>(change);
        Assert.Equal(expected, error.Failure);
        return error;
    }

    private static Func<byte, byte, Fault?> On(byte instruction, byte p2, Fault fault) =>
        (i, p) => i == instruction && p == p2 ? fault : null;

    // MARK: - Status

    [Fact]
    public void Status_reads_tries_without_spending_one()
    {
        var card = Simulated();
        card.Pins![0x03].TriesLeft = 7;

        Assert.Equal(new CardPinStatus(7, 10, 5, 5), Connect(card).ReadPinStatus());

        Assert.Equal(["A4 00 0C 2", "CB 3F FF 10", "CB 3F FF 10"], card.Executed);
        Assert.Equal(0, card.VerifyAttempts);
        Assert.Equal(7, card.Pins[0x03].TriesLeft);
    }

    [Fact]
    public void Status_vectors_parse_and_damaged_answers_give_no_number()
    {
        var vector = Root.GetProperty("pin_status");
        Assert.Equal((vector.GetProperty("tries_left").GetInt32(), vector.GetProperty("max_tries").GetInt32()),
            PinControlParameters.Counters(Bytes("pin_status", "response"), 0x03));
        foreach (var damaged in vector.GetProperty("malformed").EnumerateArray())
            Assert.Null(PinControlParameters.Counters(Hex.Decode(damaged.GetString()!), 0x03));
    }

    // MARK: - The whole change

    [Fact]
    public void Changes_all_three_pins_in_the_vendors_order()
    {
        var card = Simulated();
        var steps = new List<PinChangeStep>();

        var status = Connect(card).ChangePin(Current, New, s_sha1, steps.Add);

        var sequence = Root.GetProperty("pin_change").GetProperty("sequence").EnumerateArray().Select(e => e.GetString()!);
        Assert.Equal(sequence, AfterCertificate(card));
        Assert.All(s_objects, reference => Assert.Equal(New, card.Pins![reference].Value));
        Assert.Equal(new CardPinStatus(10, 10, 5, 5), status);
        Assert.Equal([new(PinChangeStage.CheckingCard), new(PinChangeStage.CheckingCurrentPin),
            new(PinChangeStage.Changing, CardPinReference.Signature), new(PinChangeStage.Changing, CardPinReference.Encryption),
            new(PinChangeStage.Changing, CardPinReference.Main), new(PinChangeStage.Done)], steps);
    }

    [Fact]
    public void The_new_pin_signs_afterwards_and_the_old_one_does_not()
    {
        var pins = IssuedPins();
        Connect(Simulated(pins)).ChangePin(Current, New, null);

        var refused = Assert.Throws<CardException>(() => Connect(Simulated(pins)).PrepareForSigning(Current, null));
        Assert.Equal(CardErrorKind.WrongPin, refused.Kind);
        Assert.Equal(9, refused.RemainingAttempts);

        var card = Connect(Simulated(pins));
        card.PrepareForSigning(New, null);
        Assert.Equal(512, card.Sign(new byte[51]).Length);
    }

    // MARK: - Refusals before anything is sent

    [Theory]
    [InlineData(Current, "1234567", PinChangeFailure.NewPinFormat)]
    [InlineData(Current, "123456789", PinChangeFailure.NewPinFormat)]
    [InlineData(Current, "1234567a", PinChangeFailure.NewPinFormat)]
    [InlineData(Current, "１２３４５６７８", PinChangeFailure.NewPinFormat)]
    [InlineData("123456", New, PinChangeFailure.CurrentPinLength)]
    [InlineData("", New, PinChangeFailure.CurrentPinLength)]
    [InlineData(Current, Current, PinChangeFailure.NewPinSameAsCurrent)]
    public void Refuses_pins_it_cannot_send_unambiguously(string current, string replacement, PinChangeFailure expected)
    {
        var card = Simulated();
        Failure(expected, () => Connect(card).ChangePin(current, replacement, null));
        Assert.Empty(card.Executed);
    }

    [Fact]
    public void Another_card_never_receives_a_pin()
    {
        var card = Simulated(certificate: IdentityGuardTests.TestCertificate("CN=MARIA POPESCU, C=MD"));

        var error = Assert.Throws<CardException>(() => Connect(card).ChangePin(Current, New, s_sha1));

        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Empty(AfterCertificate(card));
        Assert.Equal(0, card.VerifyAttempts + card.ChangeAttempts);
    }

    [Fact]
    public void A_blocked_main_pin_stops_before_any_pin_command()
    {
        var card = Simulated();
        card.Pins![0x03].TriesLeft = 0;

        var error = Failure(PinChangeFailure.Blocked, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(CardPinReference.Main, error.At);
        Assert.Equal(0, card.VerifyAttempts + card.ChangeAttempts);
    }

    // MARK: - Wrong current PIN

    [Fact]
    public void A_wrong_current_pin_costs_one_try_on_the_main_pin_and_changes_nothing()
    {
        var card = Simulated();

        var error = Failure(PinChangeFailure.WrongPin, () => Connect(card).ChangePin("11112222", New, null));

        Assert.Equal(9, error.RemainingAttempts);
        Assert.Equal("20 00 03 8", AfterCertificate(card)[^1]);
        Assert.Equal(0, card.ChangeAttempts);
        Assert.Equal([9, 10, 10], s_objects.Select(reference => card.Pins![reference].TriesLeft));
        Assert.All(s_objects, reference => Assert.Equal(Current, card.Pins![reference].Value));
    }

    // MARK: - PIN objects out of step

    [Fact]
    public void A_different_signature_pin_stops_after_two_tries_with_nothing_changed()
    {
        var card = Simulated();
        card.Pins![0x0A].Value = "55556666";

        var error = Failure(PinChangeFailure.DifferentPin, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(CardPinReference.Signature, error.At);
        Assert.Equal(8, error.RemainingAttempts);
        Assert.Empty(error.Changed);
        Assert.Equal(["A4 04 04 15", "24 00 8A 16", "20 00 8A 8"], AfterCertificate(card).TakeLast(3));
        Assert.Equal(Current, card.Pins[0x03].Value);
        Assert.Equal(Current, card.Pins[0x0B].Value);
    }

    [Fact]
    public void A_nearly_blocked_different_pin_is_not_asked_a_second_time()
    {
        var card = Simulated();
        card.Pins![0x0A].Value = "55556666";
        card.Pins[0x0A].TriesLeft = 2;

        var error = Failure(PinChangeFailure.DifferentPin, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(1, error.RemainingAttempts);
        Assert.Equal("24 00 8A 16", AfterCertificate(card)[^1]);
        Assert.Equal(1, card.Pins[0x0A].TriesLeft);
    }

    [Fact]
    public void A_blocked_encryption_pin_stops_with_the_signature_pin_already_changed()
    {
        var card = Simulated();
        card.Pins![0x0B].TriesLeft = 0;

        var error = Failure(PinChangeFailure.Blocked, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(CardPinReference.Encryption, error.At);
        Assert.Equal([CardPinReference.Signature], error.Changed);
        Assert.False(error.MainPinMayHaveChanged);
        Assert.Equal(New, card.Pins[0x0A].Value);
        Assert.Equal(Current, card.Pins[0x03].Value);
    }

    // MARK: - Interruptions

    [Theory]
    [InlineData(0x8A, CardPinReference.Signature, 0)]
    [InlineData(0x8B, CardPinReference.Encryption, 1)]
    [InlineData(0x83, CardPinReference.Main, 2)]
    public void A_lost_answer_to_a_change_is_reported_as_unknown_and_nothing_else_is_sent(
        byte p2, CardPinReference reference, int changedBefore)
    {
        var card = Simulated();
        card.FaultFor = On(0x24, p2, new Fault(FaultKind.LostAfter));

        var error = Failure(PinChangeFailure.OutcomeUnknown, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(reference, error.At);
        Assert.Equal(CardPinRules.ChangeOrder.Take(changedBefore), error.Changed);
        Assert.Equal(reference == CardPinReference.Main, error.MainPinMayHaveChanged);
        Assert.Equal($"24 00 {p2:X2} 16", card.Executed[^1]);
        Assert.Equal(changedBefore + 1, card.ChangeAttempts);
    }

    [Theory]
    [InlineData(0x8A, false)]
    [InlineData(0x8A, true)]
    [InlineData(0x8B, false)]
    [InlineData(0x8B, true)]
    public void Running_it_again_finishes_a_change_that_stopped_half_way(byte p2, bool executed)
    {
        var pins = IssuedPins();
        var first = Simulated(pins);
        first.FaultFor = On(0x24, p2, new Fault(executed ? FaultKind.LostAfter : FaultKind.LostBefore));
        Assert.Throws<PinChangeException>(() => Connect(first).ChangePin(Current, New, null));
        Assert.Equal(Current, pins[0x03].Value); // the main PIN goes last

        Connect(Simulated(pins)).ChangePin(Current, New, null);

        Assert.All(s_objects, reference =>
        {
            Assert.Equal(New, pins[reference].Value);
            Assert.Equal(10, pins[reference].TriesLeft);
        });
    }

    [Fact]
    public void A_lost_card_before_a_change_names_the_pin_that_was_not_reached()
    {
        var card = Simulated();
        var signatureChanged = false;
        card.FaultFor = (instruction, p2) =>
        {
            if (instruction == 0x24 && p2 == 0x8A) signatureChanged = true;
            return signatureChanged && instruction == 0xA4 ? new Fault(FaultKind.LostBefore) : null; // the Generic application
        };

        var error = Failure(PinChangeFailure.Stopped, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(CardPinReference.Encryption, error.At);
        Assert.Equal([CardPinReference.Signature], error.Changed);
        Assert.Equal(1, card.ChangeAttempts);
    }

    [Fact]
    public void A_missing_check_after_the_last_change_still_counts_as_changed()
    {
        var card = Simulated();
        var mainChanged = false;
        card.FaultFor = (instruction, p2) =>
        {
            if (instruction == 0x24 && p2 == 0x83) { mainChanged = true; return null; }
            return mainChanged ? new Fault(FaultKind.LostBefore) : null;
        };

        Assert.Null(Connect(card).ChangePin(Current, New, null));

        Assert.All(s_objects, reference => Assert.Equal(New, card.Pins![reference].Value));
    }

    [Theory]
    [InlineData(0x6985)]
    [InlineData(0x6988)]
    public void A_status_outside_secure_messaging_stops_without_repeating(ushort status)
    {
        var card = Simulated();
        card.FaultFor = On(0x24, 0x8B, new Fault(FaultKind.Bare, status));

        var error = Failure(PinChangeFailure.Refused, () => Connect(card).ChangePin(Current, New, null));

        Assert.Equal(CardPinReference.Encryption, error.At);
        Assert.Equal(status, error.StatusWord);
        Assert.Equal([CardPinReference.Signature], error.Changed);
        Assert.Equal(1, card.ChangeAttempts);
        Assert.Equal(Current, card.Pins![0x0B].Value);
    }

    [Fact]
    public void An_unknown_transport_cannot_manage_pins_even_with_a_card_session()
    {
        using var transport = new ScriptedTransport();
        var card = new CosmoXCard(transport) { Channel = SecureChannelVectorTests.FreshChannel() };

        Assert.Equal(CardErrorKind.NoReader, Assert.Throws<CardException>(() => card.ReadPinStatus()).Kind);
        Assert.Equal(CardErrorKind.NoReader, Assert.Throws<CardException>(() => card.ChangePin(Current, New, null)).Kind);
        transport.AssertDone();
    }

    // MARK: - Service

    [Fact]
    public void Service_checks_the_exact_dialog_certificate_before_sending_a_pin()
    {
        var session = SessionAfterAuthentication();
        var card = new SimulatedSmCard(session.SessEnc, session.SessMac, session.Ssc) { EfContent = s_certificate, Pins = IssuedPins() };
        var service = new SigningService(() => new IdentityGuardTests.AuthenticatingTransport(card, "Reader A"));

        var error = Assert.Throws<CardException>(() => service.ChangePin(Current, New, "Reader A", s_sha1,
            expectedCertificateDer: [.. s_certificate, 0]));

        Assert.Equal(CardErrorKind.CardChanged, error.Kind);
        Assert.Empty(AfterCertificate(card));
        Assert.Equal(0, card.VerifyAttempts + card.ChangeAttempts);
    }

    [Fact]
    public void The_service_changes_the_pin_and_refuses_another_card()
    {
        var pins = IssuedPins();
        var opened = 0;
        var service = new SigningService(() =>
        {
            opened++;
            var session = SessionAfterAuthentication();
            return new IdentityGuardTests.AuthenticatingTransport(
                new SimulatedSmCard(session.SessEnc, session.SessMac, session.Ssc) { EfContent = s_certificate, Pins = pins }, "Reader A");
        });

        Assert.Equal(10, service.PinStatus(expectedCertificateSha1: s_sha1).TriesLeft);
        Assert.Equal(CardErrorKind.CardChanged,
            Assert.Throws<CardException>(() => service.PinStatus(expectedCertificateSha1: new string('0', 40))).Kind);
        Assert.Equal(10, service.ChangePin(Current, New, "Reader A", s_sha1, expectedCertificateDer: s_certificate)?.TriesLeft);
        Assert.All(s_objects, reference => Assert.Equal(New, pins[reference].Value));

        var before = opened;
        Failure(PinChangeFailure.NewPinFormat, () => service.ChangePin(New, "1234"));
        Assert.Equal(before, opened); // no reader is opened for a PIN the card cannot take
    }

    // MARK: - What the holder is told

    [Fact]
    public void Every_stop_says_what_to_do_and_which_pin_signs()
    {
        CardPinReference[] signature = [CardPinReference.Signature], two = [CardPinReference.Signature, CardPinReference.Encryption];
        static PinChangeException Stop(PinChangeFailure failure, CardPinReference? at = null, CardPinReference[]? changed = null) =>
            new(failure, "test", at, changed);

        Assert.Equal([PinChangeMessage.NewPinFormat], Stop(PinChangeFailure.NewPinFormat).Messages);
        Assert.Equal([PinChangeMessage.WrongPin], Stop(PinChangeFailure.WrongPin).Messages);
        Assert.Equal([PinChangeMessage.Blocked], Stop(PinChangeFailure.Blocked, CardPinReference.Main).Messages);
        Assert.Equal([PinChangeMessage.AnotherPinBlocked, PinChangeMessage.SigningUsesCurrentPin],
            Stop(PinChangeFailure.Blocked, CardPinReference.Encryption, signature).Messages);
        Assert.Equal([PinChangeMessage.DifferentPin, PinChangeMessage.SigningUsesCurrentPin],
            Stop(PinChangeFailure.DifferentPin, CardPinReference.Signature).Messages);
        Assert.Equal([PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin],
            Stop(PinChangeFailure.OutcomeUnknown, CardPinReference.Encryption, signature).Messages);
        Assert.Equal([PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningMayUseNewPin],
            Stop(PinChangeFailure.OutcomeUnknown, CardPinReference.Main, two).Messages);
        Assert.Equal([PinChangeMessage.Refused, PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin],
            Stop(PinChangeFailure.Refused, CardPinReference.Encryption, signature).Messages);
        Assert.Equal([PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, PinChangeMessage.SigningUsesCurrentPin],
            Stop(PinChangeFailure.Stopped, CardPinReference.Main, two).Messages);

        Assert.Equal(SavedPinAction.Keep, Stop(PinChangeFailure.WrongPin).SavedPinAction);
        Assert.Equal(SavedPinAction.Keep, Stop(PinChangeFailure.Stopped, CardPinReference.Main, two).SavedPinAction);
        Assert.Equal(SavedPinAction.Delete, Stop(PinChangeFailure.OutcomeUnknown, CardPinReference.Main, two).SavedPinAction);
        Assert.Equal(SavedPinAction.Replace,
            Stop(PinChangeFailure.Refused, CardPinReference.Main, [.. two, CardPinReference.Main]).SavedPinAction);
    }

    // MARK: - Object descriptions

    [Fact]
    public void Ber_lookup_reads_three_byte_tags_and_rejects_damage()
    {
        var answer = Hex.Decode("7010BF81030CA00A800200089A010A9B0107");
        var description = BerTlv.First(0xBF8103, BerTlv.First(0x70, answer)!)!;
        Assert.Equal("07", Hex.Encode(BerTlv.First(0x9B, BerTlv.First(0xA0, description)!)!));
        Assert.Null(BerTlv.First(0x9B, Hex.Decode("9A01")));
        Assert.Null(BerTlv.First(0x9B, Hex.Decode("9B0501")));
        Assert.Null(BerTlv.First(0xBF8103, Hex.Decode("BF81")));
        Assert.Null(BerTlv.First(0x9B, Hex.Decode("9A840000000100")));
    }
}
