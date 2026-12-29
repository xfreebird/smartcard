package md.moldsign.core

/** Pure review contract. No token PIN-change adapter is implemented or enabled. */
class TokenPinChangeCapability { val isAvailable = false; val reason = "notImplemented" }
enum class TokenPinChangeProfile(val id: String) { EPASS400818("epass2003-cos400818"), MD940("idprime-md940"), UNSUPPORTED("unsupported") }
enum class TokenPinChangeRole(val id: String) { USER("user"), SIGNATURE("signature"), ADMINISTRATOR("administrator"), UNKNOWN("unknown") }
enum class TokenPinChangeTransport(val id: String) { LOCAL_READER("localReader"), NFC("nfc"), PHONE("phone"), BRIDGE("bridge"), MCP("mcp"), UNATTENDED("unattended"), SHORTCUT("shortcut") }
enum class TokenPinLinkMode(val id: String) { NOT_APPLICABLE("notApplicable"), UNLINKED("unlinked"), LINKED("linked"), UNKNOWN("unknown") }
enum class TokenPinAlphabet(val id: String) { DIGITS("digits"), PRINTABLE_ASCII("printableASCII"), UNKNOWN("unknown") }
enum class TokenPinCounterMeaning(val id: String) { REMAINING("remaining"), ATTEMPTS_USED("attemptsUsed"), UNKNOWN("unknown") }
enum class TokenPinMaximumPreservation(val id: String) { UNKNOWN("unknown"), METHOD_CONTRACT("methodContract"), AUTHORITATIVE_MAXIMUM("authoritativeMaximum") }
enum class TokenPinScopeKind(val id: String) { EXACT_DEVICE_ROLE("exactDeviceRole"), CONSENTED_BROADER("consentedBroader"), AMBIGUOUS("ambiguous") }

data class TokenPinChangeTarget(val profile: TokenPinChangeProfile, val role: TokenPinChangeRole,
    val transport: TokenPinChangeTransport, val reader: String, val insertion: String,
    val certificateSHA256: String, val keyBinding: String, val deviceBinding: String)

/** Representation bounds and confirmed new-value policy are separate; no PIN value is retained. */
data class TokenPinPolicy(val currentMinimum: Int, val currentMaximum: Int, val newMinimum: Int, val newMaximum: Int,
    val currentAlphabet: TokenPinAlphabet, val newAlphabet: TokenPinAlphabet, val storedLength: Int) {
    val isWellFormed: Boolean get() = currentMinimum > 0 && currentMinimum <= currentMaximum && currentMaximum <= 64 &&
        newMinimum > 0 && newMinimum <= newMaximum && newMaximum <= 64 &&
        currentAlphabet != TokenPinAlphabet.UNKNOWN && newAlphabet != TokenPinAlphabet.UNKNOWN &&
        (storedLength == 0 || storedLength in maxOf(currentMaximum, newMaximum)..64)
}

data class TokenPinRetries(val meaning: TokenPinCounterMeaning = TokenPinCounterMeaning.UNKNOWN,
    val value: Int? = null, val maximum: Int? = null, val low: Boolean = false) {
    val hasExactRemaining: Boolean get() = meaning == TokenPinCounterMeaning.REMAINING && value != null &&
        value in 0..255 && (maximum == null || (maximum in 1..255 && value <= maximum))
}

data class TokenPinModeIndependentMethod(val methodID: String, val evidenceID: String,
    val affectsOnlyUser: Boolean = false, val preservesModeAndPolicies: Boolean = false)

/** IDs reference reviewed evidence. A reader, issuer, ATR or arbitrary ID is not proof. */
data class TokenPinChangeEvidence(val policyID: String = "", val methodID: String = "", val statusID: String = "",
    val nonConsumingStatus: Boolean = false,
    val maximumPreservation: TokenPinMaximumPreservation = TokenPinMaximumPreservation.UNKNOWN,
    val modeIndependentMethod: TokenPinModeIndependentMethod? = null)

/** A future invalidation decision only; never edits the vault. Defensively copies account IDs. */
class TokenPinAffectedScope(val kind: TokenPinScopeKind = TokenPinScopeKind.AMBIGUOUS,
    val deviceBinding: String = "", accountIDs: Collection<String> = emptyList(), val evidenceID: String = "",
    val broaderInvalidationConsented: Boolean = false) {
    private val boundAccounts = accountIDs.toSet()
    val accountIDs: Set<String> get() = boundAccounts.toSet()
}

