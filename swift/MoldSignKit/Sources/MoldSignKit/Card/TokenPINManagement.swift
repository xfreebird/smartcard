import Foundation

/// Whether a native token PIN change is offered. The form without arguments always says no; the adapters use the
/// evidence-driven one.
public struct TokenPINChangeCapability: Equatable, Sendable {
    public let isAvailable: Bool
    public let reason: String
    public init() { isAvailable = false; reason = "notImplemented" }
    /// Evidence-driven gate for a reviewed adapter. Empty issues alone never enable the
    /// feature: the owner must also have physically accepted the native change on this
    /// platform (spec/token-pin-change.md "Evidence and preparation").
    public init(issues: [TokenPINChangeIssue], platformAccepted: Bool) {
        if let first = issues.first {
            isAvailable = false; reason = first.rawValue
        } else if !platformAccepted {
            isAvailable = false; reason = "ownerAcceptancePending"
        } else {
            isAvailable = true; reason = "available"
        }
    }
}

/// Platforms on which the owner allows the native adapter.
public enum TokenPINChangeAcceptance {
    /// Owner override (2026-12-30): the owner enables PIN change for hardware validation and
    /// accepts the open evidence gaps — issuer PIN policy is unconfirmed and the ePass
    /// remaining-probe's non-consuming behavior is unverified, so a probe or a wrong PIN can
    /// spend a retry. Set false to restore the evidence gate. Use dedicated test tokens.
    public static var ownerValidating = true
    public static let acceptedPlatforms: Set<String> = ["macOS", "iOS", "linux", "android", "windows", "windows-legacy"]
    #if os(macOS)
    public static let currentPlatform = "macOS"
    #elseif os(iOS)
    public static let currentPlatform = "iOS"
    #elseif os(Linux)
    public static let currentPlatform = "linux"
    #else
    public static let currentPlatform = "unknown"
    #endif
}

/// Reviewed evidence for the md940 physical user role. Identifiers name the records in
/// docs/reports/safenet-pin-change-capture-2026-12-30.md and the pinned OpenSC 0.27.1
/// sources; the complete issuer policy is still unconfirmed, so policyID stays empty
/// and the capability stays unavailable.
enum TokenPINChangeEvidenceRegistry {
    static let captureReport = "docs/reports/safenet-pin-change-capture-2026-12-30.md"
    static let md940User = TokenPINChangeEvidence(
        policyID: "",
        methodID: captureReport + "#findings",
        statusID: captureReport + "#findings",
        nonConsumingStatus: true,
        maximumPreservation: .methodContract,
        modeIndependentMethod: TokenPINModeIndependentMethod(
            methodID: captureReport + "#findings", evidenceID: captureReport,
            affectsOnlyUser: true, preservesModeAndPolicies: true))
    static let md940UserMode: TokenPINLinkMode = .unknown
    /// Conservative representation envelope, not confirmed issuer policy.
    static let md940UserPolicy = TokenPINPolicy(
        currentMinimum: 4, currentMaximum: 16, newMinimum: 4, newMaximum: 16,
        currentAlphabet: .digits, newAlphabet: .digits, storedLength: 16)

