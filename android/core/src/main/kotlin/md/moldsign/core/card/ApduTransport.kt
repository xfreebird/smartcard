package md.moldsign.core

/**
 * Card transport contract (docs/09 §3.1): raw command APDU in, raw response INCLUDING SW1 SW2 out.
 * No GET RESPONSE handling here: [CosmoXCard] loops on `61xx` itself.
 *
 * Implementations: `md.moldsign.transport.usb.CcidTransport` (Android USB host, module
 * `:transport-usb`); the app NFC controller owns one Android `IsoDep` connection (AND-09).
 */
interface ApduTransport : java.io.Closeable {
    val readerName: String

    /** Throws [CardError] (NoReader / NoCard / CardNotResponding) on transport failure. */
    fun transmit(apdu: ByteArray): ByteArray

    /** Answer-to-reset of the powered card, when the transport knows it (token recognition, Phase TOK). */
    fun answerToReset(): ByteArray? = null

    /** False for a reader that can only carry short APDUs. */
    fun supportsExtendedApdus(): Boolean = true

    /** Before token login, require [close] to confirm that the reader removed power. */
    fun requirePowerOffOnClose() {
        throw CardError.CardNotResponding("Reader cannot confirm token power-off")
    }

    /**
     * Takes the card's power away and gives it back, so the card forgets what the last session left
     * ([CardRecovery], spec/diagnostics.md §3). False where the transport cannot (NFC has no power switch) or
     * the card did not come back. Never called after a PIN was sent.
     */
    fun powerCycle(): Boolean = false
}

/** A card held in a local contact reader for the whole operation. NFC and remote links cannot change PINs. */
interface LocalReaderTransport : ApduTransport {
    /** Device ID and card insertion from the live reader, independent of the requested selection. */
    val readerId: String
    val generation: Long
}

/** Response APDU split into data and status word. */
class ApduResponse(val data: ByteArray, val sw: Int) {
    val sw1: Int get() = sw ushr 8
    val sw2: Int get() = sw and 0xFF
    val isOk: Boolean get() = sw == 0x9000

    override fun toString(): String = "ApduResponse(data=${data.size}B, sw=%04X)".format(sw)

    companion object {
        /** Splits a raw transport response (data ‖ SW1 SW2). */
        fun parse(raw: ByteArray): ApduResponse {
            if (raw.size < 2) throw CardError.CardNotResponding("Response shorter than a status word (${raw.size} B)")
            val sw = (raw.u8(raw.size - 2) shl 8) or raw.u8(raw.size - 1)
            return ApduResponse(raw.copyOfRange(0, raw.size - 2), sw)
        }
    }
}
