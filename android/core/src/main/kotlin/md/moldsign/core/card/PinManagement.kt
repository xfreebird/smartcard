package md.moldsign.core

/**
 * The card's three PIN objects that hold the holder's PIN (port of Swift `PINManagement.swift`).
 *
 * The vendor's driver keeps them equal: its "change PIN" rewrites all three, in [CHANGE_ORDER]
 * (re/lua_extracted: `token-cosmox-ida` `change_pin`). eSemnBun verifies only [MAIN] before signing.
 */
enum class CardPinReference(val id: Int) {
    /** "PIN QSCD" (0A), local to the eSIGN application. */
    SIGNATURE(0x0A),

    /** "PIN ENC" (0B), local to the Generic application. */
    ENCRYPTION(0x0B),

    /** "PIN" (03) under the master file. */
    MAIN(0x03);

    /** "signature", "encryption" or "main", as the other ports print it. */
    val label: String get() = name.lowercase()

    companion object {
        /** The vendor's order. The main PIN goes last, so signing keeps working with the current PIN until the end. */
        val CHANGE_ORDER = listOf(SIGNATURE, ENCRYPTION, MAIN)
    }
}

/** Tries left on the main PIN and on the unblocking code, read without spending one. */
data class CardPinStatus(
    val triesLeft: Int,
    val maxTries: Int,
    /** null when the card does not disclose the unblocking code's counter. */
    val pukTriesLeft: Int? = null,
    val pukMaxTries: Int? = null,
) {
    val isBlocked: Boolean get() = triesLeft == 0
}

/**
 * What a PIN may look like for a change. The card stores each PIN as eight bytes; the vendor's dialog asks
 * for eight digits, and its driver pads a shorter PIN with FF for the main PIN but not for the other two.
 * With eight characters on both sides the padded and the unpadded form are the same bytes, so that is the
 * only case offered.
 */
object CardPinRules {
    const val LENGTH = 8

    fun isValidNew(pin: CharArray): Boolean = pin.size == LENGTH && pin.all { it in '0'..'9' }

    /** The current PIN can be anything the card was given, as long as it fills the eight bytes. */
    fun isChangeableCurrent(pin: CharArray): Boolean = pin.size == LENGTH && pin.all { it.code in 0x20..0x7E }

    fun validateChange(current: CharArray, new: CharArray) {
        if (!isValidNew(new)) throw PinChangeError.NewPinFormat()
        if (!isChangeableCurrent(current)) throw PinChangeError.CurrentPinLength()
        if (current.contentEquals(new)) throw PinChangeError.NewPinSameAsCurrent()
    }
}

sealed class PinChangeStep {
    object CheckingCard : PinChangeStep()
    object CheckingCurrentPin : PinChangeStep()
    data class Changing(val reference: CardPinReference) : PinChangeStep()
    object Done : PinChangeStep()
}

/**
 * Why a PIN change stopped. [changed] lists the PIN objects that already hold the new PIN: the three changes
 * are separate commands, so a stop in the middle leaves them out of step until the change is run again with
 * the same two PINs.
 */
sealed class PinChangeError(message: String, val changed: List<CardPinReference> = emptyList()) : Exception(message) {
    /** The new PIN is not eight digits. Nothing was sent. */
    class NewPinFormat : PinChangeError("The new PIN must be 8 digits")

    /** The current PIN is not eight characters. Nothing was sent. */
    class CurrentPinLength : PinChangeError("Only an 8-character PIN can be changed here")

    /** Nothing was sent. */
    class NewPinSameAsCurrent : PinChangeError("The new PIN is the same as the current one")

    /** The card refused the current PIN. Nothing was changed; one try was spent on the main PIN. */
    class WrongPin(val remaining: Int) : PinChangeError("Wrong PIN, $remaining attempts remaining; nothing was changed")

    class Blocked(val at: CardPinReference, changed: List<CardPinReference>) : PinChangeError("PIN blocked (${at.label})", changed)

    /** This PIN object accepts neither the current nor (when it was safe to ask) the new PIN. */
    class DifferentPin(val at: CardPinReference, val remaining: Int, changed: List<CardPinReference>) :
        PinChangeError("The card's ${at.label} PIN is not the current PIN ($remaining attempts remaining)", changed)