    /// Profile-level gate for menu enablement, without a card. The live flow still runs
    /// the full assess with bound identity, fresh counters and the affected scope.
    static var md940UserGateIssues: [TokenPINChangeIssue] {
        var issues: [TokenPINChangeIssue] = []
        let evidence = md940User
        if evidence.policyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.policyEvidenceMissing) }
        if evidence.methodID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.methodEvidenceMissing) }
        if !evidence.nonConsumingStatus || evidence.statusID.isEmpty { issues.append(.retryMetadataUnsafe) }
        if evidence.maximumPreservation == .unknown { issues.append(.maximumPreservationUnproven) }
        let independent = evidence.modeIndependentMethod.map {
            $0.methodID == evidence.methodID && !$0.evidenceID.isEmpty && $0.affectsOnlyUser && $0.preservesModeAndPolicies
        } ?? false
        if md940UserMode != .unlinked && !independent { issues.append(.modeScopeUnproven) }
        return issues
    }

    /// Reviewed evidence for the ePass2003 COS 40 08 18 physical user role. The change
    /// method and the authoritative maximum read are capture-backed; the case-1 remaining
    /// probe's non-consuming behavior is NOT yet evidenced on this issuance, and the
    /// complete issuer policy is unconfirmed, so the capability stays unavailable.
    static let ePassCaptureReport = "docs/reports/epass2003-pin-change-capture-2026-12-30.md"
    static let ePass2003User = TokenPINChangeEvidence(
        policyID: "",
        methodID: ePassCaptureReport + "#findings",
        statusID: ePassCaptureReport + "#findings",
        nonConsumingStatus: false,
        maximumPreservation: .authoritativeMaximum,
        modeIndependentMethod: nil)
    /// COS 40 30 18. OpenSC 0.27.1 sends the same change through its TDEA channel; there is no vendor
    /// capture and no owner change on this model yet.
    static let ePassTDEAReview = "docs/epass2003.md#pin-change-on-cos-40-30-18"
    static let ePass2003TDEAUser = TokenPINChangeEvidence(
        policyID: "",
        methodID: ePassTDEAReview,
        statusID: ePassTDEAReview,
        nonConsumingStatus: false,
        maximumPreservation: .authoritativeMaximum,
        modeIndependentMethod: nil)
    /// Conservative envelope: current keeps the signing rule (4–16 printable ASCII);
    /// new follows the application's 8–16 digit proposal. No fixed stored length.
    static let ePass2003UserPolicy = TokenPINPolicy(
        currentMinimum: 4, currentMaximum: 16, newMinimum: 8, newMaximum: 16,
        currentAlphabet: .printableASCII, newAlphabet: .digits, storedLength: 0)

    static var ePass2003UserGateIssues: [TokenPINChangeIssue] {
        var issues: [TokenPINChangeIssue] = []
        let evidence = ePass2003User
        if evidence.policyID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.policyEvidenceMissing) }
        if evidence.methodID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append(.methodEvidenceMissing) }
        if !evidence.nonConsumingStatus || evidence.statusID.isEmpty { issues.append(.retryMetadataUnsafe) }
        if evidence.maximumPreservation != .authoritativeMaximum { issues.append(.maximumPreservationUnproven) }
        return issues
    }
}

public enum TokenPINChangeProfile: String, Sendable {
    case ePass400818 = "epass2003-cos400818", ePass403018 = "epass2003-cos403018", md940 = "idprime-md940", unsupported
    var isEPass2003: Bool { self == .ePass400818 || self == .ePass403018 }
}
public enum TokenPINChangeRole: String, Sendable { case user, signature, administrator, unknown }
public enum TokenPINChangeTransport: String, Sendable { case localReader, nfc, phone, bridge, mcp, unattended, shortcut }
public enum TokenPINLinkMode: String, Sendable { case notApplicable, unlinked, linked, unknown }
public enum TokenPINAlphabet: String, Sendable { case digits, printableASCII, unknown }
public enum TokenPINCounterMeaning: String, Sendable { case remaining, attemptsUsed, unknown }
public enum TokenPINMaximumPreservation: String, Sendable { case unknown, methodContract, authoritativeMaximum }
public enum TokenPINScopeKind: String, Sendable { case exactDeviceRole, consentedBroader, ambiguous }

public struct TokenPINChangeTarget: Equatable, Sendable {
    public let profile: TokenPINChangeProfile
    public let role: TokenPINChangeRole
    public let transport: TokenPINChangeTransport
    public let reader: String
    public let insertion: String
    public let certificateSHA256: String
    public let keyBinding: String
    public let deviceBinding: String
    public init(profile: TokenPINChangeProfile, role: TokenPINChangeRole, transport: TokenPINChangeTransport,
                reader: String, insertion: String, certificateSHA256: String, keyBinding: String, deviceBinding: String) {
        self.profile = profile; self.role = role; self.transport = transport; self.reader = reader
        self.insertion = insertion; self.certificateSHA256 = certificateSHA256; self.keyBinding = keyBinding
        self.deviceBinding = deviceBinding
    }
}

