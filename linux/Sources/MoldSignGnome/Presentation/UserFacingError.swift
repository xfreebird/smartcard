import Foundation
import MoldSignKit

enum UserFacingError {
    /// The document itself cannot be signed as it is (protected, damaged, or its stamp picture is refused):
    /// its row says what to do about it, because the batch goes on without a message of its own.
    static func isDocumentFailure(_ error: Error) -> Bool {
        guard case CardError.signFailed(let message) = error else { return false }
        return [PDFSigningFailure.encrypted, PDFSigningFailure.damaged, PDFSigningFailure.emblem].contains(message)
    }

    /// One line for a document's row in the Sign list.
    static func documentLine(_ error: Error, describe: (Error) -> (message: String, recovery: String)) -> String {
        let text = describe(error)
        guard isDocumentFailure(error), !text.recovery.isEmpty else { return text.message }
        return text.message + ". " + text.recovery
    }

    /// The shown line is the missing timestamp: "Signing without internet" belongs beside it.
    static func explainsOffline(_ line: String) -> Bool { line == L10n.text(.timestamp_failed) }

    // MARK: - Errors (docs/09 §3.3)

    /// A photo transfer never signs or asks for a PIN. Only a missing saved
    /// preview calls for saving the details on the phone.
    static func identityRead(_ error: Error, phone: Bool) -> L10n.Key {
        switch error {
        case TravelDocumentReader.Failure.wrongCard, CardError.cardChanged:
            return phone ? .phone_preview_mismatch : .identity_mismatch
        case TravelDocumentReader.Failure.authenticationFailed where !phone:
            return .identity_auth_failed
        case let failure as PhoneSignerFailure where phone:
            switch failure.code {
            case .declined: return .phone_preview_declined
            case .cancelled: return .phone_preview_cancelled
            case .busy: return .phone_preview_busy
            case .noCard: return .phone_preview_missing
            case .cardChanged: return .phone_preview_mismatch
            case .unsupported: return .phone_error_update
            case .connectionLost: return .phone_error_connection
            default: return .phone_preview_failed
            }
        default: return phone ? .phone_preview_failed : .identity_failed
        }
    }

    /// A request answered by a paired phone (PS-12). Card errors keep their usual copy; nothing here suggests
    /// typing a PIN on this computer.
    static func describePhone(_ error: Error) -> (message: String, recovery: String) {
        switch error {
        case CardError.cardChanged:
            return (L10n.text(.phone_error_card_changed), "")
        case let failure as PhoneSignerFailure:
            switch failure.code {
            case .busy: return (L10n.text(.phone_error_busy), L10n.text(.phone_error_busy_recovery))
            case .noCard: return (L10n.text(.phone_error_no_card), L10n.text(.phone_error_no_card_recovery))
            case .unsupported: return (L10n.text(.phone_error_update), "")
            case .connectionLost: return (L10n.text(.phone_error_connection), L10n.text(.phone_error_connection_recovery))
            case .cardChanged: return (L10n.text(.phone_error_card_changed), "")
            case .cancelled: return (L10n.text(.phone_error_timeout), L10n.text(.ui_try_again))
            default: return (L10n.text(.phone_error_card), L10n.text(.ui_try_again))
            }
        default:
            return describe(error)
        }
    }

    static func describe(_ error: Error) -> (message: String, recovery: String) {
        switch error {
        case IDPrimeMPassError.unavailable:
            return (L10n.text(.token_mpass_sac_unavailable), "")
        case IDPrimeMPassError.outcomeUnknown:
            return (L10n.text(.token_mpass_sac_unknown), "")
        case IDPrimeMPassError.invalidSignature:
            return (L10n.text(.token_mpass_sac_invalid_signature), "")
        #if os(Linux)
        case IDPrimeMPassError.pinCountLow:
            return (L10n.text(.token_mpass_sac_pin_count_low), "")
        #endif
        case CardError.wrongPIN(let remaining):
            return (L10n.text(.ui_incorrect_pin), remaining.map { localized(.ui_attempts_remaining_value, String($0)) } ?? "")
        case CardError.pinBlocked:
            return (L10n.text(.linux_pin_blocked), L10n.text(.ui_unblock_it_at_cev))
        case CardError.noReader:
            return (L10n.text(.ui_connect_the_reader), L10n.text(.ui_check_that_the_pcscd_service_is_running))
        case CardError.noCard:
            return (L10n.text(.ui_insert_the_card), "")
        case CardError.cardNotResponding:
            return (L10n.text(.ui_the_card_does_not_respond), L10n.text(.ui_remove_and_re_insert_the_card))
        case CardError.cardChanged, RomanianCEIError.identityMismatch:
            return (L10n.text(.linux_card_changed), L10n.text(.ui_check_the_holder_and_sign_again))
        case is RomanianCEIError:
            // The core's own sentence is English: a Romanian card fails in the app's language like any card.
            return (L10n.text(.error_sign_failed), L10n.text(.ui_remove_and_re_insert_the_card))
        case CardError.apduError(0x6985):
            return (L10n.text(.ui_the_card_is_in_an_invalid_state), L10n.text(.ui_remove_and_re_insert_the_card))
        case CardError.apduError(0x6988), CardError.macVerificationFailed:
            return (L10n.text(.ui_the_secure_session_was_interrupted), L10n.text(.ui_try_again))
        case CardError.signFailed(PDFSigningFailure.encrypted):
            return (L10n.text(.error_pdf_encrypted), L10n.text(.error_pdf_encrypted_recovery))
        case CardError.signFailed(PDFSigningFailure.damaged):
            return (L10n.text(.error_pdf_damaged), L10n.text(.error_pdf_damaged_recovery))
        case CardError.signFailed(PDFSigningFailure.emblem):
            return (L10n.text(.error_stamp_picture), L10n.text(.error_stamp_picture_recovery))
        case CardError.signFailed("SafeNet PIN rejected"), CardError.signFailed("CryptoMate64 PIN rejected"):
            // The installed client may not report a remaining attempt count.
            return (L10n.text(.ui_incorrect_pin), "")
        case CardError.signFailed(let message) where message.hasPrefix("ePass2003 PIN outcome unknown")
                                               || message.hasPrefix("SafeNet PIN outcome unknown")
                                               || message.hasPrefix("CryptoMate64 PIN outcome unknown"):
            return (L10n.text(.token_epass_pin_unknown), "")
        case CardError.signFailed(let message) where message.hasPrefix("TSA"):
            return (L10n.text(.timestamp_failed), "")
        case CardError.signFailed:
            return (L10n.text(.error_sign_failed), L10n.text(.ui_try_again))
        case is TrustServices.NetworkError:
            return (L10n.text(.ui_pki_services_are_not_responding), L10n.text(.ui_check_the_connection_and_try_again))
        case let token as UnsupportedTokenError:
            return (localized(.token_recognized_unsupported, token.family.displayName), "")
        case let error as CocoaError where error.code == .fileWriteNoPermission || error.code == .fileWriteFileExists:
            return (L10n.text(.ui_the_signed_file_could_not_be_saved), L10n.text(.ui_choose_a_folder_you_have_permission_to_write_to))
        default:
            return (error.localizedDescription, L10n.text(.ui_try_again))
        }
    }
}