    /**
     * The change command for this PIN went out and no trustworthy answer came back: it holds either the
     * current or the new PIN. Never retried automatically.
     */
    class OutcomeUnknown(val at: CardPinReference, changed: List<CardPinReference>, cause: Throwable? = null) :
        PinChangeError("The card stopped answering while its ${at.label} PIN was being changed", changed) {
        init { cause?.let(::initCause) }
    }

    /** The card answered the change, or the check after it, with another status. */
    class Refused(val at: CardPinReference, val status: Int, changed: List<CardPinReference>) :
        PinChangeError("The card refused the change of its ${at.label} PIN: %04X".format(status), changed)

    /** The card stopped answering before the change for this PIN was sent. */
    class Stopped(val before: CardPinReference, changed: List<CardPinReference>, cause: Throwable? = null) :
        PinChangeError("The card stopped answering before its ${before.label} PIN was changed", changed) {
        init { cause?.let(::initCause) }
    }

    /** True when the PIN that signing uses may no longer be the one the holder typed as current. */
    val mainPinMayHaveChanged: Boolean
        get() = CardPinReference.MAIN in changed || (this is OutcomeUnknown && at == CardPinReference.MAIN)
}

/**
 * What to tell the holder after a PIN change stopped, in order. Every app maps these to its own words, so the
 * same stop reads the same on every platform.
 */
sealed class PinChangeMessage {
    object NewPinFormat : PinChangeMessage()
    object CurrentPinLength : PinChangeMessage()
    object NewPinSameAsCurrent : PinChangeMessage()
    /** Nothing was changed. */
    data class WrongPin(val remaining: Int) : PinChangeMessage()
    /** The PIN is blocked and nothing was changed. */
    object Blocked : PinChangeMessage()
    /** One of the card's PIN objects is blocked; the change stopped there. */
    object AnotherPinBlocked : PinChangeMessage()
    /** The card's PIN objects do not hold the same PIN. */
    data class DifferentPin(val remaining: Int) : PinChangeMessage()
    data class Refused(val status: Int) : PinChangeMessage()
    /** The card stopped answering. */
    object Interrupted : PinChangeMessage()
    /** The same change, with the same two PINs, finishes it. */
    object RunAgain : PinChangeMessage()
    object SigningUsesCurrentPin : PinChangeMessage()
    object SigningMayUseNewPin : PinChangeMessage()
}

/** What happens to a PIN the app saved for this card. */
enum class SavedPinAction {
    KEEP,
    /** The PIN for signing is the new one. */
    REPLACE,
    /** It is no longer known which PIN signs: a saved one could spend a try. */
    DELETE,
}

val PinChangeError.messages: List<PinChangeMessage>
    get() {
        val signing = if (mainPinMayHaveChanged) PinChangeMessage.SigningMayUseNewPin else PinChangeMessage.SigningUsesCurrentPin
        return when (this) {
            is PinChangeError.NewPinFormat -> listOf(PinChangeMessage.NewPinFormat)
            is PinChangeError.CurrentPinLength -> listOf(PinChangeMessage.CurrentPinLength)
            is PinChangeError.NewPinSameAsCurrent -> listOf(PinChangeMessage.NewPinSameAsCurrent)
            is PinChangeError.WrongPin -> listOf(PinChangeMessage.WrongPin(remaining))
            is PinChangeError.Blocked ->
                if (at == CardPinReference.MAIN && changed.isEmpty()) listOf(PinChangeMessage.Blocked)
                else listOf(PinChangeMessage.AnotherPinBlocked, signing)
            is PinChangeError.DifferentPin -> listOf(PinChangeMessage.DifferentPin(remaining), signing)
            is PinChangeError.Refused -> listOf(PinChangeMessage.Refused(status), PinChangeMessage.RunAgain, signing)
            is PinChangeError.OutcomeUnknown, is PinChangeError.Stopped ->
                listOf(PinChangeMessage.Interrupted, PinChangeMessage.RunAgain, signing)
        }
    }

val PinChangeError.savedPinAction: SavedPinAction
    get() = when {
        CardPinReference.MAIN in changed -> SavedPinAction.REPLACE
        mainPinMayHaveChanged -> SavedPinAction.DELETE
        else -> SavedPinAction.KEEP
    }

