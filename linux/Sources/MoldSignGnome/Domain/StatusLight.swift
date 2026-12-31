import Foundation
import MoldSignKit

/// The status light (docs/10 §0.1, UX-01): green = a card is ready, amber = reader only / card being read,
/// blue = signing or changing the PIN, red = error, none = nothing connected. Never the only signal: `text` always says the same.
/// GNOME has no tray: it goes to the Background portal (Quick Settings → Background Apps) and to the
/// Sign page's action bar.
struct StatusLight: Equatable {
    enum Light: String { case ready, reader, busy, error, idle }

    let light: Light
    let text: String
    var headline: String? = nil
    var detail: String? = nil
    var countText: String? = nil

    static func from(status: ReaderStatus, cardCount: Int, busy: Bool, changingPIN: Bool = false,
                     isUSBToken: Bool = false, hasUSBToken: Bool = false) -> StatusLight {
        if changingPIN { return StatusLight(light: .busy, text: L10n.text(.ui_changing_pin)) }
        if busy { return StatusLight(light: .busy, text: L10n.text(.ui_signing)) }
        switch status {
        case .ready(_, let holder, _):
            let count = cardCount > 1 ? localized(hasUSBToken || isUSBToken ? .status_devices_count : .ui_cards_value, String(cardCount)) : nil
            let state = L10n.text(.ui_ready_to_sign)
            let title = isUSBToken ? state + ": " + holder : localized(.ui_card_ready_value, holder)
            return StatusLight(light: .ready, text: [title, count].compactMap { $0 }.joined(separator: ", "),
                               headline: state, detail: holder, countText: count)
        case .reading:
            return StatusLight(light: .reader, text: L10n.text(.status_reading_device))
        case .chooseCertificate:
            return StatusLight(light: .reader, text: L10n.text(.token_choose_certificate))
        case .empty:
            return StatusLight(light: .reader, text: L10n.text(.ui_reader_connected_insert_your_card))
        case .busy:
            return StatusLight(light: .busy, text: L10n.text(.ui_signing))
        case .changingPIN:
            return StatusLight(light: .busy, text: L10n.text(.ui_changing_pin))
        case .error(let message, let recovery):
            return StatusLight(light: .error, text: recovery.isEmpty ? message : "\(message). \(recovery)")
        case .noReader:
            return StatusLight(light: .idle, text: L10n.text(.status_connect_device))
        }
    }
}

extension StatusLight {
    /// Sign page footer while the card is on a paired phone (PS-12).
    static func from(phone panel: PhoneSignerPanel, stage: PhoneSignerStage?, busy: Bool, changingPIN: Bool = false) -> StatusLight {
        if let stage { return StatusLight(light: .busy, text: stage.label(token: panel.token)) }
        if changingPIN { return StatusLight(light: .busy, text: L10n.text(.ui_changing_pin)) }
        if busy { return StatusLight(light: .busy, text: L10n.text(.ui_signing)) }
        switch panel.kind {
        case .intro: return StatusLight(light: .idle, text: L10n.text(.phone_settings_none))
        case .searching: return StatusLight(light: .reader, text: localized(.phone_status_searching, panel.phone))
        case .chooseCard: return StatusLight(light: .reader, text: L10n.text(.phone_status_no_card))
        case .connected: return StatusLight(light: .ready, text: localized(.phone_status_connected, panel.phone))
        case .bluetoothOff: return StatusLight(light: .error, text: L10n.text(.phone_bluetooth_off))
        case .bluetoothDenied: return StatusLight(light: .error, text: L10n.text(.phone_bluetooth_denied))
        case .noBluetooth: return StatusLight(light: .error, text: L10n.text(.phone_bluetooth_missing))
        }
    }
}

extension PhoneSignerStage {
    /// What the owner does on the phone right now. A token stays plugged in: there is no card to hold.
    func label(token: TokenFamily?) -> String {
        switch self {
        case .waitingForApproval: return L10n.text(.phone_stage_approval)
        case .waitingForCard where token != nil, .signing where token != nil: return L10n.text(.phone_stage_token)
        case .waitingForCard: return L10n.text(.phone_stage_card)
        case .signing: return L10n.text(.phone_stage_signing)
        }
    }
}
