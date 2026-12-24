using System.Security.Cryptography;

namespace MoldSign.Core;

/// <summary>
/// The card's three PIN objects that hold the holder's PIN (port of <c>PINManagement.swift</c>).
/// The vendor's driver keeps them equal: its "change PIN" rewrites all three, in
/// <see cref="CardPinRules.ChangeOrder"/> (re/lua_extracted: <c>token-cosmox-ida</c> <c>change_pin</c>).
/// eSemnBun verifies only <see cref="Main"/> before signing.
/// </summary>
public enum CardPinReference : byte
{
    /// <summary>"PIN QSCD" (0A), local to the eSIGN application.</summary>
    Signature = 0x0A,
    /// <summary>"PIN ENC" (0B), local to the Generic application.</summary>
    Encryption = 0x0B,
    /// <summary>"PIN" (03) under the master file.</summary>
    Main = 0x03,
}

/// <summary>Tries left on the main PIN and on the unblocking code, read without spending one.</summary>
/// <param name="PukTriesLeft">null when the card does not disclose the unblocking code's counter.</param>
public sealed record CardPinStatus(int TriesLeft, int MaxTries, int? PukTriesLeft = null, int? PukMaxTries = null)
{
    public bool IsBlocked => TriesLeft == 0;
}

/// <summary>
/// What a PIN may look like for a change. The card stores each PIN as eight bytes; the vendor's dialog asks
/// for eight digits, and its driver pads a shorter PIN with FF for the main PIN but not for the other two.
/// With eight characters on both sides the padded and the unpadded form are the same bytes, so that is the
/// only case offered.
/// </summary>
public static class CardPinRules
{
    public const int Length = 8;

    /// <summary>The vendor's order. The main PIN goes last, so signing keeps working with the current PIN until the end.</summary>
    public static IReadOnlyList<CardPinReference> ChangeOrder { get; } =
        [CardPinReference.Signature, CardPinReference.Encryption, CardPinReference.Main];

    public static bool IsValidNew(string pin) => pin.Length == Length && pin.All(c => c is >= '0' and <= '9');

    /// <summary>The current PIN can be anything the card was given, as long as it fills the eight bytes.</summary>
    public static bool IsChangeableCurrent(string pin) => pin.Length == Length && pin.All(c => c is >= (char)0x20 and < (char)0x7F);

    public static void ValidateChange(string current, string replacement)
    {
        ArgumentNullException.ThrowIfNull(current);
        ArgumentNullException.ThrowIfNull(replacement);
        if (!IsValidNew(replacement)) throw new PinChangeException(PinChangeFailure.NewPinFormat, "The new PIN must be 8 digits");
        if (!IsChangeableCurrent(current))
            throw new PinChangeException(PinChangeFailure.CurrentPinLength, "Only an 8-character PIN can be changed here");
        if (current == replacement)
            throw new PinChangeException(PinChangeFailure.NewPinSameAsCurrent, "The new PIN is the same as the current one");
    }
}

public enum PinChangeStage { CheckingCard, CheckingCurrentPin, Changing, Done }

/// <param name="Reference">The PIN object being changed, for <see cref="PinChangeStage.Changing"/>.</param>
public readonly record struct PinChangeStep(PinChangeStage Stage, CardPinReference? Reference = null);

public enum PinChangeFailure
{
    /// <summary>The new PIN is not eight digits. Nothing was sent.</summary>
    NewPinFormat,
    /// <summary>The current PIN is not eight characters. Nothing was sent.</summary>
    CurrentPinLength,
    /// <summary>Nothing was sent.</summary>
    NewPinSameAsCurrent,
    /// <summary>The card refused the current PIN. Nothing was changed; one try was spent on the main PIN.</summary>
    WrongPin,
    Blocked,
    /// <summary>This PIN object accepts neither the current nor (when it was safe to ask) the new PIN.</summary>
    DifferentPin,
    /// <summary>
    /// The change command for this PIN went out and no trustworthy answer came back: it holds either the current
    /// or the new PIN. Never retried automatically.
    /// </summary>
    OutcomeUnknown,
    /// <summary>The card answered the change, or the check after it, with another status.</summary>
    Refused,
    /// <summary>The card stopped answering before the change for this PIN was sent.</summary>
    Stopped,
}