/** BER-TLV lookup for the card's object descriptions, whose tags run to three bytes (BF 81 03). */
object BerTlv {
    /** Content of the first element with [tag] among the elements of [data]; null when absent or malformed. */
    fun first(tag: Int, data: ByteArray): ByteArray? {
        var position = 0
        while (position < data.size) {
            var current = data.u8(position++)
            if (current and 0x1F == 0x1F) {
                var more = true
                while (more) {
                    if (position >= data.size || current > 0xFFFF) return null
                    more = data.u8(position) and 0x80 != 0
                    current = (current shl 8) or data.u8(position++)
                }
            }
            if (position >= data.size) return null
            var length = data.u8(position++)
            if (length == 0x81 || length == 0x82) {
                val count = length - 0x80
                if (position + count > data.size) return null
                length = 0
                repeat(count) { length = (length shl 8) or data.u8(position++) }
            } else if (length >= 0x80) {
                return null
            }
            if (position + length > data.size) return null
            if (current == tag) return data.copyOfRange(position, position + length)
            position += length
        }
        return null
    }
}

/** 70 { BF 81 reference { A0 { 80 stored length, 9A maximum tries, 9B tries left, … } } }. */
object PinControlParameters {
    /** (tries left, maximum tries); anything else than a well-formed description reads as null, never as a number. */
    fun counters(data: ByteArray, reference: Int): Pair<Int, Int>? {
        val template = BerTlv.first(0x70, data) ?: return null
        val description = BerTlv.first(0xBF8100 or reference, template) ?: return null
        val parameters = BerTlv.first(0xA0, description) ?: return null
        val maximum = BerTlv.first(0x9A, parameters)?.takeIf { it.size == 1 } ?: return null
        val left = BerTlv.first(0x9B, parameters)?.takeIf { it.size == 1 } ?: return null
        return left.u8(0) to maximum.u8(0)
    }
}

val SIGNATURE_ADF: ByteArray get() = "E828BD080FA000000167455349474E".decodeHex()

fun CosmoXCard.selectSignatureADF() {
    val response = smTransmit(bytesOf(0x00, 0xA4, 0x04, 0x04, SIGNATURE_ADF.size) + SIGNATURE_ADF + bytesOf(0x00))
    if (response.sw != 0x9000) throw CardError.fromStatusWord(response.sw, "SELECT eSIGN ADF")
}

/**
 * Tries left on the main PIN and the unblocking code. No PIN is sent and no try is spent: this is the vendor
 * driver's GET DATA for the objects' control parameters (`get_DOCP`).
 */
fun CosmoXCard.readPinStatus(): CardPinStatus {
    if (!isLocalReader) throw CardError.NoReader()
    selectMF()
    val pin = pinCounters(CardPinReference.MAIN.id) ?: throw CardError.Protocol("The card did not describe its PIN")
    val puk = pinCounters(0x04)
    return CardPinStatus(pin.first, pin.second, puk?.first, puk?.second)
}

private fun CosmoXCard.pinCounters(reference: Int): Pair<Int, Int>? {
    val response = smTransmit("00CB3FFF0A4D087006BF81".decodeHex() + bytesOf(reference, 0x02, 0xA0, 0x80, 0x00))
    if (response.sw != 0x9000) return null
    return PinControlParameters.counters(response.data, reference)
}

/**
 * Changes the holder's PIN on all three PIN objects, as the vendor's software does.
 *
 * Requires `authenticate()`. Order: read the certificate and compare it (another card never receives a PIN),
 * read the counters, check the current PIN with the command signing uses, then for the signature, encryption
 * and main PIN: select its application, CHANGE REFERENCE DATA, VERIFY with the new PIN. Stops at the first
 * thing that is not a plain success and never repeats a command. Running it again with the same two PINs
 * finishes a change that stopped half-way.
 *
 * @return the counters after the change, null when the card could not be read once more.
 */
