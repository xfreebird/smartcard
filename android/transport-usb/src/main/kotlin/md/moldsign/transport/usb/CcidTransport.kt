package md.moldsign.transport.usb

import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.util.Log
import java.io.ByteArrayOutputStream
import md.moldsign.core.ApduTransport
import md.moldsign.core.CardError
import md.moldsign.core.DiagnosticLog
import md.moldsign.core.DiagnosticValue
import md.moldsign.core.TokenFamily
import md.moldsign.core.TokenRecognizer
import md.moldsign.core.UnsupportedTokenException

/**
 * [ApduTransport] over a USB CCID reader using the Android USB host API (AND-02).
 *
 * Owns the [UsbDeviceConnection] and the claimed CCID interface. Extended-APDU readers can chain an APDU
 * over multiple PC_to_RDR_XfrBlock messages. At TPDU level (miniLector POCKET EVO, `dwFeatures` 0x000100B6),
 * [T1] frames T=1 blocks and [exchangeT0] maps short commands for known IDPrime contact cards. Responses are
 * RDR_to_PC_DataBlock; time-extension replies (bmCommandStatus = 2) are skipped by re-reading.
 *
 * Thread-safe at the message level: every CCID command/response pair holds [lock], so status
 * polling from [UsbReaderMonitor] cannot interleave with an APDU exchange.
 */
