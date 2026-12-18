import Foundation
import MoldSignKit

/// How a PIN change ended, for its sheet.
enum PINChangeOutcome: Equatable {
    enum Storage: Equatable {
        case keep, replace, delete, deleteFailed
    }

    /// All three of the card's PINs are the new one. The counters are nil when the card could not be read once more.
    case changed(CardPINStatus?, saved: Storage)
    /// The card stopped the change, or the app refused the two PINs before sending anything.
    case stopped(PINChangeError, saved: Storage)
    /// The card or the reader failed before anything was changed.
    case failed(PresentedError)
    /// No card in a reader of this device.
    case unavailable

    var succeeded: Bool { if case .changed = self { return true } else { return false } }

    /// False while another try with the typed PINs can still help: a wrong or refused PIN, a card that went away.
    var isFinal: Bool {
        switch self {
        case .changed, .unavailable: return true
        case .failed: return false
        case .stopped(let error, _):
            return !error.messages.contains { message in
                switch message {
                case .runAgain, .wrongPIN, .newPINFormat, .currentPINLength, .newPINSameAsCurrent: return true
                default: return false
                }
            }
        }
    }

    /// What the sheet says, most important first.
    var lines: [String] {
        switch self {
        case .changed(let counters, let saved):
            var lines = [L10n.text(.pin_change_done)]
            if let counters { lines.append(L10n.text(.pin_change_attempts, counters.triesLeft, counters.maxTries)) }
            return lines + saved.lines
        case .stopped(let error, let saved): return error.messages.map(\.text) + saved.lines
        case .failed(let error): return [error.message, error.recovery].filter { !$0.isEmpty }
        case .unavailable: return [L10n.text(.pin_change_reader_only)]
        }
    }
}

extension PINChangeOutcome.Storage {
    fileprivate var lines: [String] {
        switch self {
        case .keep: return []
        case .replace: return [L10n.text(.pin_change_saved_replaced)]
        case .delete: return [L10n.text(.pin_change_saved_deleted)]
        case .deleteFailed: return [L10n.text(.identity_access_delete_failed)]
        }
    }
}

extension PINChangeMessage {
    var text: String {
        switch self {
        case .newPINFormat: return L10n.text(.pin_change_new_format)
        case .currentPINLength: return L10n.text(.pin_change_current_length)
        case .newPINSameAsCurrent: return L10n.text(.pin_change_same)
        case .wrongPIN(let remaining): return L10n.text(.pin_change_wrong, remaining)
        case .blocked: return L10n.text(.pin_change_blocked)
        case .anotherPINBlocked: return L10n.text(.pin_change_blocked_other)
        case .differentPIN(let remaining): return L10n.text(.pin_change_different, remaining)
        case .refused(let status): return L10n.text(.pin_change_refused, String(format: "%04X", status))
        case .interrupted: return L10n.text(.pin_change_interrupted)
        case .runAgain: return L10n.text(.pin_change_incomplete)
        case .signingUsesCurrentPIN: return L10n.text(.pin_change_still_current)
        case .signingMayUseNewPIN: return L10n.text(.pin_change_main_unknown)
        }
    }
}

extension PINChangeStep {
    var text: String {
        switch self {
        case .checkingCard: return L10n.text(.pin_change_step_card)
        case .checkingCurrentPIN: return L10n.text(.pin_change_step_current)
        case .changing(let reference):
            return L10n.text(.pin_change_step_changing, (CardPINReference.changeOrder.firstIndex(of: reference) ?? 0) + 1)
        case .done: return L10n.text(.pin_change_done)
        }
    }
}
