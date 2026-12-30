import Foundation
import MoldSignKit

/// How many tries the user PIN has, read from the token without a PIN.
enum TokenPINAttempts: Equatable, Sendable {
    case remaining(Int)
    /// ePass2003 publishes only the configured maximum.
    case upTo(Int)

    init?(_ retries: TokenPINRetries) {
        if retries.hasExactRemaining, let value = retries.value { self = .remaining(value) }
        else if let maximum = retries.maximum, maximum > 0 { self = .upTo(maximum) }
        else { return nil }
    }

    /// The core refuses a change below two attempts: one wrong digit would block the PIN.
    var tooFew: Bool { if case .remaining(let value) = self { return value < 2 } else { return false } }

    var text: String {
        switch self {
        case .remaining(let value): return L10n.text(.ui_attempts_left_count, value)
        case .upTo(let value): return L10n.text(.token_attempts_up_to, value)
        }
    }
}

/// The local-reader operations behind the change sheet. Tests and demo mode replace them, so
/// neither can reach a token. An error thrown by `progress`, up to and including `.changing`, ends the change
/// with no PIN sent.
protocol TokenPINChanging: Sendable {
    func isAvailable(_ kind: USBTokenPIN) -> Bool
    func attempts(_ kind: USBTokenPIN, reader: String, certificate: Data) throws -> TokenPINAttempts?
    func change(_ kind: USBTokenPIN, current: String, new: String, reader: String, certificate: Data,
                insertion: String, progress: @escaping (TokenPINChangeStep) throws -> Void) throws -> TokenPINChangeOutcome
}

/// The core's own change for both token families, on Mac and iPhone alike.
struct CoreTokenPINChanger: TokenPINChanging {
    let service: SigningService

    func isAvailable(_ kind: USBTokenPIN) -> Bool {
        switch kind {
        case .ePass2003: return service.ePassPINChangeCapability().isAvailable
        case .safeNetUser: return service.safeNetPINChangeCapability().isAvailable
        default: return false
        }
    }

    func attempts(_ kind: USBTokenPIN, reader: String, certificate: Data) throws -> TokenPINAttempts? {
        switch kind {
        case .ePass2003: return TokenPINAttempts(try service.ePassUserPINLimit(reader: reader, expectedCertificate: certificate))
        case .safeNetUser: return TokenPINAttempts(try service.safeNetUserPINStatus(reader: reader, expectedCertificate: certificate))
        default: return nil
        }
    }

    func change(_ kind: USBTokenPIN, current: String, new: String, reader: String, certificate: Data,
                insertion: String, progress: @escaping (TokenPINChangeStep) throws -> Void) throws -> TokenPINChangeOutcome {
        switch kind {
        case .ePass2003:
            return try service.changeEPassUserPIN(current: current, new: new, confirmation: new, reader: reader,
                expectedCertificate: certificate, insertion: insertion, holderConsent: true, progress: progress)
        case .safeNetUser:
            return try service.changeSafeNetUserPIN(current: current, new: new, confirmation: new, reader: reader,
                expectedCertificate: certificate, insertion: insertion, holderConsent: true, progress: progress)
        default: throw TokenPINChangeStop.unsupportedProfile
        }
    }
}

/// Fictional tokens: the steps are shown and nothing is sent anywhere.
struct DemoTokenPINChanger: TokenPINChanging {
    var result = TokenPINChangeResultKind.changed
    var pause: TimeInterval = 0.4

    func isAvailable(_ kind: USBTokenPIN) -> Bool { kind == .ePass2003 || kind == .safeNetUser }

    func attempts(_ kind: USBTokenPIN, reader: String, certificate: Data) -> TokenPINAttempts? {
        kind == .ePass2003 ? .upTo(10) : .remaining(5)
    }

    func change(_ kind: USBTokenPIN, current: String, new: String, reader: String, certificate: Data,
                insertion: String, progress: @escaping (TokenPINChangeStep) throws -> Void) throws -> TokenPINChangeOutcome {
        for step in [TokenPINChangeStep.checkingCard, .readingStatus, .changing] {
            try progress(step)
            Thread.sleep(forTimeInterval: pause)
        }
        let remaining = result == .wrongCurrent ? 4 : result == .blocked ? 0 : nil
        let stage: TokenPINChangeStage = result == .changed ? .changeConfirmed : .changeDispatched
        let reply: TokenPINChangeReply = result == .changed ? .success : result == .wrongCurrent ? .wrongCurrent
            : result == .blocked ? .blocked : .transportFailure
        return TokenPINChangeOutcome(result: TokenPINChangeContract.classify(stage: stage, reply: reply, trusted: true,
            refusalProvesNoMutation: remaining != nil, remaining: remaining), affectedAccounts: [])
    }
}

