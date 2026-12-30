package md.moldsign.core

import md.moldsign.core.phonesigner.PhoneSignerDigestPolicy

/**
 * Native SafeNet IDPrime 930/930 Plus/940 signing session. The reader is borrowed until the
 * service powers it down. No fallback application, key, PIN or automatic retry is allowed.
 */
internal class IDPrimeCard private constructor(
    private val transport: ApduTransport,
    issuerDER: ByteArray,
    rootDER: ByteArray?,
) : UsbSigningToken {
    constructor(transport: ApduTransport) : this(transport, ChainCerts.mdQSign, ChainCerts.mdTrustCA)
    internal constructor(transport: ApduTransport, issuerDER: ByteArray) : this(transport, issuerDER, null)

    override val family = TokenFamily.IDPRIME
    private val atr = transport.answerToReset()?.copyOf()
    private val profile = TokenRecognizer.idPrimeProfile(atr) ?: throw UnsupportedTokenException(family)
    private val trust = UsbTokenTrust(issuerDER, rootDER)
    private val identities = discover()
    private var consumed = false

    private fun discover() = trust.eligible(IDPrimeObjects.read(profile, ::readFile)) { it.leaf }

    override val certificates: List<ByteArray> get() = identities.map { it.leaf.encoded }
    val certificate: ByteArray get() = identities.singleOrNull()?.leaf?.encoded
        ?: throw CardError.Protocol("Select a SafeNet certificate")

    private fun selected(der: ByteArray, choices: List<IDPrimeObjects.Identity>) =
        choices.singleOrNull { it.leaf.encoded.contentEquals(der) }
            ?: throw CardError.CardChanged(Sha.sha1(der).toHex(), "")

    override fun summary(der: ByteArray): CertificateSummary {
        val identity = selected(der, identities)
        return CertificateSummary.parse(identity.leaf.encoded).copy(
            isIDPrime = true, usesSignaturePin = identity.binding.key.pin == 0x83
        )
    }

    @Synchronized
    override fun sign(digestInfo: ByteArray, expectedCertificateDER: ByteArray, pin: CharArray,
                      enabled: () -> Boolean): ByteArray {
        if (consumed) throw CardError.Protocol("SafeNet session ended")
        consumed = true
        val info = digestInfo.copyOf()
        val algorithm = PhoneSignerDigestPolicy.algorithm(info)
            ?: throw CardError.Protocol("SafeNet IDPrime requires a SHA-256 or SHA-1 DigestInfo")
        // SHA-1 is the captured md940 MPass contract (2026-12-30): algorithm reference 0x02 with the
        // full DigestInfo as the hash input. Other profiles stay SHA-256-only.
        if (algorithm == XadesDigest.SHA1 && profile != IDPrimeProfile.MD940)
            throw CardError.Protocol("SafeNet IDPrime SHA-1 requires the md940 profile")
        if (!acceptsPIN(pin)) throw CardError.Protocol("Unsupported SafeNet PIN format")
        val der = expectedCertificateDER.copyOf()
        val approved = selected(der, identities)

        // A PIN prompt can outlive the original card. Re-read the public objects on this connection,
        // including the selected PIN role and key reference, immediately before the single VERIFY.
        fun checkSession() {
            if (!enabled()) throw UnsupportedTokenException(family)
            if (!atr.contentEquals(transport.answerToReset())) throw CardError.CardChanged(Sha.sha1(der).toHex(), "")
        }
        checkSession()
        if (!selected(der, discover()).sameBinding(approved)) throw CardError.CardChanged(Sha.sha1(der).toHex(), "")
        transport.requirePowerOffOnClose()
        val key = approved.binding.key
        checkSession()
        verifyPin(key.pin, pin)
        checkSession()
        if (algorithm == XadesDigest.SHA1) {
            exchange("002241B6068001028401".decodeHex() + key.reference.toByte(), 0)
            val echo = exchange("002A90A0259023".decodeHex() + info + bytesOf(35), 35)
            if (!echo.contentEquals(info)) throw CardError.Protocol("SafeNet digest mismatch")
        } else {
            exchange("002241B6068001428401".decodeHex() + key.reference.toByte(), 0)
            val digest = info.copyOfRange(info.size - 32, info.size)
            val echo = exchange("002A90A0229020".decodeHex() + digest + bytesOf(32), 32)
            if (!echo.contentEquals(digest)) throw CardError.Protocol("SafeNet digest mismatch")
        }
        val size = approved.bits / 8
        val signature = exchange("002A9E9A00".decodeHex(), size)
        if (signature.size != size || !PhoneSignerDigestPolicy.verify(signature, info, der))
            throw CardError.Protocol("SafeNet signature did not verify")
        return signature
    }

    private fun verifyPin(reference: Int, pin: CharArray) {
        val size = if (profile == IDPrimeProfile.MD940) 16 else pin.size
        val command = bytesOf(0, 0x20, 0, reference, size) + ByteArray(size)
        val result = try {
            for (i in pin.indices) {
                val digit = pin[i]
                if (digit !in '0'..'9') throw CardError.Protocol("Unsupported SafeNet PIN format")
                command[i + 5] = digit.code.toByte()
            }
            val reply = try { transport.transmit(command) } catch (_: Exception) {
                throw CardError.TokenPinOutcomeUnknown("SafeNet")
            }
            if (reply.size != 2) throw CardError.TokenPinOutcomeUnknown("SafeNet")
            (reply.u8(0) shl 8) or reply.u8(1)
        } finally {
            command.fill(0)
        }
        when (result) {
            0x9000 -> Unit
            0x6983 -> throw CardError.PinBlocked()
            in 0x63C0..0x63CF -> throw CardError.WrongPin(result and 15)
            else -> throw CardError.TokenPinOutcomeUnknown("SafeNet")
        }
    }

    @Synchronized
    override fun close() {
        consumed = true
    }

    /**
     * Non-consuming public user-PIN status: the vendor's GET DATA PIN-info query (capture 2026-12-30).
     * `DF21[0]` is the remaining count in any authentication state; no PIN is sent and no attempt is spent.
     */
    internal fun userPINStatus(): TokenPinRetries {
        exchange("00A4040C0BA000000018800000000662".decodeHex(), 0)
        val data = exchange("00CB00FF05A00383011100".decodeHex(), 256)
        val obj = BerTlv.first(0xA0, data) ?: throw CardError.CardNotResponding()
        if (!BerTlv.first(0x83, obj).contentEquals(bytesOf(0x11))) throw CardError.CardNotResponding()
        val counters = BerTlv.first(0xDF21, obj) ?: throw CardError.CardNotResponding()
        if (counters.isEmpty() || !BerTlv.first(0xDF28, obj).contentEquals(bytesOf(0x10)))
            throw CardError.CardNotResponding()
        return TokenPinRetries(meaning = TokenPinCounterMeaning.REMAINING, value = counters.u8(0))
    }

    /**
     * One authenticated holder change of the md940 physical user PIN, exactly as the vendor and OpenSC
     * send it: `00 24 00 11 20` + current(16)‖new(16), zero-padded. The current value authenticates
     * inside the change; there is no prior VERIFY, no retry-maximum parameter, no second attempt and no
     * role/driver fallback. The evidence gate (spec/token-pin-change.md) must pass before anything is
     * dispatched, unless the owner override opens it for hardware validation.
     */
    @Synchronized
    internal fun changeUserPIN(
        current: String, new: String, confirmation: String, reader: String, insertion: String,
        expectedCertificate: ByteArray, holderConsent: Boolean,
        evidence: TokenPinChangeEvidence = TokenPinChangeEvidenceRegistry.md940User,
        mode: TokenPinLinkMode = TokenPinChangeEvidenceRegistry.md940UserMode,
        enabled: () -> Boolean = { true }, progress: (TokenPinChangeStep) -> Unit = {},
    ): TokenPinChangeOutcome {
        if (consumed) throw CardError.CardChanged(Sha.sha1(expectedCertificate).toHex(), "")
        consumed = true
        try {
            if (profile != IDPrimeProfile.MD940) throw TokenPinChangeStop.UnsupportedProfile
            if (transport !is LocalReaderTransport) throw TokenPinChangeStop.NotLocalReader
            if (reader.isEmpty() || reader != transport.readerName) throw TokenPinChangeStop.CardChanged
            if (!holderConsent) throw TokenPinChangeStop.ConsentRequired
            val der = expectedCertificate.copyOf()
            val approved = identities.singleOrNull { it.leaf.encoded.contentEquals(der) && it.binding.key.pin != 0x83 }
                ?: throw TokenPinChangeStop.CardChanged
            val policy = TokenPinChangeEvidenceRegistry.md940UserPolicy
            TokenPinChangeContract.validate(current, new, confirmation, policy)?.let { throw TokenPinChangeStop.Input(it) }
            fun checkEnabled() {
                if (!enabled()) throw UnsupportedTokenException(family)
                if (!atr.contentEquals(transport.answerToReset())) throw TokenPinChangeStop.CardChanged
            }
            fun freshIdentity() {
                val fresh = discover().singleOrNull { it.leaf.encoded.contentEquals(der) }
                if (fresh == null || !fresh.sameBinding(approved)) throw TokenPinChangeStop.CardChanged
            }
            checkEnabled()
            transport.requirePowerOffOnClose()
            progress(TokenPinChangeStep.CHECKING_CARD)
            freshIdentity()
            progress(TokenPinChangeStep.READING_STATUS)
            val retries = try { userPINStatus() } catch (_: Exception) { throw TokenPinChangeStop.StatusUnknown }
            if (!retries.hasExactRemaining || (retries.value ?: 0) < 2 || retries.low)
                throw TokenPinChangeStop.RetryBudgetUnsafe(retries.value)
            val accounts = identities.filter { it.binding.key.pin != 0x83 }
                .map { "token-v1:idprime:user:" + Sha.sha256(it.leaf.encoded).toHex().lowercase() }.toSet()
            val deviceBinding = "atr:" + atr!!.toHex().lowercase()
            val target = TokenPinChangeTarget(
                profile = TokenPinChangeProfile.MD940, role = TokenPinChangeRole.USER,
                transport = TokenPinChangeTransport.LOCAL_READER, reader = transport.readerName, insertion = insertion,
                certificateSHA256 = Sha.sha256(der).toHex().lowercase(),
                keyBinding = "md940-key-${approved.binding.key.reference}-user", deviceBinding = deviceBinding)
            val scope = TokenPinAffectedScope(
                kind = TokenPinScopeKind.EXACT_DEVICE_ROLE, deviceBinding = deviceBinding, accountIDs = accounts,
                evidenceID = TokenPinChangeEvidenceRegistry.captureReport)
            val issues = TokenPinChangeContract.assess(target, policy, retries, evidence, mode, scope)
            if (issues.isNotEmpty() && !TokenPinChangeAcceptance.ownerValidating)
                throw TokenPinChangeStop.Preparation(issues)
            // Consent may outlive the card: re-read identity and role before sending any secret.
            checkEnabled()
            freshIdentity()
            progress(TokenPinChangeStep.CHANGING)
            val command = ByteArray(37)
            try {
                command[1] = 0x24; command[3] = 0x11; command[4] = 0x20
                current.toByteArray(Charsets.US_ASCII).copyInto(command, 5)
                new.toByteArray(Charsets.US_ASCII).copyInto(command, 21)
                var reply = TokenPinChangeReply.TRANSPORT_FAILURE
                var trusted = false
                var refusalProvesNoMutation = false
                var remainingAfter: Int? = null
                try {
                    val response = transport.transmit(command)
                    if (response.size != 2) {
                        reply = TokenPinChangeReply.MALFORMED
                    } else {
                        val status = (response.u8(0) shl 8) or response.u8(1)
                        when (status) {
                            0x9000 -> { reply = TokenPinChangeReply.SUCCESS; trusted = true }
                            in 0x63C0..0x63CF -> {
                                // ISO semantics: a wrong current value refuses before writing the new one.
                                reply = TokenPinChangeReply.WRONG_CURRENT; trusted = true
                                refusalProvesNoMutation = true; remainingAfter = status and 15
                            }
                            0x6983 -> {
                                reply = TokenPinChangeReply.BLOCKED; trusted = true
                                refusalProvesNoMutation = true; remainingAfter = 0
                            }
                            else -> reply = TokenPinChangeReply.OTHER_REFUSAL
                        }
                    }
                } catch (_: Exception) {
                    // The answer was lost after dispatch: the reply stays a transport failure.
                }
                return finishChange(reply, trusted, refusalProvesNoMutation, remainingAfter, accounts, progress)
            } finally {
                command.fill(0)
            }
        } finally {
            try { close() } finally { transport.close() }
        }
    }

    private fun finishChange(
        reply: TokenPinChangeReply, trusted: Boolean, refusalProvesNoMutation: Boolean,
        remaining: Int?, accounts: Set<String>, progress: (TokenPinChangeStep) -> Unit,
    ): TokenPinChangeOutcome {
        var result = TokenPinChangeContract.classify(
            TokenPinChangeStage.CHANGE_DISPATCHED, reply, trusted, refusalProvesNoMutation, remaining)
        if (result.kind == TokenPinChangeResultKind.CHANGED) {
            // A failed public postcheck qualifies the confirmation; it never reopens the change.
            val postcheck = try { userPINStatus(); true } catch (_: Exception) { false }
            result = TokenPinChangeContract.classify(
                TokenPinChangeStage.CHANGE_CONFIRMED, TokenPinChangeReply.SUCCESS, trusted = true,
                postcheckUnavailable = !postcheck)
        }
        progress(TokenPinChangeStep.DONE)
        return TokenPinChangeOutcome(result,
            if (result.vaultImpact == TokenPinVaultImpact.INVALIDATE_AFFECTED) accounts else emptySet())
    }

    /** Only 61xx may continue a response. VERIFY never goes through this function. */
    private fun exchange(command: ByteArray, limit: Int): ByteArray {
        var next = command
        var output = byteArrayOf()
        repeat(16) {
            val raw = transport.transmit(next)
            if (raw.size > limit - output.size + 2) throw CardError.Protocol("Oversized SafeNet response")
            val response = ApduResponse.parse(raw)
            output += response.data
            if (response.isOk) return output
            if (response.sw1 != 0x61 || output.size >= limit)
                throw CardError.UnexpectedStatus(response.sw, "SafeNet")
            next = bytesOf(0, 0xC0, 0, 0, response.sw2)
        }
        throw CardError.Protocol("Too many SafeNet response fragments")
    }

    private fun readFile(fid: Int, byPath: Boolean, limit: Int): ByteArray {
        if (byPath) exchange("00A4040C0BA000000018800000000662".decodeHex(), 0)
        val select = bytesOf(0, 0xA4, if (byPath) 8 else 0, 0, 2, fid ushr 8, fid, 0)
        val size = fileSize(exchange(select, 512), fid)
        if (size !in 1..limit) throw CardError.Protocol("Invalid SafeNet file size")
        val file = ByteArray(size)
        var offset = 0
        while (offset < size) {
            val count = minOf(0xE0, size - offset)
            val chunk = exchange(bytesOf(0, 0xB0, offset ushr 8, offset, count), count)
            if (chunk.size != count) throw CardError.Protocol("Incomplete SafeNet file")
            chunk.copyInto(file, offset)
            offset += count
        }
        return file
    }

    companion object {
        fun matches(atr: ByteArray?) = TokenRecognizer.idPrimeProfile(atr) != null
        fun acceptsPIN(pin: CharArray) = pin.size in 4..16 && pin.all { it in '0'..'9' }

        /** A bounded ISO 7816 FCI/FCP template. Require a single unambiguous file length. */
        private fun fileSize(fci: ByteArray, fid: Int): Int {
            fun invalid(): Nothing = throw CardError.Protocol("Malformed SafeNet file metadata")
            var cursor = 0
            fun read(): Int = if (cursor < fci.size) fci.u8(cursor++) else invalid()
            fun end(limit: Int): Int {
                val length = when (val first = read()) {
                    in 0..127 -> first
                    0x81 -> read()
                    0x82 -> (read() shl 8) or read()
                    else -> invalid()
                }
                if (cursor + length > limit) invalid()
                return cursor + length
            }
            val template = read()
            if ((template != 0x6F && template != 0x62) || end(fci.size) != fci.size) invalid()
            var size: Int? = null
            var seenId = false
            fun fields(limit: Int, allowFcp: Boolean) {
                while (cursor < limit) {
                    val tag = read()
                    val until = end(limit)
                    when (tag) {
                        0x62 -> if (allowFcp) fields(until, false) else invalid()
                        0x80, 0x81 -> {
                            if (size != null || until - cursor !in 1..2) invalid()
                            size = if (until - cursor == 1) read() else (read() shl 8) or read()
                        }
                        0x83 -> {
                            if (seenId || until - cursor != 2 || ((read() shl 8) or read()) != fid) invalid()
                            seenId = true
                        }
                        else -> cursor = until
                    }
                }
            }
            fields(fci.size, template == 0x6F)
            return size ?: invalid()
        }
    }
}
