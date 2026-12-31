package md.moldsign.app.phonesigner

import md.moldsign.app.testing.FakeSigningService
import md.moldsign.core.CardError
import md.moldsign.core.CertificateSummary
import md.moldsign.core.Consent
import md.moldsign.core.ConsentRequest
import md.moldsign.core.ConsentResult
import md.moldsign.core.RawSignature
import md.moldsign.core.SigningService
import md.moldsign.core.TestEidCard
import md.moldsign.core.phonesigner.PhoneSigner
import md.moldsign.core.phonesigner.PhoneSignerChannel
import md.moldsign.core.phonesigner.PhoneSignerMessage
import md.moldsign.core.phonesigner.PhoneSignerRecordLink
import md.moldsign.core.phonesigner.PhoneSignerStage
import md.moldsign.core.phonesigner.TestComputer
import java.util.Collections
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** AES-GCM with a key in memory instead of the Android Keystore, which Robolectric does not have. */
internal class TestSeal : PhoneSignerSeal {
    var key: SecretKey? = null
    var failing = false
    var discards = 0

    private fun fresh(): SecretKey = KeyGenerator.getInstance("AES").run { init(256); generateKey() }

    override fun seal(plain: ByteArray, purpose: String): ByteArray {
        check(!failing) { "The Keystore is unavailable" }
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key ?: fresh().also { key = it }) }
        cipher.updateAAD(purpose.toByteArray())
        return cipher.iv + cipher.doFinal(plain)
    }

    override fun open(sealed: ByteArray, purpose: String): ByteArray? {
        check(!failing) { "The Keystore is unavailable" }
        val current = key ?: return null
        if (sealed.size <= 12) return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.DECRYPT_MODE, current, GCMParameterSpec(128, sealed, 0, 12)) }
        cipher.updateAAD(purpose.toByteArray())
        return try { cipher.doFinal(sealed, 12, sealed.size - 12) } catch (_: AEADBadTagException) { null }
    }

    override fun discard() {
        discards++
        key = null
    }
}

/** The radio without Bluetooth: the test connects computers by hand. */
internal class FakeRadio(
    private val availabilityChanged: (PhoneSignerAvailability) -> Unit,
    private val accepted: (PhoneSignerRecordLink) -> Unit,
) : PhoneSignerRadio {
    var state = PhoneSignerAvailability.Ready
    var started = false
    @Volatile var restarts = 0
    private val links = mutableListOf<PhoneSignerRecordLink>()

    override fun start() {
        started = state == PhoneSignerAvailability.Ready
        availabilityChanged(state)
    }

    override fun stop() {
        started = false
        closeAll()
    }

    override fun restart() {
        restarts++
        closeAll()
    }

    private fun closeAll() = synchronized(links) { links.toList().also { links.clear() } }.forEach { it.close() }

    /** A computer subscribes and writes for the first time. Returns the computer's end of the link. */
    fun connect(): PhoneSignerRecordLink {
        check(started) { "The phone does not advertise" }
        lateinit var phone: PhoneSignerRecordLink
        lateinit var computer: PhoneSignerRecordLink
        phone = PhoneSignerRecordLink(write = { computer.received(it) }, closing = { computer.close() })
        computer = PhoneSignerRecordLink(write = { phone.received(it) }, closing = { phone.close() })
        synchronized(links) { links += phone }
        accepted(phone)
        return computer
    }

    /** Connects as the paired [computer] and says hello. Returns its session and what the phone said of itself. */
    suspend fun session(computer: TestComputer, phoneKey: ByteArray): Pair<ComputerSide, PhoneSignerMessage.Identity> {
        val link = connect()
        val handshake = computer.handshake(phoneKey)
        link.send(handshake.offer)
        val side = ComputerSide(link, handshake.finish(link.receive()))
        side.send(PhoneSignerMessage.Hello(computer.name, PhoneSigner.PROTOCOL_VERSION))
        return side to side.next() as PhoneSignerMessage.Identity
    }
}

/** The computer's end of an open session. */
internal class ComputerSide(val link: PhoneSignerRecordLink, private val channel: PhoneSignerChannel) {
    suspend fun send(message: PhoneSignerMessage) = link.send(channel.seal(message))

    suspend fun next(): PhoneSignerMessage = channel.open(link.receive())

    /** The answer to a request, past the stages the phone reports on the way. */
    suspend fun answer(stages: MutableList<PhoneSignerStage>? = null): PhoneSignerMessage {
        while (true) {
            val message = next()
            if (message is PhoneSignerMessage.Progress) stages?.add(message.stage) else return message
        }
    }
}

/**
 * A card in a USB reader, above the card protocol: the consent is asked for the card that is in the reader now,
 * and the card's own key signs.
 */
internal class TestCardReader(private val card: TestEidCard) : SigningService by FakeSigningService(CertificateSummary.parse(card.certificate)) {
    @Volatile var inserted: ByteArray = card.certificate
    @Volatile var credential: (CertificateSummary) -> CertificateSummary = { it }
    @Volatile var failure: Throwable? = null
    val pins: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val calls: MutableList<String> = Collections.synchronizedList(mutableListOf())
    val mpassLogins: MutableList<Boolean> = Collections.synchronizedList(mutableListOf())

    override fun signDigestInfo(digestInfo: ByteArray, documentName: String, consent: Consent, requester: String?, reader: String?,
                                expectedCertificateSha1: String?, mpassLogin: Boolean): RawSignature {
        mpassLogins += mpassLogin
        calls += "$documentName|$requester|$reader|$expectedCertificateSha1"
        failure?.let { throw it }
        val answer = consent.obtain(ConsentRequest(requester, listOf(documentName), "PKCS#1", credential(CertificateSummary.parse(inserted))))
        val pin = (answer as? ConsentResult.Pin)?.pin ?: throw CardError.Cancelled()
        val typed = String(pin).also { pin.fill('\u0000') }
        pins += typed
        if (typed != card.pin) throw CardError.WrongPin(2)
        return RawSignature(card.sign(digestInfo), inserted)
    }
}