/// <summary>
/// Why a PIN change stopped. <see cref="Changed"/> lists the PIN objects that already hold the new PIN: the
/// three changes are separate commands, so a stop in the middle leaves them out of step until the change is
/// run again with the same two PINs.
/// </summary>
public sealed class PinChangeException : Exception
{
    public PinChangeException(PinChangeFailure failure, string message, CardPinReference? at = null,
                              IReadOnlyList<CardPinReference>? changed = null, int? remainingAttempts = null,
                              ushort? statusWord = null, Exception? innerException = null)
        : base(message, innerException)
    {
        Failure = failure;
        At = at;
        Changed = changed is null ? [] : [.. changed];
        RemainingAttempts = remainingAttempts;
        StatusWord = statusWord;
    }

    public PinChangeFailure Failure { get; }

    /// <summary>The PIN object the stop is about; for <see cref="PinChangeFailure.Stopped"/>, the one not reached.</summary>
    public CardPinReference? At { get; }

    public IReadOnlyList<CardPinReference> Changed { get; }

    public int? RemainingAttempts { get; }

    public ushort? StatusWord { get; }

    /// <summary>True when the PIN that signing uses may no longer be the one the holder typed as current.</summary>
    public bool MainPinMayHaveChanged =>
        Changed.Contains(CardPinReference.Main) || (Failure == PinChangeFailure.OutcomeUnknown && At == CardPinReference.Main);

    /// <summary>
    /// What to tell the holder, in order. Every app maps these to its own words, so the same stop reads the same
    /// on every platform.
    /// </summary>
    public IReadOnlyList<PinChangeMessage> Messages
    {
        get
        {
            var signing = MainPinMayHaveChanged ? PinChangeMessage.SigningMayUseNewPin : PinChangeMessage.SigningUsesCurrentPin;
            return Failure switch
            {
                PinChangeFailure.NewPinFormat => [PinChangeMessage.NewPinFormat],
                PinChangeFailure.CurrentPinLength => [PinChangeMessage.CurrentPinLength],
                PinChangeFailure.NewPinSameAsCurrent => [PinChangeMessage.NewPinSameAsCurrent],
                PinChangeFailure.WrongPin => [PinChangeMessage.WrongPin],
                PinChangeFailure.Blocked when At == CardPinReference.Main && Changed.Count == 0 => [PinChangeMessage.Blocked],
                PinChangeFailure.Blocked => [PinChangeMessage.AnotherPinBlocked, signing],
                PinChangeFailure.DifferentPin => [PinChangeMessage.DifferentPin, signing],
                PinChangeFailure.Refused => [PinChangeMessage.Refused, PinChangeMessage.RunAgain, signing],
                _ => [PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, signing],
            };
        }
    }

    /// <summary>What happens to a PIN the app saved for this card.</summary>
    public SavedPinAction SavedPinAction =>
        Changed.Contains(CardPinReference.Main) ? SavedPinAction.Replace
        : MainPinMayHaveChanged ? SavedPinAction.Delete : SavedPinAction.Keep;
}

/// <summary>
/// One thing to tell the holder after a PIN change stopped. The numbers some of them carry are on the exception
/// (<see cref="PinChangeException.RemainingAttempts"/>, <see cref="PinChangeException.StatusWord"/>).
/// </summary>
public enum PinChangeMessage
{
    NewPinFormat,
    CurrentPinLength,
    NewPinSameAsCurrent,
    /// <summary>Nothing was changed.</summary>
    WrongPin,
    /// <summary>The PIN is blocked and nothing was changed.</summary>
    Blocked,
    /// <summary>One of the card's PIN objects is blocked; the change stopped there.</summary>
    AnotherPinBlocked,
    /// <summary>The card's PIN objects do not hold the same PIN.</summary>
    DifferentPin,
    Refused,
    /// <summary>The card stopped answering.</summary>
    Interrupted,
    /// <summary>The same change, with the same two PINs, finishes it.</summary>
    RunAgain,
    SigningUsesCurrentPin,
    SigningMayUseNewPin,
}

