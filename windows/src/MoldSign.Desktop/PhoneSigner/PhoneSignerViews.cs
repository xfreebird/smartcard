using MoldSign.Core;
using MoldSign.Core.PhoneSigner;

namespace MoldSign.Desktop.PhoneSigner;

public enum PhonePanelKind
{
    /// <summary>No phone is paired yet: what the feature is and one button.</summary>
    Intro,
    /// <summary>A paired phone is not in reach or its app is closed.</summary>
    Searching,
    /// <summary>The phone is connected and has no card chosen.</summary>
    ChooseCard,
    /// <summary>The phone is connected and announced its card: documents can be signed.</summary>
    Connected,
    BluetoothOff,
    BluetoothDenied,
    NoBluetooth,
}

/// <summary>What the Sign page shows in place of the card carousel while "Phone" is chosen.</summary>
/// <param name="Phone">Name of the phone the line is about; empty for <see cref="PhonePanelKind.Intro"/>.</param>
/// <param name="Certificate">The phone's card; while searching, the one it announced last time.</param>
/// <param name="Token">The USB token to draw instead of an identity card.</param>
public sealed record PhonePanelState(PhonePanelKind Kind, string Phone = "", CertificateSummary? Certificate = null, TokenFamily? Token = null)
{
    public bool CanSign => Kind == PhonePanelKind.Connected;

    public static PhonePanelState From(PhoneSignerComputer computer)
    {
        var phone = computer.Phone?.Name ?? "";
        if (computer.Phones.Count == 0) return new PhonePanelState(PhonePanelKind.Intro);
        return computer.Connection switch
        {
            PhoneConnection.BluetoothOff => new PhonePanelState(PhonePanelKind.BluetoothOff, phone),
            PhoneConnection.BluetoothDenied => new PhonePanelState(PhonePanelKind.BluetoothDenied, phone),
            PhoneConnection.Unsupported => new PhonePanelState(PhonePanelKind.NoBluetooth, phone),
            PhoneConnection.Connected when computer.Certificate is { } card => new PhonePanelState(PhonePanelKind.Connected, phone, card, computer.Token),
            PhoneConnection.Connected => new PhonePanelState(PhonePanelKind.ChooseCard, phone),
            _ => new PhonePanelState(PhonePanelKind.Searching, phone, computer.Certificate, computer.Token),
        };
    }
}

/// <summary>
/// The window's status light while "Phone" is chosen: it describes the phone, not the card reader.
/// <paramref name="TextKey"/> is a catalog key; <paramref name="Argument"/> fills its placeholder (the phone's name).
/// </summary>
public sealed record PhoneStatusLight(StatusLight Light, string TextKey, string? Argument = null)
{
    public static PhoneStatusLight From(PhonePanelState state, PhoneSignerStage? stage) => stage switch
    {
        PhoneSignerStage.WaitingForApproval => new(StatusLight.Busy, "phone_stage_approval"),
        // A token stays plugged in: there is no card to hold to the phone.
        PhoneSignerStage.WaitingForCard or PhoneSignerStage.Signing when state.Token is not null => new(StatusLight.Busy, "phone_stage_token"),
        PhoneSignerStage.WaitingForCard => new(StatusLight.Busy, "phone_stage_card"),
        PhoneSignerStage.Signing => new(StatusLight.Busy, "phone_stage_signing"),
        _ => state.Kind switch
        {
            PhonePanelKind.Intro => new(StatusLight.Idle, "phone_settings_none"),
            PhonePanelKind.Searching => new(StatusLight.Reader, "phone_status_searching", state.Phone),
            PhonePanelKind.ChooseCard => new(StatusLight.Reader, "phone_status_no_card"),
            PhonePanelKind.Connected => new(StatusLight.Ready, "phone_status_connected", state.Phone),
            PhonePanelKind.BluetoothOff => new(StatusLight.Error, "phone_bluetooth_off"),
            PhonePanelKind.BluetoothDenied => new(StatusLight.Error, "phone_bluetooth_denied"),
            _ => new(StatusLight.Error, "phone_bluetooth_missing"),
        },
    };

    /// <summary>The tray's badge is green while the phone has a card to sign with (docs/10 §0.2b, PS-13).</summary>
    public bool TrayConnected => Light is StatusLight.Ready or StatusLight.Busy;

    /// <summary>
    /// The tray's words while "Phone" is chosen: the source first, then this status (<paramref name="text"/>, the
    /// localized <see cref="TextKey"/>). With the window closed nothing looks for the phone
    /// (<paramref name="looking"/> false): the hint to open the app there would not connect anything, so the
    /// source stands alone.
    /// </summary>
    public string TrayText(string source, string text, bool looking) =>
        TextKey == "phone_status_searching" && !looking ? source : $"{source} · {text}";
}

public enum PhonePairingKind
{
    /// <summary>The code to scan with the phone's camera.</summary>
    Scan,
    /// <summary>The digits to type on the phone.</summary>
    Code,
    /// <summary>The phone is paired: the dialog closes.</summary>
    Done,
    Expired,
    Failed,
    /// <summary>This computer could not create or protect its key.</summary>
    Unavailable,
    BluetoothOff,
    BluetoothDenied,
    NoBluetooth,
}

/// <summary>What the connection dialog shows.</summary>
public sealed record PhonePairingView(PhonePairingKind Kind, string? Url = null, string Phone = "", string Code = "", int? AttemptsLeft = null)
{
    /// <summary>The six digits in two groups, easier to read across a desk: "121 052".</summary>
    public string SpacedCode => Code.Length == 6 ? $"{Code[..3]} {Code[3..]}" : Code;

    /// <summary>Null when no connection dialog is wanted.</summary>
    public static PhonePairingView? From(PhoneSignerComputer computer)
    {
        if (computer.Pairing is not { } pairing) return null;
        return pairing.Stage switch
        {
            PhonePairingStage.Failed when pairing.Url is null => new PhonePairingView(PhonePairingKind.Unavailable),
            PhonePairingStage.Failed => new PhonePairingView(PhonePairingKind.Failed),
            PhonePairingStage.Expired => new PhonePairingView(PhonePairingKind.Expired),
            PhonePairingStage.Connected => new PhonePairingView(PhonePairingKind.Done, Phone: pairing.Phone),
            PhonePairingStage.Code => new PhonePairingView(PhonePairingKind.Code, pairing.Url, pairing.Phone, pairing.Code, pairing.AttemptsLeft),
            // A code nobody can answer is worse than saying why: Bluetooth comes first while waiting.
            _ => computer.Connection switch
            {
                PhoneConnection.BluetoothOff => new PhonePairingView(PhonePairingKind.BluetoothOff),
                PhoneConnection.BluetoothDenied => new PhonePairingView(PhonePairingKind.BluetoothDenied),
                PhoneConnection.Unsupported => new PhonePairingView(PhonePairingKind.NoBluetooth),
                _ => new PhonePairingView(PhonePairingKind.Scan, pairing.Url),
            },
        };
    }
}
