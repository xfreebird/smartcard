import Foundation
import MoldSignKit

/// Debug screenshots of the phone states without Bluetooth or a paired phone (PS-12). Demo sessions only:
///
///     MSIGN_DEMO_CARDS=1 MSIGN_DEMO_PHONE=connected .build/debug/moldsign-gnome
///
/// `MSIGN_DEMO_PHONE`: `intro` · `searching` (no card known yet) · `away` (the card it announced last time) ·
/// `choose` · `connected` · `off` · `denied` · `none`. `MSIGN_DEMO_PAIRING` (what the connection dialog shows):
/// `scan` · `code` · `wrong` · `expired` · `failed` · `off`. Release builds have neither.
enum PhonePreview {
    static let phone = "iPhone 13 Pro"

    static func panel(certificate: SigningService.CertificateSummary?) -> PhoneSignerPanel? {
        #if MOLDSIGN_DEMO
        switch ProcessInfo.processInfo.environment["MSIGN_DEMO_PHONE"]?.lowercased() {
        case "intro": return PhoneSignerPanel(kind: .intro)
        case "searching": return PhoneSignerPanel(kind: .searching, phone: phone)
        case "away": return PhoneSignerPanel(kind: .searching, phone: phone, certificate: certificate)
        case "choose": return PhoneSignerPanel(kind: .chooseCard, phone: phone)
        case "connected": return PhoneSignerPanel(kind: certificate == nil ? .chooseCard : .connected, phone: phone, certificate: certificate)
        case "token", "safenet", "token-away":
            let family = ProcessInfo.processInfo.environment["MSIGN_DEMO_PHONE"]?.lowercased() == "safenet" ? TokenFamily.idPrime : .ePass2003
            let away = ProcessInfo.processInfo.environment["MSIGN_DEMO_PHONE"]?.lowercased() == "token-away"
            return PhoneSignerPanel(kind: away ? .searching : .connected, phone: phone, certificate: certificate, token: family)
        case "off": return PhoneSignerPanel(kind: .bluetoothOff, phone: phone)
        case "denied": return PhoneSignerPanel(kind: .bluetoothDenied, phone: phone)
        case "none": return PhoneSignerPanel(kind: .noBluetooth, phone: phone)
        default: return nil
        }
        #else
        return nil
        #endif
    }

    static var pairing: PhoneSignerPairingView? {
        #if MOLDSIGN_DEMO
        // A fixed, fictional link: nothing answers it.
        let url = URL(string: "esemnbun://pair?v=1&k=A2V4YW1wbGUtb25seS1ub3QtYS1yZWFsLWtleS0wMTIzNDU2&s=ZXhhbXBsZS1vbmx5LTAxMjM0NQ&n=Fedora")
        switch ProcessInfo.processInfo.environment["MSIGN_DEMO_PAIRING"]?.lowercased() {
        case "scan": return PhoneSignerPairingView(kind: .scan, url: url)
        case "code": return PhoneSignerPairingView(kind: .code, url: url, phone: phone, code: "121052")
        case "wrong": return PhoneSignerPairingView(kind: .code, url: url, phone: phone, code: "121052", attemptsLeft: 2)
        case "expired": return PhoneSignerPairingView(kind: .expired)
        case "failed": return PhoneSignerPairingView(kind: .failed)
        case "off": return PhoneSignerPairingView(kind: .bluetoothOff)
        default: return nil
        }
        #else
        return nil
        #endif
    }
}
