package md.moldsign.core

import org.junit.Assert.*
import org.junit.Test

/** Shared synthetic contract vectors; never opens a provider or card. */
class TokenPinManagementTest {
    private fun spec() = MiniJson.parse(SpecFiles.read("spec/vectors/token-pin-change.json")) as Map<*, *>
    private inline fun <reified T : Enum<T>> enum(id: String): T = enumValues<T>().first {
        val value = when (it) {
            is TokenPinChangeProfile -> it.id; is TokenPinChangeRole -> it.id; is TokenPinChangeTransport -> it.id
            is TokenPinAlphabet -> it.id; is TokenPinCounterMeaning -> it.id; is TokenPinMaximumPreservation -> it.id
            is TokenPinScopeKind -> it.id; is TokenPinLinkMode -> it.id; is TokenPinChangeStage -> it.id
            is TokenPinChangeReply -> it.id; else -> error("Missing fixture enum")
        }
        value == id
    }
    private inner class Fixture(val base: Map<*, *>, val patch: Map<*, *> = emptyMap<Any, Any>()) {
        fun value(key: String): Any? = if (patch.containsKey(key)) patch[key]
            else key.split('.').fold(base as Any?) { value, part -> (value as? Map<*, *>)?.get(part) }
        fun str(key: String) = value(key) as? String ?: ""
        fun int(key: String) = (value(key) as? Number)?.toInt()
        fun bool(key: String) = value(key) as? Boolean ?: false
        val target get() = TokenPinChangeTarget(enum(str("target.profile")), enum(str("target.role")), enum(str("target.transport")),
            str("target.reader"), str("target.insertion"), str("target.certificateSHA256"), str("target.keyBinding"), str("target.deviceBinding"))
        val policy get() = TokenPinPolicy(int("policy.currentMinimum")!!, int("policy.currentMaximum")!!,
            int("policy.newMinimum")!!, int("policy.newMaximum")!!, enum(str("policy.currentAlphabet")), enum(str("policy.newAlphabet")), int("policy.storedLength")!!)
        val retries get() = TokenPinRetries(enum(str("retries.meaning")), int("retries.value"), int("retries.maximum"), bool("retries.low"))
        val evidence get(): TokenPinChangeEvidence {
            val modeMethod = (value("evidence.modeIndependentMethod") as? Map<*, *>)?.let {
                TokenPinModeIndependentMethod(it["methodID"] as? String ?: "", it["evidenceID"] as? String ?: "",
                    it["affectsOnlyUser"] as? Boolean ?: false, it["preservesModeAndPolicies"] as? Boolean ?: false)
            }
            return TokenPinChangeEvidence(str("evidence.policyID"), str("evidence.methodID"), str("evidence.statusID"),
                bool("evidence.nonConsumingStatus"), enum(str("evidence.maximumPreservation")), modeMethod)
        }
        val scope get() = TokenPinAffectedScope(enum(str("scope.kind")), str("scope.deviceBinding"),
            (value("scope.accountIDs") as? List<*>)?.map { it as String } ?: emptyList(), str("scope.evidenceID"), bool("scope.broaderInvalidationConsented"))
        val issues get() = TokenPinChangeContract.assess(target, policy, retries, evidence, enum(str("mode")), scope).map { it.id }
    }
    private fun fixture(root: Map<*, *>, row: Map<*, *> = emptyMap<Any, Any>()) = Fixture(
        (root["baselines"] as Map<*, *>)[row["base"] as? String ?: "epass"] as Map<*, *>, row["patch"] as? Map<*, *> ?: emptyMap<Any, Any>())

