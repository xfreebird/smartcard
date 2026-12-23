package md.moldsign.core

import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.Signature

/**
 * A fictional eID for tests outside this module: an RSA key, a self-signed certificate for [holder] and the
 * simulated IAS/ECC card that holds both. Every [transport] is one presentation of the card; the counters
 * below add up over all of them, so a test can prove that a PIN never reached the card.
 */
class TestEidCard(holder: String = "Test Semnatar", subjectSerial: String? = null) {
    private val keys: KeyPair = KeyPairGenerator.getInstance("RSA").run { initialize(2048); generateKeyPair() }

    /** The public certificate, as EF 0001 serves it. */
    val certificate: ByteArray = TestCertificates.selfSigned(keys, holder, subjectSerial)

    val pin: String get() = SimulatedCard.PIN

    /** VERIFY commands that reached the card, right or wrong. */
    var pinAttempts = 0
        private set

    /** Signatures the card made. */
    var signatures = 0
        private set

    /** When set, the card answers VERIFY with this status word instead of checking the PIN. */
    var verifyStatus: Int? = null

    /** One presentation of the card: a fresh secure channel over the same card. */
    fun transport(): ApduTransport {
        val card = SimulatedCard(SpecFiles.cardCrypto, certificate).also {
            it.signingKey = keys.private
            it.verifyOverride = verifyStatus
        }
        return object : ApduTransport {
            override val readerName = card.readerName
            override fun transmit(apdu: ByteArray): ByteArray {
                val before = card.plainLog.size
                return card.transmit(apdu).also {
                    for (entry in card.plainLog.drop(before)) {
                        if (entry == "SM:20") pinAttempts++
                        if (entry == "SM:88") signatures++
                    }
                }
            }
            override fun close() = card.close()
        }
    }

    /** What the card would sign, without the card: for a reader that is faked above the card protocol. */
    fun sign(digestInfo: ByteArray): ByteArray =
        Signature.getInstance("NONEwithRSA").run { initSign(keys.private); update(digestInfo); sign() }
}