fun CosmoXCard.changePin(
    current: CharArray,
    new: CharArray,
    expectedCertificateSha1: String?,
    expectedCertificateDer: ByteArray? = null,
    progress: (PinChangeStep) -> Unit = {},
): CardPinStatus? {
    if (!isLocalReader) throw CardError.NoReader()
    CardPinRules.validateChange(current, new)
    val currentBytes = ByteArray(current.size) { current[it].code.toByte() }
    val newBytes = ByteArray(new.size) { new[it].code.toByte() }
    try {
        progress(PinChangeStep.CheckingCard)
        selectMF()
        selectGenericADF()
        val actual = readCertificate()
        CosmoXCard.checkIdentity(actual, expectedCertificateSha1)
        if (expectedCertificateDer != null && !actual.contentEquals(expectedCertificateDer)) {
            throw CardError.CardChanged(Sha.sha1(expectedCertificateDer).toHex(), Sha.sha1(actual).toHex())
        }
        if (readPinStatus().isBlocked) throw PinChangeError.Blocked(CardPinReference.MAIN, emptyList())

        progress(PinChangeStep.CheckingCurrentPin)
        selectGenericADF()
        try {
            verifyPin(current)
        } catch (wrong: CardError.WrongPin) {
            throw PinChangeError.WrongPin(wrong.remaining ?: throw wrong)
        } catch (blocked: CardError.PinBlocked) {
            throw PinChangeError.Blocked(CardPinReference.MAIN, emptyList())
        }

        val changed = mutableListOf<CardPinReference>()
        val order = CardPinReference.CHANGE_ORDER
        for ((index, reference) in order.withIndex()) {
            progress(PinChangeStep.Changing(reference))
            try {
                when (reference) {
                    CardPinReference.SIGNATURE -> selectSignatureADF()
                    CardPinReference.ENCRYPTION -> selectGenericADF()
                    // The vendor reads the counters under the MF before the main change (get_pin_puk_docp).
                    CardPinReference.MAIN -> readPinStatus()
                }
            } catch (failure: Exception) {
                throw PinChangeError.Stopped(reference, changed.toList(), failure)
            }

            val status = try {
                pinCommand(0x24, reference.id or 0x80, currentBytes + newBytes)
            } catch (failure: Exception) {
                throw PinChangeError.OutcomeUnknown(reference, changed.toList(), failure)
            }

            var alreadyNew = false
            when {
                status == 0x9000 -> changed += reference
                status == 0x6983 || status == 0x6984 -> throw PinChangeError.Blocked(reference, changed.toList())
                status ushr 8 == 0x63 -> {
                    // An earlier change that stopped half-way leaves this PIN already new. Ask only when a
                    // wrong guess still leaves a try.
                    val remaining = status and 0x0F
                    if (remaining < 2) throw PinChangeError.DifferentPin(reference, remaining, changed.toList())
                    alreadyNew = true
                }
                else -> throw PinChangeError.Refused(reference, status, changed.toList())
            }

            // The vendor verifies the new PIN after each change; the same command tells an already changed
            // PIN from a different one.
            val confirmation = try {
                if (reference == CardPinReference.MAIN) selectMF()
                pinCommand(0x20, if (reference == CardPinReference.MAIN) reference.id else reference.id or 0x80, newBytes)
            } catch (failure: Exception) {
                if (alreadyNew) throw PinChangeError.OutcomeUnknown(reference, changed.toList(), failure)
                // The card confirmed this change under the session's MAC; only the check after it is missing.
                if (index == order.lastIndex) break
                throw PinChangeError.Stopped(order[index + 1], changed.toList(), failure)
            }
            when {
                confirmation == 0x9000 -> if (alreadyNew) changed += reference
                confirmation ushr 8 == 0x63 && alreadyNew ->
                    throw PinChangeError.DifferentPin(reference, confirmation and 0x0F, changed.toList())
                confirmation == 0x6983 || confirmation == 0x6984 -> throw PinChangeError.Blocked(reference, changed.toList())
                else -> throw PinChangeError.Refused(reference, confirmation, changed.toList())
            }
        }
        progress(PinChangeStep.Done)
        return try { readPinStatus() } catch (_: Exception) { null }
    } finally {
        currentBytes.fill(0)
        newBytes.fill(0)
    }
}

/** VERIFY (20) or CHANGE REFERENCE DATA (24) under secure messaging; returns the card's status word. */
private fun CosmoXCard.pinCommand(instruction: Int, p2: Int, data: ByteArray): Int {
    val apdu = bytesOf(0x00, instruction, 0x00, p2, data.size) + data
    try {
        return smTransmit(apdu).sw
    } finally {
        apdu.fill(0)
    }
}