public enum SavedPinAction
{
    Keep,
    /// <summary>The PIN for signing is the new one.</summary>
    Replace,
    /// <summary>It is no longer known which PIN signs: a saved one could spend a try.</summary>
    Delete,
}

/// <summary>BER-TLV lookup for the card's object descriptions, whose tags run to three bytes (BF 81 03).</summary>
public static class BerTlv
{
    /// <summary>Content of the first element with <paramref name="tag"/> among the elements of <paramref name="data"/>; null when absent or malformed.</summary>
    public static byte[]? First(uint tag, ReadOnlySpan<byte> data)
    {
        var position = 0;
        while (position < data.Length)
        {
            uint current = data[position++];
            if ((current & 0x1F) == 0x1F)
            {
                var more = true;
                while (more)
                {
                    if (position >= data.Length || current > 0xFFFF) return null;
                    more = (data[position] & 0x80) != 0;
                    current = (current << 8) | data[position++];
                }
            }
            if (position >= data.Length) return null;
            int length = data[position++];
            if (length is 0x81 or 0x82)
            {
                var count = length - 0x80;
                if (position + count > data.Length) return null;
                length = 0;
                for (var i = 0; i < count; i++) length = (length << 8) | data[position++];
            }
            else if (length >= 0x80)
            {
                return null;
            }
            if (position + length > data.Length) return null;
            if (current == tag) return data.Slice(position, length).ToArray();
            position += length;
        }
        return null;
    }
}

/// <summary>70 { BF 81 reference { A0 { 80 stored length, 9A maximum tries, 9B tries left, … } } }.</summary>
public static class PinControlParameters
{
    /// <summary>Anything else than a well-formed description reads as null, never as a number.</summary>
    public static (int Left, int Max)? Counters(ReadOnlySpan<byte> data, byte reference)
    {
        if (BerTlv.First(0x70, data) is not { } template ||
            BerTlv.First(0xBF8100u | reference, template) is not { } description ||
            BerTlv.First(0xA0, description) is not { } parameters ||
            BerTlv.First(0x9A, parameters) is not { Length: 1 } maximum ||
            BerTlv.First(0x9B, parameters) is not { Length: 1 } left) return null;
        return (left[0], maximum[0]);
    }
}

public static class CosmoXCardPinExtensions
{
    /// <summary>eSIGN application name, 15 bytes; selected with P2=04.</summary>
    public static ReadOnlySpan<byte> SignatureAdf =>
        [0xE8, 0x28, 0xBD, 0x08, 0x0F, 0xA0, 0x00, 0x00, 0x01, 0x67, 0x45, 0x53, 0x49, 0x47, 0x4E];

    public static void SelectSignatureAdf(this CosmoXCard card) =>
        CosmoXCard.CheckSw(card.SmTransmit([0x00, 0xA4, 0x04, 0x04, (byte)SignatureAdf.Length, .. SignatureAdf, 0x00]),
            "SELECT eSIGN ADF");

    /// <summary>
    /// Tries left on the main PIN and the unblocking code. No PIN is sent and no try is spent: this is the vendor
    /// driver's GET DATA for the objects' control parameters (<c>get_DOCP</c>).
    /// </summary>
    public static CardPinStatus ReadPinStatus(this CosmoXCard card)
    {
        ArgumentNullException.ThrowIfNull(card);
        card.RequireLocalReader();
        card.SelectMF();
        var pin = Counters(card, (byte)CardPinReference.Main)
            ?? throw new CardException(CardErrorKind.UnexpectedResponse, "The card did not describe its PIN");
        var puk = Counters(card, 0x04);
        return new CardPinStatus(pin.Left, pin.Max, puk?.Left, puk?.Max);
    }