data class TokenPinChangePreparation(val target: TokenPinChangeTarget, val policy: TokenPinPolicy, val evidenceRevision: String) {
    fun matchesFresh(target: TokenPinChangeTarget, policy: TokenPinPolicy, evidenceRevision: String): Boolean =
        this.evidenceRevision.isNotBlank() && this.target == target && this.policy == policy && this.evidenceRevision == evidenceRevision
}

enum class TokenPinChangeIssue(val id: String) {
    UNSUPPORTED_PROFILE("unsupportedProfile"), ROLE_NOT_USER("roleNotUser"), TRANSPORT_NOT_LOCAL("transportNotLocal"),
    IDENTITY_UNBOUND("identityUnbound"), INVALID_POLICY("invalidPolicy"), POLICY_EVIDENCE_MISSING("policyEvidenceMissing"),
    METHOD_EVIDENCE_MISSING("methodEvidenceMissing"), RETRY_METADATA_UNSAFE("retryMetadataUnsafe"), RETRY_BUDGET_UNSAFE("retryBudgetUnsafe"),
    MAXIMUM_PRESERVATION_UNPROVEN("maximumPreservationUnproven"), MODE_SCOPE_UNPROVEN("modeScopeUnproven"), AFFECTED_SCOPE_UNPROVEN("affectedScopeUnproven")
}
enum class TokenPinInputIssue(val id: String) { INVALID_POLICY("invalidPolicy"), CURRENT_FORMAT("currentFormat"), NEW_FORMAT("newFormat"), CONFIRMATION_MISMATCH("confirmationMismatch"), SAME_AS_CURRENT("sameAsCurrent") }
enum class TokenPinChangeStage(val id: String) { BEFORE_SECRET("beforeSecret"), AUTHENTICATION_DISPATCHED("authenticationDispatched"), AUTHENTICATION_CONFIRMED("authenticationConfirmed"), CHANGE_DISPATCHED("changeDispatched"), CHANGE_CONFIRMED("changeConfirmed") }
enum class TokenPinChangeReply(val id: String) { NONE("none"), SUCCESS("success"), WRONG_CURRENT("wrongCurrent"), BLOCKED("blocked"), POLICY_REFUSED("policyRefused"), CANCELLED("cancelled"), TRANSPORT_FAILURE("transportFailure"), MALFORMED("malformed"), OTHER_REFUSAL("otherRefusal") }
enum class TokenPinChangeResultKind(val id: String) { NOT_STARTED("notStarted"), CANCELLED_BEFORE_SECRET("cancelledBeforeSecret"), STOPPED_BEFORE_CHANGE("stoppedBeforeChange"), WRONG_CURRENT("wrongCurrent"), BLOCKED("blocked"), POLICY_REFUSED_UNCHANGED("policyRefusedUnchanged"), AUTHENTICATION_UNKNOWN("authenticationUnknown"), CHANGE_OUTCOME_UNKNOWN("changeOutcomeUnknown"), CHANGED("changed"), CHANGED_POSTCHECK_UNAVAILABLE("changedPostcheckUnavailable") }
enum class TokenPinVaultImpact(val id: String) { KEEP("keep"), INVALIDATE_AFFECTED("invalidateAffected") }

data class TokenPinChangeResult(val kind: TokenPinChangeResultKind, val remaining: Int? = null) {
    val mayHaveChanged: Boolean get() = kind in setOf(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN,
        TokenPinChangeResultKind.CHANGED, TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE)
    val vaultImpact: TokenPinVaultImpact get() = if (kind in setOf(TokenPinChangeResultKind.WRONG_CURRENT,
        TokenPinChangeResultKind.BLOCKED, TokenPinChangeResultKind.AUTHENTICATION_UNKNOWN,
        TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN, TokenPinChangeResultKind.CHANGED,
        TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE)) TokenPinVaultImpact.INVALIDATE_AFFECTED else TokenPinVaultImpact.KEEP
}