/// Representation bounds and confirmed new-value policy are separate. This record never holds a PIN.
public struct TokenPINPolicy: Equatable, Sendable {
    public let currentMinimum: Int
    public let currentMaximum: Int
    public let newMinimum: Int
    public let newMaximum: Int
    public let currentAlphabet: TokenPINAlphabet
    public let newAlphabet: TokenPINAlphabet
    public let storedLength: Int
    public init(currentMinimum: Int, currentMaximum: Int, newMinimum: Int, newMaximum: Int,
                currentAlphabet: TokenPINAlphabet, newAlphabet: TokenPINAlphabet, storedLength: Int) {
        self.currentMinimum = currentMinimum; self.currentMaximum = currentMaximum
        self.newMinimum = newMinimum; self.newMaximum = newMaximum
        self.currentAlphabet = currentAlphabet; self.newAlphabet = newAlphabet; self.storedLength = storedLength
    }
    public var isWellFormed: Bool {
        currentMinimum > 0 && currentMinimum <= currentMaximum && currentMaximum <= 64 &&
        newMinimum > 0 && newMinimum <= newMaximum && newMaximum <= 64 &&
        currentAlphabet != .unknown && newAlphabet != .unknown &&
        (storedLength == 0 || (storedLength >= max(currentMaximum, newMaximum) && storedLength <= 64))
    }
}

public struct TokenPINRetries: Equatable, Sendable {
    public let meaning: TokenPINCounterMeaning
    public let value: Int?
    public let maximum: Int?
    public let low: Bool
    public init(meaning: TokenPINCounterMeaning = .unknown, value: Int? = nil, maximum: Int? = nil, low: Bool = false) {
        self.meaning = meaning; self.value = value; self.maximum = maximum; self.low = low
    }
    public var hasExactRemaining: Bool {
        guard meaning == .remaining, let value, (0...255).contains(value) else { return false }
        return maximum.map { (1...255).contains($0) && value <= $0 } ?? true
    }
}

/// Evidence IDs name reviewed documents/fixtures, not proof inferred from a reader, issuer or ATR.
public struct TokenPINChangeEvidence: Equatable, Sendable {
    public let policyID: String
    public let methodID: String
    public let statusID: String
    public let nonConsumingStatus: Bool
    public let maximumPreservation: TokenPINMaximumPreservation
    public let modeIndependentMethod: TokenPINModeIndependentMethod?
    public init(policyID: String = "", methodID: String = "", statusID: String = "", nonConsumingStatus: Bool = false,
                maximumPreservation: TokenPINMaximumPreservation = .unknown, modeIndependentMethod: TokenPINModeIndependentMethod? = nil) {
        self.policyID = policyID; self.methodID = methodID; self.statusID = statusID
        self.nonConsumingStatus = nonConsumingStatus; self.maximumPreservation = maximumPreservation
        self.modeIndependentMethod = modeIndependentMethod
    }
}

public struct TokenPINModeIndependentMethod: Equatable, Sendable {
    public let methodID: String
    public let evidenceID: String
    public let affectsOnlyUser: Bool
    public let preservesModeAndPolicies: Bool
    public init(methodID: String, evidenceID: String, affectsOnlyUser: Bool = false, preservesModeAndPolicies: Bool = false) {
        self.methodID = methodID; self.evidenceID = evidenceID
        self.affectsOnlyUser = affectsOnlyUser; self.preservesModeAndPolicies = preservesModeAndPolicies
    }
}

/// Describes a future invalidation decision; it performs no vault operation.
public struct TokenPINAffectedScope: Equatable, Sendable {
    public let kind: TokenPINScopeKind
    public let deviceBinding: String
    public let accountIDs: Set<String>
    public let evidenceID: String
    public let broaderInvalidationConsented: Bool
    public init(kind: TokenPINScopeKind = .ambiguous, deviceBinding: String = "", accountIDs: Set<String> = [],
                evidenceID: String = "", broaderInvalidationConsented: Bool = false) {
        self.kind = kind; self.deviceBinding = deviceBinding; self.accountIDs = accountIDs
        self.evidenceID = evidenceID; self.broaderInvalidationConsented = broaderInvalidationConsented
    }
}

public struct TokenPINChangePreparation: Equatable, Sendable {
    public let target: TokenPINChangeTarget
    public let policy: TokenPINPolicy
    public let evidenceRevision: String
    public init(target: TokenPINChangeTarget, policy: TokenPINPolicy, evidenceRevision: String) {
        self.target = target; self.policy = policy; self.evidenceRevision = evidenceRevision
    }
    public func matchesFresh(target: TokenPINChangeTarget, policy: TokenPINPolicy, evidenceRevision: String) -> Bool {
        !self.evidenceRevision.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            self.target == target && self.policy == policy && self.evidenceRevision == evidenceRevision
    }
}

