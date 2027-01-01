package md.moldsign.core

import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy
import java.security.GeneralSecurityException

/**
 * TOK-08. One login for a selected STISC certificate on a borrowed USB transport. The service owns
 * the transport and the reader lock. Closing the card erases channel state and never reconnects.
 */
internal class EPass2003Card private constructor(
    private val transport: ApduTransport,
    issuerDER: ByteArray,
    rootDER: ByteArray?,
) : UsbSigningToken {
    constructor(transport: ApduTransport) : this(transport, ChainCerts.mdQSign, ChainCerts.mdTrustCA)

    /** A synthetic token has a locally issued certificate. No issuer is selected by the token. */
    internal constructor(transport: ApduTransport, issuerDER: ByteArray) : this(transport, issuerDER, null)

    private val channel = EPass2003Channel(transport)
    private val identities: List<EPass2003Objects>
    private var consumed = false

    override val family = TokenFamily.EPASS2003
    override fun summary(der: ByteArray) = CertificateSummary.parse(der.copyOf()).copy(isEPass2003 = true)
    override val certificates: List<ByteArray> get() = identities.map { it.certificate.copyOf() }
    val certificate: ByteArray get() = identities.singleOrNull()?.certificate?.copyOf()
        ?: throw CardError.Protocol("Select an ePass2003 certificate")

    init {
        try {
            val df = channel.send(0xA4, 0, 0, "2003".decodeHex(), le = 0)
            if (!df.contentEquals("6F2882023800830220038410454E544552534146452D4553504B00008502007F86089090FF96FFFFFFFF".decodeHex())) {
                throw CardError.Protocol("Unsupported ePass2003 application")
            }
            val candidates = EPass2003Objects.load(readFile(0x6F01, 1500), ::readFile)
            identities = UsbTokenTrust(issuerDER, rootDER).eligible(candidates) { it.leaf }
        } catch (error: Exception) {
            channel.close()
            throw error
        }
    }

    private fun readFile(fid: Int, size: Int): ByteArray {
        if (size !in 1..4096) throw CardError.CardNotResponding()
        val id = bytesOf(fid ushr 8, fid)
        val fci = channel.send(0xA4, 0, 0, id, le = 0)
        val expected = "6F168002".decodeHex() + bytesOf(size ushr 8, size) + "820201008302".decodeHex() +
            id + "86089096FF96FFFFFFFF".decodeHex()
        if (!fci.contentEquals(expected)) throw CardError.Protocol("Unexpected ePass2003 file metadata")
        val output = ByteArray(size)
        var offset = 0
        while (offset < size) {
            val count = minOf(0x738, size - offset)
            val chunk = channel.send(0xB0, offset ushr 8, offset and 0xFF, le = count)
            if (chunk.size != count) throw CardError.CardNotResponding()
            chunk.copyInto(output, offset)
            offset += count
        }
        return output
    }

    /**
     * Public CardFS DF 2003 / EF 9F00 metadata for an internal preparation review.
     * The first byte is the configured ceiling on this exact layout; neither byte proves remaining attempts.
     * This consumes and disconnects the session without a holder-PIN challenge, authentication or write.
     */
    @Synchronized
    internal fun readUserPINLimit(reader: String, certificate: ByteArray, enabled: () -> Boolean = { true }): TokenPinRetries {
        if (consumed) throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "")
        consumed = true
        fun checkEnabled() {
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
            if (!enabled()) throw UnsupportedTokenException(family)
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
        }
        try {
            checkEnabled()
            val selected = identities.singleOrNull { it.certificate.contentEquals(certificate) }
            if (transport !is LocalReaderTransport || reader.isEmpty() || reader != transport.readerName ||
                !matches(transport.answerToReset()) || selected == null)
                throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "")
            try { selected.leaf.checkValidity() }
            catch (_: GeneralSecurityException) { throw CardError.CardChanged(Sha.sha1(certificate).toHex(), "") }
            val file = readFile(0x9F00, 2)
            checkEnabled()
            val maximum = file[0].toInt() and 255
            if (maximum !in 1..15) throw CardError.Protocol("Unsupported ePass2003 PIN limit")
            return TokenPinRetries(maximum = maximum)
        } finally {
            try { close() } finally { transport.close() }
        }
    }

    /** Bind the live certificate and validate the complete DigestInfo before requesting a PIN challenge. */
    @Synchronized
    override fun sign(digestInfo: ByteArray, expectedCertificateDER: ByteArray, pin: CharArray,
                      enabled: () -> Boolean): ByteArray {
        if (consumed) throw CardError.Protocol("ePass2003 session ended")
        consumed = true
        var stage = "prepare"
        try {
            val selected = identities.singleOrNull { it.certificate.contentEquals(expectedCertificateDER) }
                ?: throw CardError.CardChanged(Sha.sha1(expectedCertificateDER).toHex(), "")
            // Consent may have taken long enough for the selected credential to expire.
            try {
                selected.leaf.checkValidity()
            } catch (_: GeneralSecurityException) {
                throw CardError.Protocol("Invalid or expired ePass2003 certificate")
            }
            val info = digestInfo.copyOf()
            val block = signatureBlock(info)
            if (!acceptsPIN(pin)) throw CardError.Protocol("Unsupported ePass2003 PIN format")
            transport.requirePowerOffOnClose()
            stage = "challenge"
            val challenge = channel.send(0x84, 0, 0, le = 8)
            if (!enabled()) throw UnsupportedTokenException(family)
            stage = "pin"
            authenticate(EPass2003Crypto.answer(challenge, pin))

            stage = "key"
            val handle = selected.privateHandle
            val mse = "8001848102".decodeHex() + bytesOf(handle ushr 8, handle)
            if (channel.send(0x22, 0x41, 0xB8, mse).isNotEmpty()) throw CardError.CardNotResponding()
            stage = "signature"
            val signature = channel.send(0x2A, 0x80, 0x86, block, le = 0)
            stage = "check"
            if (signature.size != 256 || !PhoneSignerDigestPolicy.verify(signature, info, selected.certificate)) {
                throw CardError.Protocol("ePass2003 signature did not verify")
            }
            return signature
        } catch (error: Exception) {
            DiagnosticLog.shared.record("token.sign.failed", "stage" to DiagnosticValue.code(stage),
                "error" to DiagnosticValue.code(DiagnosticLog.codeFor(error)))
            throw error
        } finally {
            close()
        }
    }

    /** Not a refusal the driver knows (63Cx, 6300, 6983); the log keeps which answer it was. */
    private fun pinOutcomeUnknown(error: Exception): Nothing {
        DiagnosticLog.shared.record("token.pin.unknown", error)
        throw CardError.TokenPinOutcomeUnknown()
    }

    private fun authenticate(answer: ByteArray) {
        val reply = try {
            channel.send(0x82, 1, 0x81, answer)
        } catch (error: CardError.UnexpectedStatus) {
            when (error.sw) {
                0x6983 -> throw CardError.PinBlocked()
                in 0x63C0..0x63CF -> throw CardError.WrongPin(error.sw and 15)
                0x6300 -> throw CardError.WrongPin(null)
                else -> pinOutcomeUnknown(error)
            }
        } catch (error: Exception) {
            pinOutcomeUnknown(error)
        } finally {
            answer.fill(0)
        }
        if (reply.isNotEmpty()) throw CardError.TokenPinOutcomeUnknown()
    }

    /**
     * One authenticated holder change, exactly as the Windows vendor capture and OpenSC 0.27.1 send it:
     * challenge–response EXTERNAL AUTHENTICATE of the current PIN at reference 0x81, then the proprietary
     * `80 E5 04 01` write of `[(max<<4)|max] || SHA1(new)||uint32be(len)` with the maximum read from
     * EF 9F00. A wrong current PIN refuses at authentication, before any change dispatch. There is no
     * second attempt, no fallback and no probing with candidate values. The evidence gate must pass
     * before anything is dispatched, unless the owner override opens it for hardware validation.
     * COS 40 30 18 gets the same commands inside its TDEA channel. That follows OpenSC, which has one
     * path for both ciphers; no vendor change was captured on that model.
     */
    @Synchronized
    internal fun changeUserPIN(
        current: String, new: String, confirmation: String, reader: String, insertion: String,
        expectedCertificate: ByteArray, holderConsent: Boolean,
        proposedEvidence: TokenPinChangeEvidence? = null,
        enabled: () -> Boolean = { true }, progress: (TokenPinChangeStep) -> Unit = {},
    ): TokenPinChangeOutcome {
        if (consumed) throw CardError.CardChanged(Sha.sha1(expectedCertificate).toHex(), "")
        consumed = true
        fun checkEnabled() {
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
            if (!enabled()) throw UnsupportedTokenException(family)
            if (Thread.currentThread().isInterrupted) throw CardError.Cancelled()
        }
        try {
            val atr = transport.answerToReset()
            if (atr == null || !matches(atr)) throw TokenPinChangeStop.UnsupportedProfile
            val aes = ATR.contentEquals(atr)
            val evidence = proposedEvidence ?: if (aes) TokenPinChangeEvidenceRegistry.ePass2003User
                else TokenPinChangeEvidenceRegistry.ePass2003TdeaUser
            if (transport !is LocalReaderTransport) throw TokenPinChangeStop.NotLocalReader
            if (reader.isEmpty() || reader != transport.readerName) throw TokenPinChangeStop.CardChanged
            if (!holderConsent) throw TokenPinChangeStop.ConsentRequired
            val selected = identities.singleOrNull { it.certificate.contentEquals(expectedCertificate) }
                ?: throw TokenPinChangeStop.CardChanged
            val policy = TokenPinChangeEvidenceRegistry.ePass2003UserPolicy
            TokenPinChangeContract.validate(current, new, confirmation, policy)?.let { throw TokenPinChangeStop.Input(it) }
            checkEnabled()
            transport.requirePowerOffOnClose()
            progress(TokenPinChangeStep.CHECKING_CARD)
            // Authoritative maximum from the card; byte 1 stays uninterpreted.
            val limitFile = readFile(0x9F00, 2)
            val maximum = limitFile.u8(0)
            if (maximum !in 1..15) throw TokenPinChangeStop.StatusUnknown
            checkEnabled()
            if (refreshIdentities().none { it.certificate.contentEquals(expectedCertificate) })
                throw TokenPinChangeStop.CardChanged
            progress(TokenPinChangeStep.READING_STATUS)
            var retries = TokenPinRetries(maximum = maximum)
            if ((evidence.nonConsumingStatus || TokenPinChangeAcceptance.ownerValidating) && evidence.statusID.isNotEmpty())
                retries = userPINRetries(maximum)
            if (retries.hasExactRemaining && ((retries.value ?: 0) < 2 || retries.low))
                throw TokenPinChangeStop.RetryBudgetUnsafe(retries.value)
            val accounts = identities.map { "token-v1:epass2003:user:" + Sha.sha256(it.certificate).toHex().lowercase() }.toSet()
            val deviceBinding = "atr:" + atr.toHex().lowercase()
            val target = TokenPinChangeTarget(
                profile = if (aes) TokenPinChangeProfile.EPASS400818 else TokenPinChangeProfile.EPASS403018, role = TokenPinChangeRole.USER,
                transport = TokenPinChangeTransport.LOCAL_READER, reader = transport.readerName, insertion = insertion,
                certificateSHA256 = Sha.sha256(expectedCertificate).toHex().lowercase(),
                keyBinding = "epass2003-key-${selected.privateHandle}-user", deviceBinding = deviceBinding)
            val scope = TokenPinAffectedScope(
                kind = TokenPinScopeKind.EXACT_DEVICE_ROLE, deviceBinding = deviceBinding, accountIDs = accounts,
                evidenceID = if (aes) TokenPinChangeEvidenceRegistry.ePassCaptureReport
                    else TokenPinChangeEvidenceRegistry.ePassTdeaReview)
            val issues = TokenPinChangeContract.assess(target, policy, retries, evidence, TokenPinLinkMode.NOT_APPLICABLE, scope)
            if (issues.isNotEmpty() && !TokenPinChangeAcceptance.ownerValidating)
                throw TokenPinChangeStop.Preparation(issues)
            // Consent may outlive the card: re-read identity before sending any secret.
            checkEnabled()
            if (!atr.contentEquals(transport.answerToReset()) ||
                refreshIdentities().none { it.certificate.contentEquals(expectedCertificate) })
                throw TokenPinChangeStop.CardChanged
            progress(TokenPinChangeStep.CHANGING)
            var authReply = TokenPinChangeReply.TRANSPORT_FAILURE
            var authTrusted = false
            var authRemaining: Int? = null
            try {
                val challenge = channel.send(0x84, 0, 0, le = 8)
                val answer = EPass2003Crypto.answer(challenge, current.toCharArray())
                channel.send(0x82, 1, 0x81, answer)
                authReply = TokenPinChangeReply.SUCCESS; authTrusted = true
            } catch (error: CardError.UnexpectedStatus) {
                when {
                    error.sw and 0xFFF0 == 0x63C0 -> {
                        authReply = TokenPinChangeReply.WRONG_CURRENT; authTrusted = true; authRemaining = error.sw and 15
                    }
                    error.sw == 0x6300 -> { authReply = TokenPinChangeReply.WRONG_CURRENT; authTrusted = true }
                    error.sw == 0x6983 -> { authReply = TokenPinChangeReply.BLOCKED; authTrusted = true; authRemaining = 0 }
                }
            } catch (_: Exception) {
                // The answer was lost: the outcome stays a transport failure.
            }
            if (authReply != TokenPinChangeReply.SUCCESS) {
                val result = TokenPinChangeContract.classify(
                    TokenPinChangeStage.AUTHENTICATION_DISPATCHED, authReply, authTrusted, remaining = authRemaining)
                progress(TokenPinChangeStep.DONE)
                return TokenPinChangeOutcome(result,
                    if (result.vaultImpact == TokenPinVaultImpact.INVALIDATE_AFFECTED) accounts else emptySet())
            }
            val payload = bytesOf((maximum shl 4) or maximum) + EPass2003Crypto.pinHash(new.toCharArray())
            var changeReply = TokenPinChangeReply.TRANSPORT_FAILURE
            try {
                channel.send(0xE5, 0x04, 0x01, payload, cla = 0x8C)
                changeReply = TokenPinChangeReply.SUCCESS
            } catch (_: Exception) {
                // Lost or refused after dispatch: never retried, reported as unknown.
            } finally {
                payload.fill(0)
            }
            var result = TokenPinChangeContract.classify(
                TokenPinChangeStage.CHANGE_DISPATCHED, changeReply, trusted = changeReply == TokenPinChangeReply.SUCCESS)
            if (result.kind == TokenPinChangeResultKind.CHANGED) {
                // A failed public postcheck qualifies the confirmation; it never reopens the change.
                val postcheck = try { readFile(0x9F00, 2); true } catch (_: Exception) { false }
                result = TokenPinChangeContract.classify(
                    TokenPinChangeStage.CHANGE_CONFIRMED, TokenPinChangeReply.SUCCESS, trusted = true,
                    postcheckUnavailable = !postcheck)
            }
            progress(TokenPinChangeStep.DONE)
            return TokenPinChangeOutcome(result,
                if (result.vaultImpact == TokenPinVaultImpact.INVALIDATE_AFFECTED) accounts else emptySet())
        } finally {
            try { close() } finally { transport.close() }
        }
    }

    /**
     * OpenSC's remaining probe: a no-data EXTERNAL AUTHENTICATE after a fresh challenge. Run only when
     * reviewed evidence marks it non-consuming for this issuance, or the owner override opens it.
     */
    private fun userPINRetries(maximum: Int): TokenPinRetries {
        channel.send(0x84, 0, 0, le = 8)
        return try {
            channel.send(0x82, 1, 0x81)
            TokenPinRetries(meaning = TokenPinCounterMeaning.UNKNOWN, value = null, maximum = maximum)
        } catch (error: CardError.UnexpectedStatus) {
            when {
                error.sw and 0xFFF0 == 0x63C0 ->
                    TokenPinRetries(meaning = TokenPinCounterMeaning.REMAINING, value = error.sw and 15, maximum = maximum)
                error.sw == 0x6983 ->
                    TokenPinRetries(meaning = TokenPinCounterMeaning.REMAINING, value = 0, maximum = maximum)
                else -> throw TokenPinChangeStop.StatusUnknown
            }
        } catch (_: Exception) {
            throw TokenPinChangeStop.StatusUnknown
        }
    }

    private fun refreshIdentities(): List<EPass2003Objects> =
        EPass2003Objects.load(readFile(0x6F01, 1500), ::readFile)

    @Synchronized
    override fun close() {
        consumed = true
        channel.close()
    }

    companion object {
        internal val ATR = "3B9F958131FE9F006646530540081871DF000000000053".decodeHex()
        internal val TDEA_ATR = "3B9F958131FE9F006646530540301871DF00000000006B".decodeHex()
        fun matches(atr: ByteArray?): Boolean = ATR.contentEquals(atr) || TDEA_ATR.contentEquals(atr)
        fun acceptsPIN(pin: CharArray): Boolean = pin.size in 4..16 && pin.all { it.code in 0x20..0x7E }

        /** Only permit complete SHA-256 and legacy portal SHA-1 DigestInfo values. */
        fun signatureBlock(info: ByteArray): ByteArray {
            if (PhoneSignerDigestPolicy.algorithm(info) == null) throw CardError.Protocol("Unsupported ePass2003 DigestInfo")
            return bytesOf(0, 1) + ByteArray(253 - info.size) { 0xFF.toByte() } + bytesOf(0) + info
        }
    }
}
