using MoldSign.Core;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Services;

/// <summary>
/// Fixed phone-signer states for UI validation in Debug builds: no key, no Bluetooth, no signing.
/// MSIGN_DEMO_PHONE=intro|searching|away|choose|connected|token|safenet|token-away|off|denied|none shows the Sign page's phone panel,
/// MSIGN_DEMO_PAIRING=scan|code|wrong|expired|failed|off opens the connection dialog. Release builds ignore both.
/// </summary>
internal static class PhonePreview
{
#if DEBUG
    private const string Phone = "iPhone 13 Pro";

    public static PhonePanelState? Panel => Environment.GetEnvironmentVariable("MSIGN_DEMO_PHONE") switch
    {
        "intro" => new PhonePanelState(PhonePanelKind.Intro),
        "searching" => new PhonePanelState(PhonePanelKind.Searching, Phone),
        "away" => new PhonePanelState(PhonePanelKind.Searching, Phone, Card),
        "choose" => new PhonePanelState(PhonePanelKind.ChooseCard, Phone),
        "connected" => new PhonePanelState(PhonePanelKind.Connected, Phone, Card),
        "token" => new PhonePanelState(PhonePanelKind.Connected, Phone, Card, TokenFamily.EPass2003),
        "safenet" => new PhonePanelState(PhonePanelKind.Connected, Phone, Card, TokenFamily.IdPrime),
        "token-away" => new PhonePanelState(PhonePanelKind.Searching, Phone, Card, TokenFamily.EPass2003),
        "off" => new PhonePanelState(PhonePanelKind.BluetoothOff, Phone),
        "denied" => new PhonePanelState(PhonePanelKind.BluetoothDenied, Phone),
        "none" => new PhonePanelState(PhonePanelKind.NoBluetooth, Phone),
        _ => null,
    };

    public static PhonePairingView? Pairing => Environment.GetEnvironmentVariable("MSIGN_DEMO_PAIRING") switch
    {
        // A well-formed link with fictional key material: scanning it leads nowhere.
        "scan" => new PhonePairingView(PhonePairingKind.Scan,
            "esemnbun://pair?v=1&k=AgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&s=AAAAAAAAAAAAAAAAAAAAAA&n=Exemplu"),
        "code" => new PhonePairingView(PhonePairingKind.Code, null, Phone, "121052"),
        "wrong" => new PhonePairingView(PhonePairingKind.Code, null, Phone, "121052", 2),
        "expired" => new PhonePairingView(PhonePairingKind.Expired),
        "failed" => new PhonePairingView(PhonePairingKind.Failed),
        "off" => new PhonePairingView(PhonePairingKind.BluetoothOff),
        _ => null,
    };

    private static CertificateSummary Card => MoldSign.Desktop.Identity.DemoIdentity.Certificate();
#else
    public static PhonePanelState? Panel => null;
    public static PhonePairingView? Pairing => null;
#endif
}