/// How a token's PIN change ended, in the words of the sheet. It never holds a PIN.
struct TokenPINChangeReport: Equatable {
    enum End: Equatable {
        case changed(checked: Bool)
        case wrongCurrent(Int?)
        case blocked
        /// Final: the token may have either PIN.
        case unknown
        case refused
        /// Nothing left this device. The text says what to do next.
        case notSent(L10n.Key)
        /// The person stopped it before a PIN was sent. The saved PIN is still there.
        case cancelled
        /// Another token, another insertion or a withdrawn form.
        case unavailable
    }

    let end: End
    /// A PIN saved on this device was deleted before the change.
    var removedSavedPIN = false

    init(_ end: End, removedSavedPIN: Bool = false) {
        self.end = end
        self.removedSavedPIN = removedSavedPIN
    }

    init(_ result: TokenPINChangeResult, removedSavedPIN: Bool) {
        switch result.kind {
        case .changed: end = .changed(checked: true)
        case .changedPostcheckUnavailable: end = .changed(checked: false)
        case .wrongCurrent: end = .wrongCurrent(result.remaining)
        case .blocked: end = .blocked
        case .policyRefusedUnchanged, .stoppedBeforeChange: end = .refused
        case .notStarted, .cancelledBeforeSecret: end = .notSent(.token_change_status_unreadable)
        case .authenticationUnknown, .changeOutcomeUnknown: end = .unknown
        }
        self.removedSavedPIN = removedSavedPIN
    }

    /// Every one of these is raised by the core before a PIN leaves the device.
    init(_ stop: TokenPINChangeStop, removedSavedPIN: Bool) {
        let next: L10n.Key
        switch stop {
        case .cardChanged, .notLocalReader: next = .token_change_other_token
        case .input, .consentRequired: next = .token_change_check_fields
        case .retryBudgetUnsafe: next = .token_attempts_low
        case .statusUnknown: next = .token_change_status_unreadable
        case .unsupportedProfile, .preparation: next = .token_change_unsupported
        }
        self.init(.notSent(next), removedSavedPIN: removedSavedPIN)
    }

    /// The attempts the token itself reported with its refusal.
    var attempts: TokenPINAttempts? {
        switch end {
        case .wrongCurrent(let left?): return .remaining(left)
        case .blocked: return .remaining(0)
        default: return nil
        }
    }
}

/// One running change. Every field is touched on the main actor only, so a cancel and the start of sending
/// cannot both win.
@MainActor final class TokenPINChangeRun {
    /// Raised inside the core's progress callback, which then sends nothing.
    struct Stopped: Error {}
    var cancelled = false
    /// The callback allowed `.changing`: from here on an error proves nothing.
    var sending = false
    /// Why the callback itself stopped the change.
    var stop: TokenPINChangeReport.End?
    var removedSavedPIN = false
    var authority: AppModel.PINSaveAuthority?
}

/// Which of the token's actions the menu offers, in the order every platform uses.
struct TokenMenuContent: Equatable {
    enum Item: Equatable {
        case changePIN(enabled: Bool, reason: L10n.Key?)
        case newPINWithPUK
        case savePIN(enabled: Bool)
        case changeSavedPIN(enabled: Bool)
        case deleteSavedPIN(account: String)
        case help
    }
    let items: [Item]
}

/// One saved token PIN and, when that token is connected, the reader it is in.
struct SavedTokenRow: Identifiable, Equatable {
    let id: String
    let family: SavedTokenIdentityStore.Entry.Family
    let certificate: SigningService.CertificateSummary
    let verified: Bool
    let slot: CardSlot?
    var connected: Bool { slot != nil }
}

extension USBTokenPIN {
    var family: SavedTokenIdentityStore.Entry.Family {
        switch self {
        case .ePass2003: return .ePass2003
        case .safeNetUser, .safeNetSignature: return .idPrime
        #if os(macOS)
        case .safeNetClient: return .safeNetClient
        #if !APP_STORE
        case .cryptoMateClient: return .cryptoMateClient
        #endif
        #endif
        }
    }
}

extension SavedTokenIdentityStore.Entry.Family {
    var productName: String {
        switch self {
        case .ePass2003: return "ePass2003"
        case .idPrime, .sacMPass, .safeNetClient: return "SafeNet eToken"
        case .cryptoMateClient: return "CryptoMate64"
        }
    }
}

extension TokenPINChangeStep {
    var text: String {
        switch self {
        case .checkingCard: return L10n.text(.token_change_step_card)
        case .readingStatus: return L10n.text(.token_change_step_status)
        case .changing: return L10n.text(.token_change_step_changing)
        case .done: return L10n.text(.pin_change_done)
        }
    }
}