    @Test fun sharedEvidenceAndScopeVectorsNeverEnableProduction() {
        val root = spec()
        val rows = root["assessments"] as List<*>
        assertTrue(rows.size > 40)
        rows.forEach { entry ->
            val row = entry as Map<*, *>
            assertEquals(row["id"] as String, row["expectedIssues"], fixture(root, row).issues)
            assertFalse("Consistent synthetic evidence is not feature enablement", TokenPinChangeCapability().isAvailable)
        }
        assertEquals(false, root["productionAvailable"])
        assertEquals("notImplemented", TokenPinChangeCapability().reason)
        assertEquals(7, fixture(root).retries.maximum)
    }
    @Test fun sharedInputVectorsDoNotNormalizeValues() {
        val root = spec()
        val applicationPolicy = root["applicationNewPINPolicy"] as Map<*, *>
        assertEquals(8, (applicationPolicy["minimum"] as Number).toInt())
        assertEquals("digits", applicationPolicy["alphabet"])
        assertEquals("newUSBHolderPINsOnly", applicationPolicy["scope"])
        (root["inputs"] as List<*>).forEach { entry ->
            val row = entry as Map<*, *>
            val result = TokenPinChangeContract.validate(row["current"] as String, row["new"] as String,
                row["confirmation"] as String, fixture(root, row).policy)
            assertEquals(row["id"] as String, row["expectedIssue"], result?.id)
        }
    }
    @Test fun applicationNewPinRulePreservesIssuerPolicyAndExistingCurrentValues() {
        val f = fixture(spec(), mapOf("patch" to mapOf("policy.newMinimum" to 4, "policy.newMaximum" to 12)))
        val policy = f.policy
        assertTrue(f.issues.isEmpty())
        assertNull(TokenPinChangeContract.validate("Ab12", "24680246", "24680246", policy))
        assertEquals(TokenPinInputIssue.NEW_FORMAT, TokenPinChangeContract.validate("Ab12", "2468024", "2468024", policy))
        assertEquals(TokenPinInputIssue.CURRENT_FORMAT, TokenPinChangeContract.validate("Ab1", "24680246", "24680246", policy))
        assertEquals(4, policy.newMinimum)
        assertEquals(12, policy.newMaximum)
        assertEquals(TokenPinAlphabet.PRINTABLE_ASCII, policy.currentAlphabet)
        assertEquals(7, f.retries.maximum)
        assertFalse(TokenPinChangeCapability().isAvailable)
    }
    @Test fun sharedOutcomeVectorsKeepDispatchUncertaintyAndConfirmedSuccess() {
        (spec()["outcomes"] as List<*>).forEach { entry ->
            val row = entry as Map<*, *>
            val expected = row["expected"] as Map<*, *>
            val result = TokenPinChangeContract.classify(enum(row["stage"] as String), enum(row["reply"] as String),
                row["trusted"] as Boolean, row["refusalProvesNoMutation"] as Boolean,
                (row["remaining"] as? Number)?.toInt(), row["postcheckUnavailable"] as Boolean)
            val label = row["id"] as String
            assertEquals(label, expected["kind"], result.kind.id)
            assertEquals(label, (expected["remaining"] as? Number)?.toInt(), result.remaining)
            assertEquals(label, expected["mayHaveChanged"], result.mayHaveChanged)
            assertEquals(label, expected["vaultImpact"], result.vaultImpact.id)
        }
    }
    @Test fun everyBindingAndEvidenceRevisionMustMatch() {
        val root = spec(); val f = fixture(root)
        val prepared = TokenPinChangePreparation(f.target, f.policy, "fixture-revision-1")
        assertTrue(prepared.matchesFresh(f.target, f.policy, "fixture-revision-1"))
        mapOf("reader" to "other", "insertion" to "other", "certificateSHA256" to "b".repeat(64), "keyBinding" to "other",
            "deviceBinding" to "other", "role" to "signature", "profile" to "unsupported", "transport" to "phone").forEach { (key, value) ->
            val other = fixture(root, mapOf("patch" to mapOf("target.$key" to value)))
            assertFalse(key, prepared.matchesFresh(other.target, f.policy, "fixture-revision-1"))
        }
        assertFalse(prepared.matchesFresh(f.target, f.policy.copy(newMinimum = 9), "fixture-revision-1"))
        assertFalse(prepared.matchesFresh(f.target, f.policy, "fixture-revision-2"))
        assertFalse(TokenPinChangePreparation(f.target, f.policy, " ").matchesFresh(f.target, f.policy, " "))
    }
    @Test fun cancellationAndUntrustedRepliesCannotUndoDispatchOrConfirmation() {
        listOf(TokenPinChangeReply.NONE, TokenPinChangeReply.CANCELLED, TokenPinChangeReply.TRANSPORT_FAILURE,
            TokenPinChangeReply.MALFORMED, TokenPinChangeReply.OTHER_REFUSAL).forEach { reply ->
            listOf(false, true).forEach { trusted ->
                assertEquals(TokenPinChangeResultKind.CHANGE_OUTCOME_UNKNOWN, TokenPinChangeContract.classify(
                    TokenPinChangeStage.CHANGE_DISPATCHED, reply, trusted, refusalProvesNoMutation = true).kind)
                assertEquals(TokenPinChangeResultKind.CHANGED, TokenPinChangeContract.classify(TokenPinChangeStage.CHANGE_CONFIRMED, reply, trusted).kind)
            }
        }
    }
    @Test fun scopeCopiesAccountsAndDefaultEvidenceCannotQualify() {
        val f = fixture(spec()); val accounts = f.scope.accountIDs.toMutableSet()
        val scope = TokenPinAffectedScope(TokenPinScopeKind.EXACT_DEVICE_ROLE, "fixture-device", accounts, "fixture")
        accounts.clear()
        assertEquals(1, scope.accountIDs.size)
        // Either an immutable view or an independent mutable copy is safe.
        runCatching { (scope.accountIDs as? MutableSet<String>)?.clear() }
        assertEquals(1, scope.accountIDs.size)
        val issues = TokenPinChangeContract.assess(f.target, f.policy, TokenPinRetries(), TokenPinChangeEvidence(), TokenPinLinkMode.NOT_APPLICABLE, TokenPinAffectedScope())
        assertTrue(issues.containsAll(listOf(TokenPinChangeIssue.RETRY_METADATA_UNSAFE, TokenPinChangeIssue.MAXIMUM_PRESERVATION_UNPROVEN, TokenPinChangeIssue.AFFECTED_SCOPE_UNPROVEN)))
    }
}