object TokenPinChangeContract {
    private const val MINIMUM_NEW_PIN_LENGTH = 8
    private fun digest(value: String): Boolean = value.length == 64 && value.all { it in '0'..'9' || it in 'a'..'f' }
    private fun account(value: String, family: String? = null, role: String? = null): Boolean {
        val p = value.split(':')
        return p.size == 4 && p[0] == "token-v1" && p[1] in setOf("epass2003", "idprime") &&
            p[2] in setOf("user", "signature") && digest(p[3]) && (family == null || family == p[1]) && (role == null || role == p[2])
    }

    /** Empty issues means consistent evidence for adapter review, never enabled production support. */
    fun assess(target: TokenPinChangeTarget, policy: TokenPinPolicy, retries: TokenPinRetries,
        evidence: TokenPinChangeEvidence, mode: TokenPinLinkMode, scope: TokenPinAffectedScope): List<TokenPinChangeIssue> {
        val issues = mutableListOf<TokenPinChangeIssue>()
        if (target.profile == TokenPinChangeProfile.UNSUPPORTED) issues += TokenPinChangeIssue.UNSUPPORTED_PROFILE
        if (target.role != TokenPinChangeRole.USER) issues += TokenPinChangeIssue.ROLE_NOT_USER
        if (target.transport != TokenPinChangeTransport.LOCAL_READER) issues += TokenPinChangeIssue.TRANSPORT_NOT_LOCAL
        if (target.reader.isBlank() || target.insertion.isBlank() || !digest(target.certificateSHA256) || target.keyBinding.isBlank()) issues += TokenPinChangeIssue.IDENTITY_UNBOUND
        val profilePolicy = policy.isWellFormed && policy.newMaximum >= MINIMUM_NEW_PIN_LENGTH &&
            policy.currentMinimum >= 4 && policy.currentMaximum <= 16 &&
            policy.newMinimum >= 4 && policy.newMaximum <= 16 && (target.profile != TokenPinChangeProfile.MD940 ||
            (policy.currentAlphabet == TokenPinAlphabet.DIGITS && policy.newAlphabet == TokenPinAlphabet.DIGITS && policy.storedLength == 16)) &&
            (target.profile != TokenPinChangeProfile.EPASS400818 || policy.storedLength == 0)
        if (!profilePolicy) issues += TokenPinChangeIssue.INVALID_POLICY
        if (evidence.policyID.isBlank()) issues += TokenPinChangeIssue.POLICY_EVIDENCE_MISSING
        if (evidence.methodID.isBlank()) issues += TokenPinChangeIssue.METHOD_EVIDENCE_MISSING
        if (!evidence.nonConsumingStatus || evidence.statusID.isBlank() || !retries.hasExactRemaining) issues += TokenPinChangeIssue.RETRY_METADATA_UNSAFE
        if (!retries.hasExactRemaining || (retries.value ?: 0) < 2 || retries.low) issues += TokenPinChangeIssue.RETRY_BUDGET_UNSAFE
        if (evidence.maximumPreservation == TokenPinMaximumPreservation.UNKNOWN ||
            (evidence.maximumPreservation == TokenPinMaximumPreservation.AUTHORITATIVE_MAXIMUM && retries.maximum == null) ||
            (target.profile == TokenPinChangeProfile.EPASS400818 && evidence.maximumPreservation != TokenPinMaximumPreservation.AUTHORITATIVE_MAXIMUM)) issues += TokenPinChangeIssue.MAXIMUM_PRESERVATION_UNPROVEN
        val independent = evidence.modeIndependentMethod?.let { it.methodID == evidence.methodID && it.methodID.isNotBlank() &&
            it.evidenceID.isNotBlank() && it.affectsOnlyUser && it.preservesModeAndPolicies } ?: false
        if ((target.profile == TokenPinChangeProfile.MD940 && (mode == TokenPinLinkMode.NOT_APPLICABLE ||
            (mode != TokenPinLinkMode.UNLINKED && !independent))) ||
            (target.profile == TokenPinChangeProfile.EPASS400818 && mode != TokenPinLinkMode.NOT_APPLICABLE)) issues += TokenPinChangeIssue.MODE_SCOPE_UNPROVEN
        val family = if (target.profile == TokenPinChangeProfile.EPASS400818) "epass2003" else "idprime"
        val exact = scope.kind == TokenPinScopeKind.EXACT_DEVICE_ROLE && target.deviceBinding.isNotBlank() &&
            scope.deviceBinding == target.deviceBinding && scope.accountIDs.all { account(it, family, "user") }
        val broader = scope.kind == TokenPinScopeKind.CONSENTED_BROADER && scope.broaderInvalidationConsented && scope.accountIDs.all { account(it) }
        if (scope.evidenceID.isBlank() || !(exact || broader)) issues += TokenPinChangeIssue.AFFECTED_SCOPE_UNPROVEN
        return issues.toList()
    }

