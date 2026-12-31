import Foundation
import MoldSignKit

/// What the Sign page shows while the card is on a paired phone (PS-12): the phone's card or a card-sized
/// placeholder, one status line, one hint, at most one action. No GTK here, so every state is unit-tested.
struct PhonePanelContent: Equatable {
    enum Indicator: Equatable { case none, working, light(StatusLight.Light) }

    /// The phone's card. Nil: a placeholder with `icon`, `title` and `hint` inside.
    var face: CardArt.Face?
    /// The card is the one the phone announced last time; the phone is not connected now.
    var away = false
    var icon = "phone-symbolic"
    /// Under the card, or inside the placeholder.
    var title: String
    var hint: String
    /// Next to the indicator when the placeholder already carries `title`: "‹phone› is connected".
    var placeholderStatus = ""
    var indicator: Indicator = .none
    /// "Connect a phone…": nothing is paired yet.
    var offersConnect = false
    /// "⋯": connect another phone, forget one.
    var offersOptions = true
    /// One sentence for screen readers.
    var label: String

    init(panel: PhoneSignerPanel, stage: PhoneSignerStage?, busy: Bool, changingPIN: Bool = false) {
        switch panel.kind {
        case .intro:
            title = L10n.text(.phone_intro_title)
            hint = L10n.text(.phone_intro_body)
            offersConnect = true
            offersOptions = false
        case .searching:
            title = localized(.phone_status_searching, panel.phone)
            hint = L10n.text(.phone_status_searching_hint)
            indicator = .working
            away = true
        case .chooseCard:
            title = L10n.text(.phone_status_no_card)
            hint = L10n.text(.phone_status_no_card_hint)
            placeholderStatus = localized(.phone_status_connected, panel.phone)
            indicator = .light(.ready)
        case .connected:
            if let stage {
                title = stage.label(token: panel.token)
                indicator = .working
            } else if busy {
                title = L10n.text(changingPIN ? .ui_changing_pin : .ui_signing)
                indicator = .working
            } else {
                title = localized(.phone_status_connected, panel.phone)
                indicator = .light(.ready)
            }
            hint = ""
        case .bluetoothOff:
            title = L10n.text(.phone_bluetooth_off)
            hint = L10n.text(.phone_bluetooth_off_hint)
        case .bluetoothDenied:
            title = L10n.text(.phone_bluetooth_denied)
            hint = L10n.text(.phone_bluetooth_denied_hint)
        case .noBluetooth:
            title = L10n.text(.phone_bluetooth_missing)
            hint = L10n.text(.phone_bluetooth_missing_hint)
        }
        if [.bluetoothOff, .bluetoothDenied, .noBluetooth].contains(panel.kind) {
            icon = "bluetooth-disabled-symbolic"
            // One thing to fix first; phones are still managed in Preferences.
            offersOptions = false
        }
        label = hint.isEmpty ? title : "\(title). \(hint)"
        // Bluetooth problems hide the card: it could not be used anyway, and the reason must not be missed.
        guard let certificate = panel.certificate, panel.kind == .searching || panel.kind == .connected else { return }
        let connected = panel.kind == .connected
        face = CardArt.Face(surname: certificate.surname, givenNames: certificate.givenNames,
                            validUntil: certificate.notAfter.map(Format.cardDate), issuer: certificate.issuerName,
                            state: connected ? (busy && !changingPIN ? .busy : .ready) : .away(panel.phone), reader: panel.phone,
                            hueShift: CardArt.hueShift(sha1Hex: certificate.sha1Hex, fallback: panel.phone),
                            showsReader: false, reservesDisclosure: false,   // the line under the card names the phone
                            token: panel.token.map(CardArt.USBToken.init),
                            tokenHolder: panel.token == nil ? nil : CardItemContent.tokenIdentity(
                                holder: certificate.holder, organization: certificate.organizationName),
                            tokenCertificateCount: panel.token == nil ? 0 : 1)
        // A USB token is announced as the device it is, never as an identity card.
        let device = panel.token.map { "\($0.displayName), \(certificate.holder)" }
            ?? localized(.linux_identity_holder, certificate.holder)
        label = "\(device), \(label)"
    }
}
