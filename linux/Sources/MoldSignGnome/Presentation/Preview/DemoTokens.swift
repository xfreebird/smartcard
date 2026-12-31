import Foundation
import MoldSignKit

/// Fictional USB tokens (`MSIGN_DEMO_CARDS=tokens`): a SafeNet and an ePass2003 token connected and a third one
/// known only by its saved PIN. No PC/SC, keyring or PIN is involved.
///
/// `MSIGN_DEMO_TOKEN_PIN` chooses how a PIN change ends in a Debug build: `changed` (default) · `postcheck` ·
/// `wrong` · `blocked` · `unknown` · `progress` (stays at the changing step for a minute).
enum DemoTokens {
    static let readers = ["SafeNet eToken 5110 00 00", "FS USB Token 01 00"]

    static func status(_ family: TokenFamily) -> TokenPINRetries {
        family == .idPrime ? TokenPINRetries(meaning: .remaining, value: 15) : TokenPINRetries(maximum: 10)
    }

    private static var scenario: String {
        #if MOLDSIGN_DEMO
        return ProcessInfo.processInfo.environment["MSIGN_DEMO_TOKEN_PIN"]?.lowercased() ?? ""
        #else
        return ""
        #endif
    }

    /// Runs on the card queue, like the real change.
    static func change(progress: (TokenPINChangeStep) throws -> Void) rethrows -> TokenPINChangeOutcome {
        for step in [TokenPINChangeStep.checkingCard, .readingStatus, .changing] {
            try progress(step)
            Thread.sleep(forTimeInterval: scenario == "progress" && step == .changing ? 60 : 0.4)
        }
        return outcome(scenario)
    }

    static func outcome(_ scenario: String) -> TokenPINChangeOutcome {
        let result: TokenPINChangeResult
        switch scenario {
        case "wrong":
            result = TokenPINChangeContract.classify(stage: .changeDispatched, reply: .wrongCurrent, trusted: true,
                                                     refusalProvesNoMutation: true, remaining: 14)
        case "blocked":
            result = TokenPINChangeContract.classify(stage: .changeDispatched, reply: .blocked, trusted: true,
                                                     refusalProvesNoMutation: true)
        case "unknown":
            result = TokenPINChangeContract.classify(stage: .changeDispatched, reply: .transportFailure)
        default:
            result = TokenPINChangeContract.classify(stage: .changeConfirmed, reply: .success, trusted: true,
                                                     postcheckUnavailable: scenario == "postcheck")
        }
        return TokenPINChangeOutcome(result: result, affectedAccounts: [])
    }
}