public enum TokenPINChangeIssue: String, Sendable {
    case unsupportedProfile, roleNotUser, transportNotLocal, identityUnbound, invalidPolicy
    case policyEvidenceMissing, methodEvidenceMissing, retryMetadataUnsafe, retryBudgetUnsafe
    case maximumPreservationUnproven, modeScopeUnproven, affectedScopeUnproven
}
public enum TokenPINInputIssue: String, Sendable { case invalidPolicy, currentFormat, newFormat, confirmationMismatch, sameAsCurrent }
public enum TokenPINChangeStage: String, Sendable { case beforeSecret, authenticationDispatched, authenticationConfirmed, changeDispatched, changeConfirmed }
public enum TokenPINChangeReply: String, Sendable { case none, success, wrongCurrent, blocked, policyRefused, cancelled, transportFailure, malformed, otherRefusal }
public enum TokenPINChangeResultKind: String, Sendable {
    case notStarted, cancelledBeforeSecret, stoppedBeforeChange, wrongCurrent, blocked, policyRefusedUnchanged
    case authenticationUnknown, changeOutcomeUnknown, changed, changedPostcheckUnavailable
}
public enum TokenPINVaultImpact: String, Sendable { case keep, invalidateAffected }

public struct TokenPINChangeResult: Equatable, Sendable {
    public let kind: TokenPINChangeResultKind
    public let remaining: Int?
    public var mayHaveChanged: Bool { [.changeOutcomeUnknown, .changed, .changedPostcheckUnavailable].contains(kind) }
    public var vaultImpact: TokenPINVaultImpact {
        [.wrongCurrent, .blocked, .authenticationUnknown, .changeOutcomeUnknown, .changed, .changedPostcheckUnavailable].contains(kind) ? .invalidateAffected : .keep
    }
}