class CcidTransport internal constructor(
    private val link: CcidLink,
    /** Interrupt IN for RDR_to_PC_NotifySlotChange. TODO(AND-02): read it instead of polling GetSlotStatus. */
    val interruptIn: UsbEndpoint?,
    override val readerName: String,
    val descriptor: Ccid.Descriptor?,
    private val timeoutMs: Int,
    internal val readerId: String,
    private val cryptoMateReader: Boolean = false,
) : ApduTransport {
    private val lock = Any()
    private var seq = 0
    private val readBuffer = ByteArray(maxOf(READ_BUFFER, (descriptor?.maxMessageLength ?: 0).coerceAtMost(MAX_MESSAGE)))
    private val powerSelect: Int get() = descriptor?.powerSelect ?: Ccid.VOLTAGE_AUTO

    @Volatile private var closed = false

    /** T=1 engine of the current card session; only at TPDU level, null otherwise or while the card is off. */
    private var t1: T1? = null
    @Volatile private var t0 = false
    @Volatile private var atrOnly = false

    /** ATR of the last successful power-on, or null when the card is not powered. */
    @Volatile var atr: ByteArray? = null
        private set

    enum class SlotState { Active, Inactive, Absent }

    /** PC_to_RDR_GetSlotStatus → card presence. */
    fun slotStatus(): SlotState {
        val r = exchange { Ccid.getSlotStatus(SLOT, it) }
        return when (r.iccStatus) {
            Ccid.ICC_PRESENT_ACTIVE -> SlotState.Active
            Ccid.ICC_PRESENT_INACTIVE -> SlotState.Inactive
            else -> SlotState.Absent
        }
    }

    /**
     * Cold reset: IccPowerOff then IccPowerOn → ATR. The CCID analogue of
     * `SCardReconnect(SCARD_RESET_CARD)`, which clears stale SM state from a crashed session (docs/01).
     * TODO(AND-02): verify on the miniLector EVO that power-cycling is enough (vs. warm reset).
     */
    fun resetCard(): ByteArray = synchronized(lock) {
        runCatching { exchange { Ccid.iccPowerOff(SLOT, it) } }
        clearSession()
        val r = exchange { Ccid.iccPowerOn(SLOT, it, powerSelect) }
        if (r.isFailed || r.data.isEmpty()) {
            throw when {
                r.iccStatus == Ccid.ICC_ABSENT -> CardError.NoCard()
                r.error == Ccid.ERR_ICC_MUTE -> CardError.NoCard("Card does not answer (ICC mute)")
                else -> CardError.CardNotResponding("IccPowerOn failed: $r")
            }
        }
        if (cryptoMateReader || TokenRecognizer.isCryptoMate64(r.data)) {
            // The USB ID restricts the transport. It never identifies an applet on its own.
            // Accept the power-on ATR only. No SetParameters, T=1 negotiation or XfrBlock.
            if (r.type != Ccid.RDR_TO_PC_DATA_BLOCK || r.slot != SLOT || r.commandStatus != Ccid.CMD_OK ||
                r.iccStatus != Ccid.ICC_PRESENT_ACTIVE || r.specific != 0 || !TokenRecognizer.isCryptoMate64(r.data)) {
                powerOff()
                throw CardError.CardNotResponding("Unsupported CryptoMate64 activation response")
            }
            atrOnly = true
        } else if (descriptor?.exchangeLevel == Ccid.ExchangeLevel.Tpdu) {
            val info = try {
                Atr.parse(r.data)
            } catch (_: IllegalArgumentException) {
                throw CardError.CardNotResponding("Unreadable ATR")
            }
            when {
                info.firstProtocol == 1 -> t1 = openT1(info)
                info.firstProtocol == 0 && descriptor.supportsT0 && TokenRecognizer.supportsIDPrimeT0(r.data) -> {
                    if (r.type != Ccid.RDR_TO_PC_DATA_BLOCK || r.slot != SLOT || r.commandStatus != Ccid.CMD_OK ||
                        r.iccStatus != Ccid.ICC_PRESENT_ACTIVE || r.specific != 0)
                        throw CardError.CardNotResponding("Invalid T=0 activation response")
                    configureT0(descriptor, info)
                    t0 = true
                }
                else -> throw CardError.CardNotResponding("Unsupported T=${info.firstProtocol} card on TPDU reader")
            }
        }
        r.data.also { atr = it }
    }

    private fun clearSession() {
        atr = null
        t1 = null
        t0 = false
        atrOnly = false
    }

    /** CCID 1.1 §6.1.7. 3B 7F has TC1 but no TD1 or TC2. Keep default Fi/Di and WI=10. */
    private fun configureT0(reader: Ccid.Descriptor, info: Atr.Info) {
        // A short response can contain 256 bytes plus status. Reject incompatible readers before VERIFY.
        if (reader.maxMessageLength < Ccid.HEADER_SIZE + 258)
            throw CardError.CardNotResponding("Reader cannot carry a full T=0 response")
        if (reader.features and 0x40 != 0) return // reader has already negotiated the parameters
        val parameters = byteArrayOf(0x11, 0, (info.guardTime ?: 0).toByte(), 10, 0)
        val reply = exchange { Ccid.setParameters(SLOT, it, protocol = 0, parameters) }
        if (reply.type != Ccid.RDR_TO_PC_PARAMETERS || reply.slot != SLOT || reply.commandStatus != Ccid.CMD_OK ||
            reply.iccStatus != Ccid.ICC_PRESENT_ACTIVE || reply.specific != 0 || !reply.data.contentEquals(parameters))
            throw CardError.CardNotResponding("T=0 SetParameters failed")
    }

    /** T=1 for a TPDU-level reader: the card's IFSC comes from the ATR, then the host IFSD is raised from 32. */
    private fun openT1(info: Atr.Info): T1 {
        // a block (NAD, PCB, LEN, INF, LRC) must fit one CCID message
        val blockCap = (descriptor?.maxMessageLength ?: 0).let { if (it > Ccid.HEADER_SIZE + 4) it - Ccid.HEADER_SIZE - 4 else 254 }
        if (info.crc) throw CardError.CardNotResponding("T=1 with CRC error detection is not supported")
        // A reader without automatic parameter negotiation (dwFeatures 0x40) must be told the protocol, or it keeps its
        // T=0 default and takes every T=1 block for a malformed TPDU (libccid IFDHSetProtocolParameters does the same).
        if (((descriptor?.features ?: 0) and 0x00000040) == 0) {
            val parameters = byteArrayOf(
                0x11, // Fi/Di: default rate, no PPS
                (0x10 or (if (info.inverse) 0x02 else 0x00)).toByte(), // bmTCCKST1: LRC + convention
                (info.guardTime ?: 0).toByte(),
                (info.bwiCwi ?: 0x4D).toByte(),
                0x00, // clock stop
                (info.ifsc ?: T1.DEFAULT_IFS).toByte(),
                0x00, // NAD
            )
            val r = exchange { Ccid.setParameters(SLOT, it, protocol = 1, parameters) }
            if (r.isFailed) throw CardError.CardNotResponding("SetParameters failed: $r")
        }
        val engine = T1(::transceiveBlock, ifsc = minOf(info.ifsc ?: T1.DEFAULT_IFS, blockCap))
        engine.negotiateIfsd(minOf(descriptor?.maxIfsd?.takeIf { it > 0 } ?: 254, 254, blockCap))
        return engine
    }

    /** One T=1 block as PC_to_RDR_XfrBlock (bBWI extends the block waiting time for an S(WTX) answer). */
    private fun transceiveBlock(block: ByteArray, bwi: Int): ByteArray {
        val r = exchange { Ccid.xfrBlock(SLOT, it, block, bwi = bwi) }
        if (r.isFailed) {
            throw when {
                r.iccStatus == Ccid.ICC_ABSENT -> CardError.NoCard()
                r.error == Ccid.ERR_ICC_MUTE -> CardError.CardNotResponding("Card mute (T=1 block)")
                else -> CardError.CardNotResponding("XfrBlock failed: $r")
            }
        }
        if (r.type != Ccid.RDR_TO_PC_DATA_BLOCK) throw CardError.CardNotResponding("Unexpected CCID reply $r")
        return r.data
    }

    fun powerOff() = powerOff(requireConfirmation = false)

    private fun powerOff(requireConfirmation: Boolean) {
        synchronized(lock) {
            try {
                val reply = exchange { Ccid.iccPowerOff(SLOT, it) }
                val accepted = reply.type == Ccid.RDR_TO_PC_SLOT_STATUS && reply.slot == SLOT &&
                    reply.commandStatus == Ccid.CMD_OK && reply.data.isEmpty()
                val off = reply.iccStatus == Ccid.ICC_PRESENT_INACTIVE || reply.iccStatus == Ccid.ICC_ABSENT
                if (requireConfirmation && !(accepted && (off ||
                        (reply.iccStatus == Ccid.ICC_PRESENT_ACTIVE && reply.error == 0 && resetEndsLogin())))) {
                    // Type, slot, status and length only; the reply carries no card data.
                    Log.w("MoldSignUsb", "token power-off not confirmed: $reply")
                    DiagnosticLog.shared.record("reader.power-off.unconfirmed", "type" to DiagnosticValue.int(reply.type),
                        "status" to DiagnosticValue.int(reply.status), "error" to DiagnosticValue.int(reply.error),
                        "bytes" to DiagnosticValue.int(reply.data.size))
                    throw CardError.CardNotResponding("Reader did not confirm token power-off")
                }
            } catch (error: Exception) {
                if (requireConfirmation) throw error
            } finally {
                clearSession()
            }
        }
    }

    /**
     * The ePass2003 (096E:0807) accepts IccPowerOff and still calls its built-in card active, so the answer alone
     * does not show that the login ended. A new activation does: it resets the card, and a reset clears the security
     * status (ISO 7816-4). Without the token's own answer to that reset the power-off stays unconfirmed.
     */
    private fun resetEndsLogin(): Boolean {
        val expected = atr
        val reply = exchange { Ccid.iccPowerOn(SLOT, it, powerSelect) }
        val reset = reply.type == Ccid.RDR_TO_PC_DATA_BLOCK && reply.slot == SLOT && reply.commandStatus == Ccid.CMD_OK &&
            reply.data.isNotEmpty() && (expected == null || expected.contentEquals(reply.data))
        if (reset) runCatching { exchange { Ccid.iccPowerOff(SLOT, it) } }
        return reset
    }

    /** The ATR of the current power-on (the session powers the card on before any APDU). */
    override fun answerToReset(): ByteArray? = atr

    /** IccPowerOff + IccPowerOn (`CardRecovery`, X-06): false when the card did not come back. */
    override fun powerCycle(): Boolean = synchronized(lock) {
        if (atrOnly || cryptoMateReader) return@synchronized false
        try {
            resetCard()
            true
        } catch (_: CardError) {
            false
        }
    }

    override fun transmit(apdu: ByteArray): ByteArray = synchronized(lock) {
        if (atr == null) resetCard()
        if (atrOnly) throw UnsupportedTokenException(TokenFamily.CRYPTOMATE64)
        t1?.let { engine ->
            val response = try {
                engine.transmit(apdu)
            } catch (e: CardError) {
                clearSession()
                throw e
            }
            if (response.size < 2) throw CardError.CardNotResponding("Response without status word")
            return@synchronized response
        }
        val response = try {
            if (t0) exchangeT0(apdu) else exchangeApdu(apdu)
        } catch (e: CardError) {
            clearSession()
            throw e
        }
        if (response.size < 2) throw CardError.CardNotResponding("Response without status word")
        response
    }

    override fun supportsExtendedApdus(): Boolean =
        !cryptoMateReader && !atrOnly && !t0 && descriptor?.exchangeLevel != Ccid.ExchangeLevel.ShortApdu

    /**
     * One short ISO 7816 T=0 TPDU. Case 1 adds P3=0, case 2 carries Le, case 3 carries Lc and
     * data, and case 4 drops Le. Return 61xx to the card driver for a bounded GET RESPONSE.
     * Never repeat a command, even on 6Cxx or an interrupted VERIFY.
     */
    private fun exchangeT0(apdu: ByteArray): ByteArray {
        fun invalid(): Nothing = throw CardError.CardNotResponding("Invalid short T=0 command")
        if (apdu.size !in 4..261) invalid()
        val p3 = if (apdu.size == 4) 0 else apdu[4].toInt() and 0xFF
        val command = when {
            apdu.size == 4 -> apdu.copyOf(5)
            apdu.size == 5 -> apdu
            p3 == 0 -> invalid() // extended length
            apdu.size == 5 + p3 -> apdu
            apdu.size == 6 + p3 -> apdu.copyOf(apdu.size - 1)
            else -> invalid()
        }
        val reply = try {
            if (command.size + Ccid.HEADER_SIZE > requireNotNull(descriptor).maxMessageLength) invalid()
            dataBlock(command, 0)
        } finally {
            if (command !== apdu) command.fill(0)
        }
        val limit = if (apdu.size == 5) (if (p3 == 0) 256 else p3) else 0
        if (reply.specific != 0 || reply.iccStatus != Ccid.ICC_PRESENT_ACTIVE || reply.data.size !in 2..(limit + 2))
            throw CardError.CardNotResponding("Invalid T=0 response")
        return reply.data
    }

    /** CCID 1.1 §6.1.4 and §6.2.1. A continuation fetch never reissues a command APDU. */
    private fun exchangeApdu(apdu: ByteArray): ByteArray {
        val extended = descriptor?.exchangeLevel == Ccid.ExchangeLevel.ExtendedApdu
        val maximum = descriptor?.maxMessageLength ?: READ_BUFFER
        if (maximum <= Ccid.HEADER_SIZE || apdu.size > MAX_MESSAGE)
            throw CardError.CardNotResponding("Invalid CCID command length")
        val capacity = minOf(maximum, READ_BUFFER) - Ccid.HEADER_SIZE
        if (!extended && apdu.size > capacity)
            throw CardError.CardNotResponding("Reader cannot transfer an extended command")

        fun fragment(start: Int, end: Int, parameter: Int): Ccid.Response {
            val data = apdu.copyOfRange(start, end)
            return try { dataBlock(data, parameter) } finally { data.fill(0) }
        }
        var offset = 0
        while (offset + capacity < apdu.size) {
            val ack = fragment(offset, offset + capacity, if (offset == 0) 1 else 3)
            if (ack.specific != 0x10 || ack.data.isNotEmpty())
                throw CardError.CardNotResponding("Invalid CCID continuation acknowledgement")
            offset += capacity
        }
        var response = if (offset == 0) dataBlock(apdu, 0) else fragment(offset, apdu.size, 2)
        if (response.specific == 0) return response.data
        if (!extended || response.specific != 1 || response.data.isEmpty())
            throw CardError.CardNotResponding("Unexpected CCID response chain")
        val result = ByteArrayOutputStream()
        result.write(response.data)
        repeat(MAX_RESPONSE_BLOCKS) {
            response = dataBlock(byteArrayOf(), 0x10)
            if (response.specific !in 2..3 || response.data.isEmpty() || result.size() + response.data.size > MAX_MESSAGE)
                throw CardError.CardNotResponding("Invalid CCID response continuation")
            result.write(response.data)
            if (response.specific == 2) return result.toByteArray()
        }
        throw CardError.CardNotResponding("Too many CCID response blocks")
    }

    private fun dataBlock(data: ByteArray, parameter: Int): Ccid.Response {
        val r = exchange { Ccid.xfrBlock(SLOT, it, data, levelParameter = parameter) }
        if (r.isFailed) {
            throw when {
                r.iccStatus == Ccid.ICC_ABSENT -> CardError.NoCard()
                r.error == Ccid.ERR_ICC_MUTE -> CardError.CardNotResponding("Card mute (XfrBlock)")
                else -> CardError.CardNotResponding("XfrBlock failed: $r")
            }
        }
        if (r.type != Ccid.RDR_TO_PC_DATA_BLOCK || r.slot != SLOT || r.commandStatus != Ccid.CMD_OK)
            throw CardError.CardNotResponding("Unexpected CCID reply $r")
        return r
    }

    /**
     * A card session for one SigningService operation: resets the card on open and powers it off on
     * close, but keeps the USB interface claimed (the monitor keeps polling through this transport).
     */
    fun session(): ApduTransport {
        resetCard()
        return object : ApduTransport {
            override val readerName: String get() = this@CcidTransport.readerName
            override fun transmit(apdu: ByteArray): ByteArray = this@CcidTransport.transmit(apdu)
            override fun answerToReset(): ByteArray? = this@CcidTransport.atr
            override fun supportsExtendedApdus() = this@CcidTransport.supportsExtendedApdus()
            override fun powerCycle(): Boolean = this@CcidTransport.powerCycle()
            // A failed APDU clears the ATR but the reader can still be powering a logged-in token.
            private var requireConfirmation = false
            override fun requirePowerOffOnClose() { requireConfirmation = true }
            override fun close() = powerOff(requireConfirmation)
        }
    }

    override fun close() {
        synchronized(lock) {
            if (closed) return
            runCatching { exchange { Ccid.iccPowerOff(SLOT, it) } }
            closed = true
            clearSession()
        }
        link.release()
    }

    /** Sends one CCID message (built with the next bSeq) and returns the matching, final response. */
    private fun exchange(build: (seq: Int) -> ByteArray): Ccid.Response = synchronized(lock) {
        if (closed) throw CardError.NoReader("Reader closed")
        val expectedSeq = seq
        seq = Ccid.nextSeq(seq)
        val command = build(expectedSeq)
        // The CCID frame owns a copy of the APDU, including the plaintext IDPrime VERIFY body.
        val sent = try { link.send(command, timeoutMs) } finally { command.fill(0) }
        if (sent != command.size) throw CardError.CardNotResponding("USB bulk OUT failed ($sent of ${command.size} B)")

        var extensions = 0
        var staleReplies = 0
        var r = readMessage()
        // Skip stale replies (other bSeq) and time-extension requests (bmCommandStatus = 2; bError holds
        // the BWT multiplier while the card keeps working, e.g. during the RSA-4096 signature).
        while (r.seq != expectedSeq || r.isTimeExtension) {
            if (r.seq != expectedSeq && ++staleReplies > MAX_STALE_REPLIES)
                throw CardError.CardNotResponding("Too many stale CCID replies")
            if (r.seq == expectedSeq && ++extensions > MAX_TIME_EXTENSIONS) {
                throw CardError.CardNotResponding("Too many CCID time extensions")
            }
            r = readMessage()
        }
        r
    }

    /** Reads one complete RDR_to_PC message, accumulating USB transfers until dwLength is satisfied. */
    private fun readMessage(): Ccid.Response {
        var total = 0
        var needed = Ccid.HEADER_SIZE
        var message = ByteArray(0)
        var emptyTransfers = 0
        while (total < needed) {
            val n = link.receive(readBuffer, timeoutMs)
            if (n < 0) throw CardError.CardNotResponding("USB bulk IN timeout")
            if (n == 0) {
                if (++emptyTransfers > MAX_EMPTY_TRANSFERS)
                    throw CardError.CardNotResponding("Too many empty USB reads")
                continue
            }
            message += readBuffer.copyOf(n)
            total += n
            if (total >= Ccid.HEADER_SIZE) {
                val length = Ccid.messageLength(message)
                if (length !in 0..MAX_MESSAGE) throw CardError.CardNotResponding("CCID message too long or invalid ($length B)")
                needed = Ccid.HEADER_SIZE + length
                if (total > needed) throw CardError.CardNotResponding("Excess CCID response bytes")
            }
        }
        return Ccid.parse(message, needed)
    }

    companion object {
        const val SLOT = 0
        private const val READ_BUFFER = 16 * 1024 // bulkTransfer limit before API 28
        private const val MAX_MESSAGE = 65_536 + Ccid.HEADER_SIZE
        private const val MAX_TIME_EXTENSIONS = 200
        private const val MAX_STALE_REPLIES = 16
        private const val MAX_EMPTY_TRANSFERS = 16
        private const val MAX_RESPONSE_BLOCKS = 256
        const val DEFAULT_TIMEOUT_MS = 10_000

        /** The first interface with class 0x0B (CCID), or a vendor-class one carrying a CCID descriptor. */
        fun findCcidInterface(device: UsbDevice): UsbInterface? {
            val all = (0 until device.interfaceCount).map { device.getInterface(it) }
            return all.firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_CSCID }
                ?: all.firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_VENDOR_SPEC && hasBulkPair(it) }
        }

        fun isCcidReader(device: UsbDevice): Boolean = findCcidInterface(device) != null

        internal fun isCryptoMateReader(device: UsbDevice): Boolean =
            device.vendorId == 0x072F && device.productId == 0x90DB

        fun displayName(device: UsbDevice): String =
            if (isCryptoMateReader(device)) TokenFamily.CRYPTOMATE64.displayName
            else device.productName?.takeIf { it.isNotBlank() } ?: "USB reader %04X:%04X".format(device.vendorId, device.productId)

        private fun hasBulkPair(i: UsbInterface): Boolean {
            val eps = (0 until i.endpointCount).map { i.getEndpoint(it) }
            return eps.any { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_IN } &&
                eps.any { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT }
        }

        /**
         * Opens and claims the reader. The caller must already hold USB permission for [device]
         * (see [UsbReaderMonitor.requestPermission]). Does not power the card yet.
         */
        fun open(usbManager: UsbManager, device: UsbDevice, timeoutMs: Int = DEFAULT_TIMEOUT_MS): CcidTransport {
            if (!usbManager.hasPermission(device)) throw CardError.NoReader("USB permission not granted for ${displayName(device)}")
            val iface = findCcidInterface(device) ?: throw CardError.NoReader("${displayName(device)} is not a CCID reader")
            val eps = (0 until iface.endpointCount).map { iface.getEndpoint(it) }
            val bulkIn = eps.firstOrNull { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_IN }
            val bulkOut = eps.firstOrNull { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK && it.direction == UsbConstants.USB_DIR_OUT }
            val intIn = eps.firstOrNull { it.type == UsbConstants.USB_ENDPOINT_XFER_INT && it.direction == UsbConstants.USB_DIR_IN }
            if (bulkIn == null || bulkOut == null) throw CardError.NoReader("CCID interface without bulk endpoints")

            val connection = usbManager.openDevice(device) ?: throw CardError.NoReader("Cannot open ${displayName(device)}")
            if (!connection.claimInterface(iface, true)) {
                connection.close()
                throw CardError.NoReader("Cannot claim the CCID interface of ${displayName(device)}")
            }
            val descriptor = connection.rawDescriptors?.let { Ccid.parseDescriptor(it) }
            Log.i(
                "MoldSignUsb",
                "${displayName(device)}: CCID descriptor " + (descriptor?.let {
                    "features=0x%08X level=%s protocols=0x%X maxMessage=%d maxSlot=%d voltages=0x%X powerSelect=%d".format(
                        it.features, it.exchangeLevel, it.protocols, it.maxMessageLength, it.maxSlotIndex, it.voltageSupport, it.powerSelect,
                    )
                } ?: "not found"),
            )
            if (descriptor != null && descriptor.exchangeLevel < Ccid.ExchangeLevel.Tpdu) {
                // character-level readers would need the host to do the byte-wise T=0/T=1 timing and parity
                connection.releaseInterface(iface)
                connection.close()
                throw CardError.NoReader("${displayName(device)} needs ${descriptor.exchangeLevel} exchange, not supported")
            }
            return CcidTransport(UsbCcidLink(connection, iface, bulkIn, bulkOut), intIn, displayName(device), descriptor, timeoutMs,
                readerId = device.deviceName, cryptoMateReader = isCryptoMateReader(device))
        }
    }
}

/** The claimed CCID interface's bulk pipes: one message out, reads until a whole reply arrived. */
internal interface CcidLink {
    /** Bulk OUT; the number of bytes sent, negative on failure. */
    fun send(message: ByteArray, timeoutMs: Int): Int
    /** Bulk IN into [buffer]; the number of bytes received, negative on timeout. */
    fun receive(buffer: ByteArray, timeoutMs: Int): Int
    /** Releases the interface and closes the device connection. */
    fun release()
}

private class UsbCcidLink(
    private val connection: UsbDeviceConnection,
    private val ccidInterface: UsbInterface,
    private val bulkIn: UsbEndpoint,
    private val bulkOut: UsbEndpoint,
) : CcidLink {
    override fun send(message: ByteArray, timeoutMs: Int) = connection.bulkTransfer(bulkOut, message, message.size, timeoutMs)
    override fun receive(buffer: ByteArray, timeoutMs: Int) = connection.bulkTransfer(bulkIn, buffer, buffer.size, timeoutMs)
    override fun release() {
        connection.releaseInterface(ccidInterface)
        connection.close()
    }
}