    /** No normalization, authentication, logging or retention of values. */
    fun validate(current: String, new: String, confirmation: String, policy: TokenPinPolicy): TokenPinInputIssue? {
        if (!policy.isWellFormed || policy.newMaximum < MINIMUM_NEW_PIN_LENGTH) return TokenPinInputIssue.INVALID_POLICY
        fun accepts(value: String, minimum: Int, maximum: Int, alphabet: TokenPinAlphabet): Boolean {
            val bytes = value.toByteArray(Charsets.UTF_8)
            return bytes.size in minimum..maximum && bytes.all {
                val n = it.toInt() and 255
                if (alphabet == TokenPinAlphabet.DIGITS) n in 48..57 else n in 32..126
            }
        }
        if (!accepts(current, policy.currentMinimum, policy.currentMaximum, policy.currentAlphabet)) return TokenPinInputIssue.CURRENT_FORMAT
        // Intersect the issued policy with the application proposal; never rewrite either bound.
        if (!accepts(new, policy.newMinimum, policy.newMaximum, policy.newAlphabet) ||
            !accepts(new, MINIMUM_NEW_PIN_LENGTH, policy.newMaximum, TokenPinAlphabet.DIGITS)) return TokenPinInputIssue.NEW_FORMAT
        if (new != confirmation) return TokenPinInputIssue.CONFIRMATION_MISMATCH
        return if (current == new) TokenPinInputIssue.SAME_AS_CURRENT else null
    }

    /** A future adapter supplies a stage snapshot; no device or vault operation occurs here. */
    fun classify(stage: TokenPinChangeStage, reply: TokenPinChangeReply, trusted: Boolean = false,
        refusalProvesNoMutation: Boolean = false, remaining: Int? = null,
        postcheckUnavailable: Boolean = false): TokenPinChangeResult {
        val known = remaining?.takeIf { trusted && it in 0..255 }
        fun result(kind: TokenPinChangeResultKind, count: Int? = null) = TokenPinChangeResult(kind, count)
        fun success() = result(if (postcheckUnavailable) TokenPinChangeResultKind.CHANGED_POSTCHECK_UNAVAILABLE else TokenPinChangeResultKind.CHANGED)
        if (stage == TokenPinChangeStage.CHANGE_CONFIRMED) return success()
        if (stage == TokenPinChangeStage.BEFORE_SECRET) return result(if (reply == TokenPinChangeReply.CANCELLED) TokenPinChangeResultKind.CANCELLED_BEFORE_SECRET else TokenPinChangeResultKind.NOT_STARTED)
        if (stage == TokenPinChangeStage.AUTHENTICATION_CONFIRMED) return result(TokenPinChangeResultKind.STOPPED_BEFORE_CHANGE)
        if (stage == TokenPinChangeStage.CHANGE_DISPATCHED && trusted && reply == TokenPinChangeReply.SUCCESS) return success()
        if (trusted && (stage != TokenPinChangeStage.CHANGE_DISPATCHED || refusalProvesNoMutation)) {
            if (reply == TokenPinChangeReply.WRONG_CURRENT) return if (known == 0) result(TokenPinChangeResultKind.BLOCKED, 0) else result(TokenPinChangeResultKind.WRONG_CURRENT, known)
            if (reply == TokenPinChangeReply.BLOCKED) return result(TokenPinChangeResultKind.BLOCKED, 0)
            if (reply == TokenPinChangeReply.POLICY_REFUSED) return result(TokenPinChangeResultKind.POLICY_REFUSED_UNCHANGED)
        }
        if (stage == TokenPinChangeStage.AUTHENTICATION_DISPATCHED && trusted && reply == TokenPinChangeReply.SUCCESS) return result(TokenPinChangeResultKind.STOPPED_BEFORE_CHANGE)
        return result(if (stage == TokenPinChangeStage.CHANGE_DISPATCHED) TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN else TokenPinChangeResultKind.AUTHENTICATION_UNKNOWN)
    }
}