    private static (int Left, int Max)? Counters(CosmoXCard card, byte reference)
    {
        var response = card.SmTransmit(
            [0x00, 0xCB, 0x3F, 0xFF, 0x0A, 0x4D, 0x08, 0x70, 0x06, 0xBF, 0x81, reference, 0x02, 0xA0, 0x80, 0x00]);
        return response.IsSuccess ? PinControlParameters.Counters(response.Data, reference) : null;
    }

    /// <summary>
    /// Changes the holder's PIN on all three PIN objects, as the vendor's software does.
    /// Requires <c>Authenticate()</c>. Order: read the certificate and compare it (another card never receives a
    /// PIN), read the counters, check the current PIN with the command signing uses, then for the signature,
    /// encryption and main PIN: select its application, CHANGE REFERENCE DATA, VERIFY with the new PIN. Stops at
    /// the first thing that is not a plain success and never repeats a command. Running it again with the same
    /// two PINs finishes a change that stopped half-way.
    /// </summary>
    /// <returns>The counters after the change, null when the card could not be read once more.</returns>
    public static CardPinStatus? ChangePin(this CosmoXCard card, string current, string replacement,
                                           string? expectedCertificateSha1, Action<PinChangeStep>? progress = null,
                                           byte[]? expectedCertificateDer = null)
    {
        ArgumentNullException.ThrowIfNull(card);
        card.RequireLocalReader();
        CardPinRules.ValidateChange(current, replacement);
        var currentBytes = System.Text.Encoding.ASCII.GetBytes(current);
        var newBytes = System.Text.Encoding.ASCII.GetBytes(replacement);
        try
        {
            progress?.Invoke(new PinChangeStep(PinChangeStage.CheckingCard));
            card.SelectMF();
            card.SelectGenericAdf();
            var certificate = card.ReadCertificate();
            CosmoXCard.EnsureExpectedCard(certificate, expectedCertificateSha1);
            if (expectedCertificateDer is not null && !certificate.AsSpan().SequenceEqual(expectedCertificateDer))
                throw new CardException(CardErrorKind.CardChanged, "The card in the reader changed.");
            if (card.ReadPinStatus().IsBlocked) throw Blocked(CardPinReference.Main, []);

            progress?.Invoke(new PinChangeStep(PinChangeStage.CheckingCurrentPin));
            card.SelectGenericAdf();
            try
            {
                card.VerifyPin(current);
            }
            catch (CardException wrong) when (wrong.Kind == CardErrorKind.WrongPin)
            {
                var remaining = wrong.RemainingAttempts ?? 0;
                throw new PinChangeException(PinChangeFailure.WrongPin,
                    $"Wrong PIN, {remaining} attempts remaining; nothing was changed", remainingAttempts: remaining,
                    statusWord: wrong.StatusWord);
            }
            catch (CardException blocked) when (blocked.Kind == CardErrorKind.PinBlocked)
            {
                throw Blocked(CardPinReference.Main, []);
            }

            var changed = new List<CardPinReference>();
            var order = CardPinRules.ChangeOrder;
            for (var index = 0; index < order.Count; index++)
            {
                var reference = order[index];
                progress?.Invoke(new PinChangeStep(PinChangeStage.Changing, reference));
                try
                {
                    switch (reference)
                    {
                        case CardPinReference.Signature: card.SelectSignatureAdf(); break;
                        case CardPinReference.Encryption: card.SelectGenericAdf(); break;
                        // The vendor reads the counters under the MF before the main change (get_pin_puk_docp).
                        default: card.ReadPinStatus(); break;
                    }
                }
                catch (Exception failure)
                {
                    throw Stopped(reference, changed, failure);
                }

                ushort status;
                try
                {
                    status = PinCommand(card, 0x24, (byte)((byte)reference | 0x80), [.. currentBytes, .. newBytes]);
                }
                catch (Exception failure)
                {
                    throw Unknown(reference, changed, failure);
                }

                var alreadyNew = false;
                if (status == 0x9000)
                {
                    changed.Add(reference);
                }
                else if (status is 0x6983 or 0x6984)
                {
                    throw Blocked(reference, changed);
                }
                else if (status >> 8 == 0x63)
                {
                    // An earlier change that stopped half-way leaves this PIN already new. Ask only when a
                    // wrong guess still leaves a try.
                    var remaining = status & 0x0F;
                    if (remaining < 2) throw Different(reference, remaining, changed);
                    alreadyNew = true;
                }
                else
                {
                    throw Refused(reference, status, changed);
                }

                // The vendor verifies the new PIN after each change; the same command tells an already changed
                // PIN from a different one.
                ushort confirmation;
                try
                {
                    if (reference == CardPinReference.Main) card.SelectMF();
                    confirmation = PinCommand(card, 0x20,
                        reference == CardPinReference.Main ? (byte)reference : (byte)((byte)reference | 0x80), newBytes);
                }
                catch (Exception failure)
                {
                    if (alreadyNew) throw Unknown(reference, changed, failure);
                    // The card confirmed this change under the session's MAC; only the check after it is missing.
                    if (index == order.Count - 1) break;
                    throw Stopped(order[index + 1], changed, failure);
                }
                if (confirmation == 0x9000)
                {
                    if (alreadyNew) changed.Add(reference);
                }
                else if (confirmation >> 8 == 0x63 && alreadyNew)
                {
                    throw Different(reference, confirmation & 0x0F, changed);
                }
                else if (confirmation is 0x6983 or 0x6984)
                {
                    throw Blocked(reference, changed);
                }
                else
                {
                    throw Refused(reference, confirmation, changed);
                }
            }
            progress?.Invoke(new PinChangeStep(PinChangeStage.Done));
            try { return card.ReadPinStatus(); }
            catch (Exception) { return null; }
        }
        finally
        {
            CryptographicOperations.ZeroMemory(currentBytes);
            CryptographicOperations.ZeroMemory(newBytes);
        }
    }