public enum TokenPINChangeContract {
    private static let minimumNewPINLength = 8
    private static func present(_ value: String) -> Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private static func digest(_ value: String) -> Bool { value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) } }
    private static func account(_ value: String, family: String? = nil, role: String? = nil) -> Bool {
        let parts = value.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        return parts.count == 4 && parts[0] == "token-v1" && ["epass2003", "idprime"].contains(parts[1]) &&
        ["user", "signature"].contains(parts[2]) && digest(parts[3]) &&
        (family == nil || family == parts[1]) && (role == nil || role == parts[2])
    }

    /// Empty issues means consistent evidence for adapter review, never enabled production support.
    public static func assess(target: TokenPINChangeTarget, policy: TokenPINPolicy, retries: TokenPINRetries,
                              evidence: TokenPINChangeEvidence, mode: TokenPINLinkMode,
                              scope: TokenPINAffectedScope) -> [TokenPINChangeIssue] {
        var issues: [TokenPINChangeIssue] = []
        if target.profile == .unsupported { issues.append(.unsupportedProfile) }
        if target.role != .user { issues.append(.roleNotUser) }
        if target.transport != .localReader { issues.append(.transportNotLocal) }
        if !present(target.reader) || !present(target.insertion) || !digest(target.certificateSHA256) || !present(target.keyBinding) { issues.append(.identityUnbound) }
        let profilePolicy = policy.isWellFormed && policy.newMaximum >= minimumNewPINLength &&
            policy.currentMinimum >= 4 && policy.currentMaximum <= 16 &&
            policy.newMinimum >= 4 && policy.newMaximum <= 16 && (target.profile != .md940 ||
            (policy.currentAlphabet == .digits && policy.newAlphabet == .digits && policy.storedLength == 16)) &&
            (!target.profile.isEPass2003 || policy.storedLength == 0)
        if !profilePolicy { issues.append(.invalidPolicy) }
        if !present(evidence.policyID) { issues.append(.policyEvidenceMissing) }
        if !present(evidence.methodID) { issues.append(.methodEvidenceMissing) }
        if !evidence.nonConsumingStatus || !present(evidence.statusID) || !retries.hasExactRemaining { issues.append(.retryMetadataUnsafe) }
        if !retries.hasExactRemaining || (retries.value ?? 0) < 2 || retries.low { issues.append(.retryBudgetUnsafe) }
        if evidence.maximumPreservation == .unknown || (evidence.maximumPreservation == .authoritativeMaximum && retries.maximum == nil) ||
            (target.profile.isEPass2003 && evidence.maximumPreservation != .authoritativeMaximum) { issues.append(.maximumPreservationUnproven) }
        let independent = evidence.modeIndependentMethod.map {
            $0.methodID == evidence.methodID && present($0.methodID) && present($0.evidenceID) &&
            $0.affectsOnlyUser && $0.preservesModeAndPolicies
        } ?? false
        if (target.profile == .md940 && (mode == .notApplicable || (mode != .unlinked && !independent))) ||
            (target.profile.isEPass2003 && mode != .notApplicable) { issues.append(.modeScopeUnproven) }
        let family = target.profile.isEPass2003 ? "epass2003" : "idprime"
        let exact = scope.kind == .exactDeviceRole && present(target.deviceBinding) && scope.deviceBinding == target.deviceBinding &&
            scope.accountIDs.allSatisfy { account($0, family: family, role: "user") }
        let broader = scope.kind == .consentedBroader && scope.broaderInvalidationConsented && scope.accountIDs.allSatisfy { account($0) }
        if !present(scope.evidenceID) || !(exact || broader) { issues.append(.affectedScopeUnproven) }
        return issues
    }

    /// No normalization, logging, storage or authentication. Values are not retained in any record.
    public static func validate(current: String, new: String, confirmation: String, policy: TokenPINPolicy) -> TokenPINInputIssue? {
        guard policy.isWellFormed && policy.newMaximum >= minimumNewPINLength else { return .invalidPolicy }
        func accepts(_ value: String, _ minimum: Int, _ maximum: Int, _ alphabet: TokenPINAlphabet) -> Bool {
            let bytes = value.utf8
            return (minimum...maximum).contains(bytes.count) && bytes.allSatisfy {
                alphabet == .digits ? (48...57).contains($0) : (32...126).contains($0)
            }
        }
        guard accepts(current, policy.currentMinimum, policy.currentMaximum, policy.currentAlphabet) else { return .currentFormat }
        // Intersect the issued policy with the application proposal; never rewrite either bound.
        guard accepts(new, policy.newMinimum, policy.newMaximum, policy.newAlphabet) &&
            accepts(new, minimumNewPINLength, policy.newMaximum, .digits) else { return .newFormat }
        guard new == confirmation else { return .confirmationMismatch }
        return current == new ? .sameAsCurrent : nil
    }

    /// A phase snapshot is supplied by a future adapter. This classifier performs no device/vault work.
    public static func classify(stage: TokenPINChangeStage, reply: TokenPINChangeReply, trusted: Bool = false,
                                refusalProvesNoMutation: Bool = false, remaining: Int? = nil,
                                postcheckUnavailable: Bool = false) -> TokenPINChangeResult {
        let known = trusted ? remaining.flatMap { (0...255).contains($0) ? $0 : nil } : nil
        func result(_ kind: TokenPINChangeResultKind, _ count: Int? = nil) -> TokenPINChangeResult { .init(kind: kind, remaining: count) }
        func success() -> TokenPINChangeResult { result(postcheckUnavailable ? .changedPostcheckUnavailable : .changed) }
        if stage == .changeConfirmed { return success() }
        if stage == .beforeSecret { return result(reply == .cancelled ? .cancelledBeforeSecret : .notStarted) }
        if stage == .authenticationConfirmed { return result(.stoppedBeforeChange) }
        if stage == .changeDispatched && trusted && reply == .success { return success() }
        if trusted && (stage != .changeDispatched || refusalProvesNoMutation) {
            if reply == .wrongCurrent { return known == 0 ? result(.blocked, 0) : result(.wrongCurrent, known) }
            if reply == .blocked { return result(.blocked, 0) }
            if reply == .policyRefused { return result(.policyRefusedUnchanged) }
        }
        if stage == .authenticationDispatched && trusted && reply == .success { return result(.stoppedBeforeChange) }
        return result(stage == .changeDispatched ? .changeOutcomeUnknown : .authenticationUnknown)
    }
}