    /// <summary>VERIFY (20) or CHANGE REFERENCE DATA (24) under secure messaging; returns the card's status word.</summary>
    private static ushort PinCommand(CosmoXCard card, byte instruction, byte p2, byte[] data)
    {
        byte[] apdu = [0x00, instruction, 0x00, p2, (byte)data.Length, .. data];
        try
        {
            var response = card.SmTransmit(apdu);
            if (response.Sw.Length != 2) throw new CardException(CardErrorKind.CardNotResponding, "Missing status word");
            return response.StatusWord;
        }
        finally
        {
            CryptographicOperations.ZeroMemory(apdu);
        }
    }

    /// <summary>"signature", "encryption" or "main", as the other ports print it.</summary>
    public static string Name(CardPinReference reference) => reference.ToString().ToLowerInvariant();

    private static PinChangeException Blocked(CardPinReference at, List<CardPinReference> changed) =>
        new(PinChangeFailure.Blocked, $"PIN blocked ({Name(at)})", at, changed, 0);

    private static PinChangeException Different(CardPinReference at, int remaining, List<CardPinReference> changed) =>
        new(PinChangeFailure.DifferentPin, $"The card's {Name(at)} PIN is not the current PIN ({remaining} attempts remaining)",
            at, changed, remaining);

    private static PinChangeException Unknown(CardPinReference at, List<CardPinReference> changed, Exception cause) =>
        new(PinChangeFailure.OutcomeUnknown, $"The card stopped answering while its {Name(at)} PIN was being changed",
            at, changed, innerException: cause);

    private static PinChangeException Refused(CardPinReference at, ushort status, List<CardPinReference> changed) =>
        new(PinChangeFailure.Refused, $"The card refused the change of its {Name(at)} PIN: {status:X4}", at, changed,
            statusWord: status);

    private static PinChangeException Stopped(CardPinReference before, List<CardPinReference> changed, Exception cause) =>
        new(PinChangeFailure.Stopped, $"The card stopped answering before its {Name(before)} PIN was changed",
            before, changed, innerException: cause);
}
